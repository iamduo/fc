import SwiftUI
import UIKit

enum Control: String, Codable, CaseIterable, Identifiable {
    case exposure = "film_ev", paper = "print_ev", warmth, tint
    var id: String { rawValue }
    var name: String {
        switch self {
        case .exposure: "Film Exposure"
        case .paper: "Print Exposure"
        case .warmth: "Warmth"
        case .tint: "Tint"
        }
    }
    var limit: Double {
        switch self {
        case .exposure: 3
        case .paper: 2
        case .warmth: 0.60
        case .tint: 0.45
        }
    }
    var step: Double {
        switch self {
        case .exposure, .paper: 0.5
        case .warmth: 0.10
        case .tint: 0.05
        }
    }
    var ev: Bool { self == .exposure || self == .paper }
    var maxCenter: Double { round2(limit - 2 * step) }
    func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    func domain(at value: Double) -> ClosedRange<Double> { min(-limit, value)...max(limit, value) }
    func label(_ value: Double, unit: Bool = false) -> String {
        let n = abs(value) < 0.005 ? 0 : value
        return String(format: n > 0 ? "%+.2f" : "%.2f", n) + (unit && ev ? " EV" : "")
    }
    func shortLabel(_ value: Double, unit: Bool = false) -> String {
        if abs(value) < 0.00001 { return "0" }
        let number = String(format: "%+.2f", value)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return number + (unit && ev ? " EV" : "")
    }
    func bounded(_ n: Double, from old: Double) -> Double {
        min(max(old, limit), max(min(old, -limit), round2(n)))
    }
    // Used by the numeric precision sheet for quick full-range jumps.
    func fullStops(at value: Double) -> [Double] {
        let half = bounded(limit / 2, from: 0)
        return [min(-limit, value), -half, 0, half, max(limit, value)]
    }
    func center(around value: Double) -> Double {
        if abs(value) > limit + 1e-8 { return value }
        let snapped = round2((value / step).rounded() * step)
        return min(maxCenter, max(-maxCenter, snapped))
    }
    func alignCenter(_ stored: Double?, for value: Double) -> Double {
        if abs(value) > limit + 1e-8 { return value }
        guard let stored, abs(stored) <= limit + 1e-8 else { return center(around: value) }
        let c = min(maxCenter, max(-maxCenter, stored))
        let low = c - 2 * step, high = c + 2 * step
        if value > low + 1e-8 && value < high - 1e-8 { return c }
        if value >= high - 1e-8 {
            let count = max(1, ceil((value - step - c) / step - 1e-8))
            return min(maxCenter, round2(c + count * step))
        }
        let count = max(1, ceil((c - (value + step)) / step - 1e-8))
        return max(-maxCenter, round2(c - count * step))
    }
    func stops(centeredAt center: Double, value: Double) -> [Double] {
        if abs(value) > limit + 1e-8 {
            if value > limit {
                return (-4...0).map { i in i == 0 ? value : round2(value + Double(i) * step) }
            }
            return (0...4).map { i in i == 0 ? value : round2(value + Double(i) * step) }
        }
        let c = min(maxCenter, max(-maxCenter, center))
        return (-2...2).map { i in
            let x = round2(c + Double(i) * step)
            return abs(x - value) < 1e-8 ? value : x
        }
    }
}

struct Stock: Decodable, Identifiable {
    struct Lightbox: Decodable {
        let matrix: [Float]
        let revision: String
    }
    let id, name, family, model, fast, revision: String
    let variants: [StockVariant]?
    let lightbox: Lightbox?
    let defaultPaper: String?
    let underReview: Bool?
    let tungsten: Bool?
    let axes: [String: StockAxis]?
    let baseline: StockProfile?
    let areaModel, areaRevision: String?
    let grainModel, grainRevision: String?
    let highlightModel, highlightRevision: String?
    let fidelityModel, fidelityFast, fidelityRevision: String?
    let grainScale: Double?
    var parent: String { id == "ektachrome100" ? "reversal" : id }
    var decision: Decision?
    var isUnderReview: Bool { underReview == true }
    var underReviewCategory: UnderReviewCategory? {
        guard isUnderReview else { return nil }
        return UnderReviewCategory.category(for: id, isSlide: slide, defaultPaper: defaultPaper)
    }
    static func underReviewSubgroups(in stocks: [Stock]) -> [(UnderReviewCategory, [Int])] {
        UnderReviewCategory.allCases.compactMap { category in
            let indices = stocks.indices.filter { stocks[$0].underReviewCategory == category }
            return indices.isEmpty ? nil : (category, indices)
        }
    }
    var paper: Bool { family == "Negative" }
    var isBW: Bool { family == "B&W" }
    var isDigital: Bool { id == "neutral" || id == "natural" }
    var hasPaper: Bool { paper || isBW }
    var slide: Bool { family == "Reversal" }
    var instant: Bool { family == "Instant" }
    var hasOneLightEnlarger: Bool { tungsten == true || id == "cinestill800t" }
    var usesLabTiming: Bool { tungsten == true || id == "cinestill800t" }
    var supportsNegativeFidelity: Bool { paper && (fidelityModel != nil || highlightModel != nil) }
    var supportsHighlightRecovery: Bool { supportsNegativeFidelity }
    var controls: [Control] {
        if isBW { return [.exposure, .paper] }
        return Control.allCases.filter { $0 != .paper || paper }
    }
    var lab: [String: Double] { decision?.delta ?? [:] }
    var reason: String { decision?.reason ?? "Reading the photograph…" }

    func overridePaper(_ selected: String?) -> String? {
        guard paper, let code = selected, code != (defaultPaper ?? "endura"),
              Catalog.shared.paperModels[code] != nil else { return nil }
        return code
    }
    func effectivePaper(_ selected: String?) -> String? {
        guard paper else { return nil }
        return overridePaper(selected) ?? defaultPaper ?? "endura"
    }
    func stockLabCaption(_ selected: String?) -> String {
        if paper {
            switch effectivePaper(selected) {
            case "crystal_archive": return "Crystal Archive print"
            case "kodak_2383": return "Kodak 2383 print"
            case "lab_scan_m": return "Lab Scan M"
            case "drum_scan": return "4×5 Drum Scan"
            default: return "Endura print"
            }
        }
        return isBW ? "Baryta fiber print" : (instant ? "Instant print" : "D50 lightbox")
    }
}

struct Catalog: Decodable {
    let stocks: [Stock]
    let examples: [Frame]
    let raw: Set<String>
    let cameraProfiles: [String: Double]
    let cameraCurves: [String: [Double]]
    let compatible: [String]
    let lenses: [LensFilter]
    let lensModel: String
    let slideViewModel: String
    let scan_implementation: String
    let fidelityModel: String?
    let fidelityFastModel: String?
    let partialHighlightModel: String?
    let bayerChromaCleanModel: String?
    let opticalLabModel: String?
    let displayOutputModel: String?
    let enlargerBurnModel: String?
    let bwModel: String?
    let naturalModel: String?
    let rawColorModel: String?
    let balanceModel: String
    let paperModels: [String: String]
    let inputVersion, transform: String
    var scanImplementation: String { scan_implementation }
    static let folder = Bundle.main.bundleURL.appendingPathComponent("Materials")
    static let shared: Catalog = {
        // These are required, signed application resources.
        let data = try! Data(contentsOf: folder.appendingPathComponent("catalog.json"))
        return try! JSONDecoder().decode(Catalog.self, from: data)
    }()
}

struct Frame: Codable, Identifiable {
    let id, name, file: String
    let width, height: Int
    let anchor: Double
    let example: Bool
    // Only new imports carry a starting crop. A saved edit always wins, even
    // when it deliberately restores the full negative.
    var initialCrop: [Double]?
    // Older imports stored a meter reading in anchor. Use that value only
    // for Auto, independently of the camera's RAW baseline.
    var defaultAutoExposure: Bool? = false
    // An imported frame can have working pixels before its first saved edit.
    // Older frame.json files decode a missing version as nil (chroma-only).
    var initialRawNoiseVersion: Int? = RAWNoise.currentVersion
    // Keep the original gain available for older recipes on calibrated cameras.
    var cameraEV: Double?
    var cameraCurve: [Double]?
    // Optional direct file URL override (used for relinked originals during batch export).
    var externalURL: URL? = nil
    var cameraExposureEV: Double { CameraExposure(legacyEV: cameraEV ?? 0, curve: cameraCurve).anchor }
    var stocks: [Stock] { Catalog.shared.stocks }
    static let root: URL = Session.testing
        ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        : URL.applicationSupportDirectory.appendingPathComponent("FilmComputer/Roll")
    var folder: URL { example ? Catalog.folder : Self.root.appendingPathComponent(id) }
    var url: URL { externalURL ?? folder.appendingPathComponent(file) }
    var raw: Bool { Catalog.shared.raw.contains(url.pathExtension.lowercased()) }
    var editKey: String { "filmcomputer.photo.1." + id }
    var size: CGSize { CGSize(width: width, height: height) }
    var aspect: CGFloat { CGFloat(width) / CGFloat(height) }

    static func localFrame(_ id: String) -> Frame? {
        let dir = root.appendingPathComponent(id)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("frame.json")),
              var f = try? JSONDecoder().decode(Frame.self, from: data), f.id == id,
              !f.example, FileManager.default.fileExists(atPath: f.url.path) else { return nil }
        if f.raw {
            let profile = CameraExposure.profile(f.url)
            f.cameraEV = profile.legacyEV
            f.cameraCurve = profile.curve
        }
        return f
    }

    static func load() throws -> [Frame] {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let dirs = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])
        let local: [Frame] = dirs.sorted {
            (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast >
            ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
        }.compactMap { dir in
            localFrame(dir.lastPathComponent)
        }
        if Session.testing && ProcessInfo.processInfo.arguments.contains("-EmptyRoll") { return local }
        return local + Catalog.shared.examples.filter { sample in !local.contains { $0.id == sample.id } }
    }
}

struct Decision: Codable, Hashable {
    var delta: [String: Double] = [:]
    var reason = "Only your settings are active."
    var status = "manual"
    var source = "scene"
    var gain = 0.0
    var risk = 0.0
}

struct Finish: Codable, Hashable {
    var grain = 1.0
    var halation = 1.0
    var diffusion = 1.0
    var gate_mm = 36.0
    var seed: UInt32 = 137
}

enum Intent: String, Codable, CaseIterable {
    case auto, preserve, portrait, lowKey = "low-key", highKey = "high-key", silhouette
    var title: String { rawValue.replacingOccurrences(of: "-", with: " ").capitalized }
}

struct Edit: Codable, Hashable {
    var crop: [Double]?
    var geometry: CropGeometry?
    var intent: Intent = .auto
    var subject: [Double]?
    var finish = Finish()
    var filter = false
    var lens_filter: LensFilter?
    var lens: LensFilter? {
        get { filter ? .warm : lens_filter }
        set {
            if newValue != lens, stockVariant != nil {
                stockVariant = StockVariant.current(stockVariant, in: parentStock.variants)
            }
            filter = newValue == .warm
            lens_filter = filter ? nil : newValue
        }
    }
    // Missing in pre-v2 saved edits. Only freshly created edits default to area sampling.
    var areaGrain: Bool? = true
    var wideTIFF: Bool? = true
    // Missing in saved edits created before the 1.0 finish baseline.
    var finishScale: Int? = 1
    var oneLight: Bool?
    var autoExposure: Bool? = false
    var rawExposure: RAWExposure? = .camera
    var rawProfileVersion: Int? = RAWExposure.currentProfileVersion
    // Missing in saved edits, which must retain their original stock-specific cleanup.
    var rawChromaClean: Bool? = nil
    var rawNoiseVersion: Int? = nil
    // Missing in pre-default saved edits; defaults to on for RAWs unless explicitly false (or replayed from a legacy recipe).
    var rawBradford: Bool? = nil
    var lensShading: Double? = nil
    var replayAnchor: Double?
    var paper: String?
    // A saved slide without a viewer uses the original base-normalized output.
    // Each family remembers its own Lab Tech setting on a stock change.
    var slideView: String?
    var otherFamilyAssist: Bool?
    var stockGrain: Bool?
    var stockVariant: String?
    // Missing in pre-fidelity saved edits. Fresh edits default to all four
    // negative fidelity upgrades across the 25 color negative stocks.
    var highlightRecovery: Bool? = true
    var asymmetricDir: Bool? = true
    var twoPopGrain: Bool? = true
    var bayerChromaClean: Bool? = true
    var chemicalAcutance: Bool? = nil
    var lensGlass: LensGlassMode? = nil
    var devProcess: DevProcessMode? = nil
    var sceneLight: SceneLightPrior? = nil
    var outputSpace: OutputColorSpace? = nil
    var enlargerBurn: EnlargerBurn? = nil
    var bwFilter: BWContrastFilter? = nil
    var bwGrade: Double? = nil
    var bwTone: BWPaperTone? = nil
    var bwSplitSoft: Double? = nil
    var bwSplitHard: Double? = nil
    var virtual: VirtualStock?
    var frozen: Decision?
    var index = 0
    // Optional so existing saved edits decode unchanged.
    var individualStock: Bool?
    var assisted = true
    var manual: [Control: Double] = [:]
    var pins: Set<Control> = []
    var scan: ScanFinish? = nil
    var scans: [String: ScanFinish] = [:]

    static func fresh(for frame: Frame) -> Edit {
        fresh(raw: frame.raw)
    }

    static func fresh(raw: Bool) -> Edit {
        Edit(rawChromaClean: raw ? true : nil, rawNoiseVersion: raw ? RAWNoise.currentVersion : nil,
             rawBradford: raw ? true : nil, otherFamilyAssist: raw ? false : nil, assisted: !raw)
    }

    var daylightGate: Bool { oneLight == true || parentStock.usesLabTiming }
    private var fidelityEligible: Bool {
        stockVariant == nil && areaGrain == true && stockGrain != true && parentStock.supportsNegativeFidelity
    }
    var useHighlightRecovery: Bool {
        guard fidelityEligible, highlightRecovery == true else { return false }
        // Keep pre-fidelity saved iPad edits for non-CineStill negatives bit-identical.
        return parentStock.id == "cinestill800t" || asymmetricDir != nil || twoPopGrain != nil || bayerChromaClean != nil
    }
    var useAsymmetricDir: Bool { fidelityEligible && asymmetricDir == true }
    var useTwoPopGrain: Bool { fidelityEligible && twoPopGrain == true }
    var useBayerChromaClean: Bool { fidelityEligible && bayerChromaClean == true }
    // Older iPad edits can contain bayerChromaClean = true even for slides.
    // Its old eligibility check must still apply when the input key is absent.
    var rawNoiseMode: Int {
        RAWNoise.mode(enabled: rawChromaClean, version: rawNoiseVersion, legacy: useBayerChromaClean)
    }
    var useRawChromaClean: Bool { rawNoiseMode != 0 }
    var useRawBradford: Bool { rawBradford != false }
    var lensShadingStrength: Double { max(0.0, min(1.0, lensShading ?? 0.0)) }
    var useChemicalAcutance: Bool { !parentStock.isDigital && chemicalAcutance == true }
    var activeLensGlass: LensGlassMode? { !parentStock.isDigital ? lensGlass : nil }
    var activeDevProcess: DevProcessMode? { !parentStock.isDigital ? devProcess : nil }
    var activeSceneLight: SceneLightPrior? { !parentStock.isDigital ? sceneLight : nil }
    var activeOutputSpace: OutputColorSpace? { parentStock.id != "neutral" ? outputSpace : nil }
    var activeEnlargerBurn: EnlargerBurn? {
        guard parentStock.hasPaper, let b = enlargerBurn, b.isActive else { return nil }
        return b
    }
    var activeBWFilter: BWContrastFilter? { parentStock.isBW ? bwFilter : nil }
    var effectiveBWGrade: Double { bwGrade ?? 2.0 }
    var isBWSplitGrade: Bool { parentStock.isBW && (bwSplitSoft != nil || bwSplitHard != nil) }
    var activeBWTone: BWPaperTone? {
        guard parentStock.isBW, let t = bwTone, t != .neutralFB else { return nil }
        return t
    }
    var bwToneInt: Int32 { parentStock.isBW ? (bwTone?.rawInt ?? 0) : 0 }
    var outputSpaceInt: Int32 { activeOutputSpace?.rawInt ?? 0 }
    var useOpticalLab: Bool {
        useChemicalAcutance || activeLensGlass != nil || activeDevProcess != nil || activeSceneLight != nil
        || activeOutputSpace != nil || activeEnlargerBurn != nil
        || activeBWFilter != nil || activeBWTone != nil || isBWSplitGrade
        || (parentStock.isBW && abs(effectiveBWGrade - 2.0) > 0.01)
    }
    var useFullFidelity: Bool { useAsymmetricDir && useTwoPopGrain && useHighlightRecovery && useBayerChromaClean }
    var useAnyFidelity: Bool { useAsymmetricDir || useTwoPopGrain || useHighlightRecovery || useBayerChromaClean }
    var negativeFidelityState: Bool? {
        guard parentStock.supportsNegativeFidelity, stockVariant == nil else { return nil }
        if useFullFidelity { return true }
        if !useAnyFidelity { return false }
        return nil
    }

    func cameraExposure(_ frame: Frame) -> CameraExposure {
        guard frame.raw, autoExposure != true, rawExposure == .camera else { return .init() }
        return CameraExposure(legacyEV: frame.cameraEV ?? 0,
                              curve: rawProfileVersion == RAWExposure.currentProfileVersion ? frame.cameraCurve : nil)
    }

    // Auto replaces the camera baseline. A nil anchor requests a fresh meter.
    // Preserve an imported recipe's exact anchor across unrelated edits.
    func inputAnchor(_ frame: Frame) -> Double? {
        guard frame.raw else { return 0 }
        if autoExposure == true {
            if let replayAnchor { return replayAnchor }
            return !daylightGate && frame.defaultAutoExposure != false ? frame.anchor : nil
        }
        return rawExposure == .linear ? 0 : replayAnchor ?? cameraExposure(frame).anchor
    }

    // Only local library edits pass through this migration. Recipe.replay
    // assigns the original baseline explicitly, including for older recipes.
    mutating func migrateRAWExposure() {
        rawExposure = .camera
        replayAnchor = nil
        frozen = nil
        guard autoExposure == nil else { return }
        autoExposure = false
        // Early negatives had Lab Tech enabled by default. Preserve deliberate
        // metering choices and the opt-in Lab Tech setting on reversal film.
        if intent == .auto && subject == nil && pins.isEmpty {
            if parentStock.slide { otherFamilyAssist = otherFamilyAssist ?? false }
            else { assisted = false }
        }
    }

    // A saved exposure adjustment or replay was made against the old gain.
    // Upgrade only untouched Camera Exposure settings, leaving the edit intact.
    mutating func migrateRAWProfile() {
        let untouched = rawExposure == .camera && autoExposure != true &&
            offset(.exposure) == 0 && !pins.contains(.exposure) && frozen == nil && replayAnchor == nil
        rawProfileVersion = untouched ? RAWExposure.currentProfileVersion : 1
    }

    mutating func selectRAWExposure(_ mode: RAWExposure) {
        rawExposure = mode
        if mode == .camera { rawProfileVersion = RAWExposure.currentProfileVersion }
    }

    var effectiveSlideView: String { slideView ?? "lab_scan" }
    var lightbox: Bool { parentStock.slide && effectiveSlideView == "lightbox" }
    var slideViewName: String { lightbox ? "Lightbox" : "Lab Scan" }

    var scanMaterial: String {
        if parentStock.paper { return "negative" }
        if parentStock.isBW { return "bw" }
        if parentStock.slide { return "reversal" }
        if parentStock.instant { return "instant" }
        return parentStock.id
    }
    var supportsScan: Bool {
        ScanSupport.supported(material: scanMaterial, slideView: effectiveSlideView)
    }
    var canOpenScanWorkspace: Bool {
        ScanSupport.canOpenScanWorkspace(material: scanMaterial)
    }
    var scanDisabledReason: String {
        ScanSupport.disabledReason(material: scanMaterial)
    }
    var scanOutputID: String {
        if parentStock.slide { return effectiveSlideView }
        if parentStock.paper { return parentStock.effectivePaper(paper) ?? "endura" }
        return scanMaterial
    }
    var outputCaption: String {
        if parentStock.slide { return slideViewName }
        if parentStock.paper { return ScanOutputLabels.title(for: scanOutputID) }
        if parentStock.isBW { return String(format: "%@ · G%.1f", (bwTone ?? .neutralFB).title, effectiveBWGrade) }
        if parentStock.instant { return "Instant print" }
        return parentStock.name
    }
    var scanStockKey: String {
        if let virtual { return "virtual:\(virtual.fingerprint)" }
        if let stockVariant { return "\(parentStock.id):variant:\(stockVariant)" }
        let grainTag = stockGrain == true ? "stock" : (areaGrain == true ? "area" : "point")
        return "\(parentStock.id):\(grainTag)"
    }
    var scanStorageKey: String {
        ScanSupport.outputKey(stockKey: scanStockKey, outputID: scanOutputID)
    }
    var activeScan: ScanFinish? {
        guard supportsScan, let scan, !scan.isIdentity else { return nil }
        return scan
    }
    var withScanBypassed: Edit {
        var copy = self
        copy.scan = nil
        return copy
    }
    mutating func preserveScanIfSupported() {
        guard supportsScan else { return }
        if let scan, !scan.isIdentity {
            scans[scanStorageKey] = scan
        } else {
            scans.removeValue(forKey: scanStorageKey)
        }
    }
    mutating func storeScan(_ finish: ScanFinish?, outputDrafts: [String: ScanFinish]? = nil) {
        guard supportsScan else { scan = nil; return }
        // The workspace sends a complete set for this stock. An omitted paper was reset.
        // Single-output edits leave the other finishes alone.
        if parentStock.paper, let outputDrafts {
            let stockKey = scanStockKey
            for code in NegativeOutputCode.allCases where code.rawValue != scanOutputID {
                let key = ScanSupport.outputKey(stockKey: stockKey, outputID: code.rawValue)
                scans[key] = outputDrafts[code.rawValue].flatMap { $0.isIdentity ? nil : $0 }
            }
        }
        scan = finish.flatMap { $0.isIdentity ? nil : $0 }
        scans[scanStorageKey] = scan
    }
    mutating func restoreScanForCurrentOutput() {
        guard supportsScan else {
            scan = nil
            return
        }
        if let saved = scans[scanStorageKey], !saved.isIdentity {
            scan = saved
        } else {
            scan = nil
        }
    }

    var variant: StockVariant? {
        parentStock.variants?.first { $0.id == stockVariant }
    }
    var highlightVariant: String? {
        variant?.isHighlightRecovery == true ? stockVariant : nil
    }
    var independentVariant: String? {
        (stockVariant != nil && variant?.isHighlightRecovery != true) ? stockVariant : nil
    }
    var supportsHalation: Bool {
        stockVariant == nil || variant?.isHighlightRecovery == true
    }
    var versions: StockVersions {
        StockVersions(stock: parentStock.id, area: areaGrain, grain: stockGrain,
                      view: parentStock.slide ? effectiveSlideView : nil,
                      variant: stockVariant, variants: parentStock.variants,
                      negativeFidelity: negativeFidelityState)
    }
    var canBeRollStock: Bool {
        virtual == nil && stockVariant == nil &&
            ((areaGrain == true && stockGrain != true) || !versions.supportsStockGrain)
    }
    mutating func selectVersion(_ version: StockVersion) {
        preserveScanIfSupported()
        if stockVariant != version.variant || areaGrain != version.areaGrain || (stockGrain == true) != version.stockGrain ||
            (version.negativeFidelity != nil && negativeFidelityState != version.negativeFidelity) {
            frozen = nil
        }
        stockVariant = version.variant
        areaGrain = version.areaGrain
        stockGrain = version.stockGrain ? true : nil
        if let fid = version.negativeFidelity {
            highlightRecovery = fid
            asymmetricDir = fid
            twoPopGrain = fid
            bayerChromaClean = fid
        } else if version.variant != nil && parentStock.supportsNegativeFidelity {
            highlightRecovery = false
            asymmetricDir = false
            twoPopGrain = false
            bayerChromaClean = false
        }
        if let view = version.slideView { slideView = view }
        restoreScanForCurrentOutput()
    }
    mutating func selectStock(_ next: Int) {
        preserveScanIfSupported()
        stockVariant = nil
        stockGrain = nil
        areaGrain = true
        highlightRecovery = true
        asymmetricDir = true
        twoPopGrain = true
        bayerChromaClean = true
        if next != index {
            let oldGate = daylightGate
            let oldHR = useHighlightRecovery
            let oldNoise = rawNoiseMode
            let slide = Catalog.shared.stocks[next].slide
            if parentStock.slide != slide {
                let previous = assisted
                assisted = otherFamilyAssist ?? !slide
                otherFamilyAssist = previous
                if slideView == nil { slideView = slide ? "lightbox" : "lab_scan" }
            }
            paper = nil
            index = next
            if autoExposure == true && (oldGate != daylightGate || oldHR != useHighlightRecovery || oldNoise != rawNoiseMode) {
                replayAnchor = nil
            }
        }
        restoreScanForCurrentOutput()
    }

    func offset(_ c: Control) -> Double { manual[c, default: 0] }
    func contribution(_ c: Control, _ stock: Stock) -> Double {
        assisted && !pins.contains(c) ? stock.lab[c.id, default: 0] : 0
    }
    func total(_ c: Control, _ stock: Stock) -> Double { offset(c) + contribution(c, stock) }
}

extension Edit {
    enum CodingKeys: String, CodingKey {
        case crop, geometry, intent, subject, finish, filter, lens_filter
        case areaGrain, wideTIFF, finishScale, oneLight, autoExposure
        case rawExposure, rawProfileVersion, rawChromaClean, rawNoiseVersion, rawBradford, lensShading, replayAnchor, paper, slideView
        case otherFamilyAssist, stockGrain, stockVariant, highlightRecovery
        case asymmetricDir, twoPopGrain, bayerChromaClean, virtual, frozen
        case chemicalAcutance, lensGlass, devProcess, sceneLight
        case outputSpace, enlargerBurn, bwFilter, bwGrade, bwTone, bwSplitSoft, bwSplitHard
        case index, individualStock, assisted, manual, pins
        case scan, scans
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        crop = try c.decodeIfPresent([Double].self, forKey: .crop)
        geometry = try c.decodeIfPresent(CropGeometry.self, forKey: .geometry)?.canonical
        intent = try c.decodeIfPresent(Intent.self, forKey: .intent) ?? .auto
        subject = try c.decodeIfPresent([Double].self, forKey: .subject)
        finish = try c.decodeIfPresent(Finish.self, forKey: .finish) ?? Finish()
        filter = try c.decodeIfPresent(Bool.self, forKey: .filter) ?? false
        lens_filter = try c.decodeIfPresent(LensFilter.self, forKey: .lens_filter)
        areaGrain = try c.decodeIfPresent(Bool.self, forKey: .areaGrain)
        wideTIFF = try c.decodeIfPresent(Bool.self, forKey: .wideTIFF)
        finishScale = try c.decodeIfPresent(Int.self, forKey: .finishScale)
        oneLight = try c.decodeIfPresent(Bool.self, forKey: .oneLight)
        autoExposure = try c.decodeIfPresent(Bool.self, forKey: .autoExposure)
        rawExposure = try c.decodeIfPresent(RAWExposure.self, forKey: .rawExposure)
        rawProfileVersion = try c.decodeIfPresent(Int.self, forKey: .rawProfileVersion)
        rawChromaClean = try c.decodeIfPresent(Bool.self, forKey: .rawChromaClean)
        rawNoiseVersion = try c.decodeIfPresent(Int.self, forKey: .rawNoiseVersion)
        rawBradford = try c.decodeIfPresent(Bool.self, forKey: .rawBradford)
        lensShading = try c.decodeIfPresent(Double.self, forKey: .lensShading)
        replayAnchor = try c.decodeIfPresent(Double.self, forKey: .replayAnchor)
        paper = try c.decodeIfPresent(String.self, forKey: .paper)
        slideView = try c.decodeIfPresent(String.self, forKey: .slideView)
        otherFamilyAssist = try c.decodeIfPresent(Bool.self, forKey: .otherFamilyAssist)
        stockGrain = try c.decodeIfPresent(Bool.self, forKey: .stockGrain)
        stockVariant = try c.decodeIfPresent(String.self, forKey: .stockVariant)
        highlightRecovery = try c.decodeIfPresent(Bool.self, forKey: .highlightRecovery)
        asymmetricDir = try c.decodeIfPresent(Bool.self, forKey: .asymmetricDir)
        twoPopGrain = try c.decodeIfPresent(Bool.self, forKey: .twoPopGrain)
        bayerChromaClean = try c.decodeIfPresent(Bool.self, forKey: .bayerChromaClean)
        chemicalAcutance = try c.decodeIfPresent(Bool.self, forKey: .chemicalAcutance)
        lensGlass = try c.decodeIfPresent(LensGlassMode.self, forKey: .lensGlass)
        devProcess = try c.decodeIfPresent(DevProcessMode.self, forKey: .devProcess)
        sceneLight = try c.decodeIfPresent(SceneLightPrior.self, forKey: .sceneLight)
        outputSpace = try c.decodeIfPresent(OutputColorSpace.self, forKey: .outputSpace)
        enlargerBurn = try c.decodeIfPresent(EnlargerBurn.self, forKey: .enlargerBurn)
        bwFilter = try c.decodeIfPresent(BWContrastFilter.self, forKey: .bwFilter)
        bwGrade = try c.decodeIfPresent(Double.self, forKey: .bwGrade)
        bwTone = try c.decodeIfPresent(BWPaperTone.self, forKey: .bwTone)
        bwSplitSoft = try c.decodeIfPresent(Double.self, forKey: .bwSplitSoft)
        bwSplitHard = try c.decodeIfPresent(Double.self, forKey: .bwSplitHard)
        virtual = try c.decodeIfPresent(VirtualStock.self, forKey: .virtual)
        frozen = try c.decodeIfPresent(Decision.self, forKey: .frozen)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
        individualStock = try c.decodeIfPresent(Bool.self, forKey: .individualStock)
        assisted = try c.decodeIfPresent(Bool.self, forKey: .assisted) ?? true
        manual = try c.decodeIfPresent([Control: Double].self, forKey: .manual) ?? [:]
        pins = try c.decodeIfPresent(Set<Control>.self, forKey: .pins) ?? []
        scan = try c.decodeIfPresent(ScanFinish.self, forKey: .scan)
        scans = try c.decodeIfPresent([String: ScanFinish].self, forKey: .scans) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(crop, forKey: .crop)
        try c.encodeIfPresent(geometry?.canonical, forKey: .geometry)
        try c.encode(intent, forKey: .intent)
        try c.encodeIfPresent(subject, forKey: .subject)
        try c.encode(finish, forKey: .finish)
        try c.encode(filter, forKey: .filter)
        try c.encodeIfPresent(lens_filter, forKey: .lens_filter)
        try c.encodeIfPresent(areaGrain, forKey: .areaGrain)
        try c.encodeIfPresent(wideTIFF, forKey: .wideTIFF)
        try c.encodeIfPresent(finishScale, forKey: .finishScale)
        try c.encodeIfPresent(oneLight, forKey: .oneLight)
        try c.encodeIfPresent(autoExposure, forKey: .autoExposure)
        try c.encodeIfPresent(rawExposure, forKey: .rawExposure)
        try c.encodeIfPresent(rawProfileVersion, forKey: .rawProfileVersion)
        try c.encodeIfPresent(rawChromaClean, forKey: .rawChromaClean)
        if rawChromaClean == true { try c.encodeIfPresent(rawNoiseVersion, forKey: .rawNoiseVersion) }
        try c.encodeIfPresent(rawBradford, forKey: .rawBradford)
        try c.encodeIfPresent(lensShadingStrength > 1e-4 ? (lensShadingStrength * 1000).rounded() / 1000 : nil, forKey: .lensShading)
        try c.encodeIfPresent(replayAnchor, forKey: .replayAnchor)
        try c.encodeIfPresent(paper, forKey: .paper)
        try c.encodeIfPresent(slideView, forKey: .slideView)
        try c.encodeIfPresent(otherFamilyAssist, forKey: .otherFamilyAssist)
        try c.encodeIfPresent(stockGrain, forKey: .stockGrain)
        try c.encodeIfPresent(stockVariant, forKey: .stockVariant)
        try c.encodeIfPresent(highlightRecovery, forKey: .highlightRecovery)
        try c.encodeIfPresent(asymmetricDir, forKey: .asymmetricDir)
        try c.encodeIfPresent(twoPopGrain, forKey: .twoPopGrain)
        try c.encodeIfPresent(bayerChromaClean, forKey: .bayerChromaClean)
        try c.encodeIfPresent(chemicalAcutance == true ? true : nil, forKey: .chemicalAcutance)
        try c.encodeIfPresent(lensGlass, forKey: .lensGlass)
        try c.encodeIfPresent(devProcess, forKey: .devProcess)
        try c.encodeIfPresent(sceneLight, forKey: .sceneLight)
        try c.encodeIfPresent(outputSpace, forKey: .outputSpace)
        try c.encodeIfPresent(enlargerBurn?.isActive == true ? enlargerBurn : nil, forKey: .enlargerBurn)
        try c.encodeIfPresent(bwFilter, forKey: .bwFilter)
        try c.encodeIfPresent(bwGrade, forKey: .bwGrade)
        try c.encodeIfPresent(bwTone, forKey: .bwTone)
        try c.encodeIfPresent(bwSplitSoft, forKey: .bwSplitSoft)
        try c.encodeIfPresent(bwSplitHard, forKey: .bwSplitHard)
        try c.encodeIfPresent(virtual, forKey: .virtual)
        try c.encodeIfPresent(frozen, forKey: .frozen)
        try c.encode(index, forKey: .index)
        try c.encodeIfPresent(individualStock, forKey: .individualStock)
        try c.encode(assisted, forKey: .assisted)
        // Encode manual dictionary and pins set in deterministic key order while
        // preserving Swift's exact wire format so revision hashes never drift across rehashes.
        var manualContainer = c.nestedUnkeyedContainer(forKey: .manual)
        for key in manual.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            try manualContainer.encode(key)
            try manualContainer.encode(manual[key]!)
        }
        try c.encode(pins.sorted(by: { $0.rawValue < $1.rawValue }), forKey: .pins)
        try c.encodeIfPresent(scan, forKey: .scan)
        try c.encode(scans, forKey: .scans)
    }
}

@Observable final class Session: Identifiable {
    let frame: Frame
    let proofStore: ProofStore
    var id: String { frame.id }
    private(set) var edit = Edit()
    private var previous: [Edit] = []
    private var future: [Edit] = []
    private var activeDragKey: String?
    private var dragRecordedUndo = false
    private var dragRecordedHistory = false
    private var dragDirtyEdit = false
    var axis: Control = .exposure
    var showBurnGuides = false
    // These are presentation choices only. Visiting a stage never changes the
    // selected output, meters the frame again, or creates a history entry.
    private(set) var editingStage: EditingStage = .develop
    private var lastOutputControl: Control = .paper
    // The selected axis is the disclosure state, so undo, preview and Lab
    // Tech all address the same controls as the ordinary visual scale.
    var calibratingFilm: Bool {
        stock.slide && editingStage == .develop && (axis == .warmth || axis == .tint)
    }
    private func hasCorrection(_ c: Control) -> Bool {
        edit.offset(c) != 0 || edit.pins.contains(c)
    }
    var hasFilmCalibration: Bool {
        stock.slide && (hasCorrection(.warmth) || hasCorrection(.tint))
    }
    func openFilmCalibration() {
        guard stock.slide, editingStage == .develop else { return }
        activate(hasCorrection(.tint) && !hasCorrection(.warmth) ? .tint : .warmth)
    }
    var stageControls: [Control] {
        if editingStage == .output {
            if stock.isBW { return [.paper] }
            return stock.paper ? [.paper, .warmth, .tint] : []
        }
        if stock.slide { return calibratingFilm ? [.warmth, .tint] : [.exposure] }
        return stock.hasPaper ? [.exposure] : stock.controls
    }
    func title(for control: Control) -> String {
        if control == .exposure && stock.isDigital { return "Exposure" }
        return control == .paper ? EditingStage.outputExposureTitle(edit.scanOutputID) : control.name
    }
    func selectStage(_ stage: EditingStage) {
        // Finish owns an independent, cancelable draft presented by Studio.
        guard stage != .finish, stage != .output || edit.canOpenScanWorkspace else { return }
        audition = nil
        editingStage = stage
        if !stageControls.contains(axis) {
            if stage == .output && stock.hasPaper {
                axis = stageControls.contains(lastOutputControl) ? lastOutputControl : .paper
            } else {
                axis = .exposure
            }
        }
    }
    func chooseOutput(_ code: NegativeOutputCode) {
        guard stock.paper, code.rawValue != edit.scanOutputID else { return }
        let primary = stock.defaultPaper ?? "endura"
        update(historyLabel: "Output · \(code.title)") {
            $0.paper = code.rawValue == primary ? nil : code.rawValue
        }
    }
    func slidePreview(lightbox: Bool) -> Edit {
        var trial = edit
        guard trial.parentStock.slide, trial.lightbox != lightbox else { return trial }
        trial.preserveScanIfSupported()
        trial.slideView = lightbox ? "lightbox" : "lab_scan"
        trial.restoreScanForCurrentOutput()
        return trial
    }
    func chooseSlideView(lightbox: Bool) {
        guard stock.slide, edit.lightbox != lightbox else { return }
        update(historyLabel: lightbox ? "Output · Lightbox" : "Output · Lab Scan") {
            $0.slideView = lightbox ? "lightbox" : "lab_scan"
        }
    }
    var point: CGPoint
    var detailVisible: Bool?
    var pendingLabTechReEvaluation = false
    var canReEvaluateLabTech: Bool { edit.assisted && edit.frozen != nil }
    var pinnedProof: PinnedProofRef?
    var pinnedLayout: ProofCompareLayout = .sideBySide
    var pinnedLinkedView: Bool = true
    var pinnedError: String?
    private(set) var audition: Double?
    var finishPreview: Finish?
    var adjusting: Bool { audition != nil || finishPreview != nil }
    private var stripCenters: [Control: Double] = [:]
    private var reading: (MeterKey, Decision)?
    var meterKey: MeterKey { MeterKey(frame, live) }
    var stock: Stock {
        var item = frame.stocks[edit.index]
        if reading?.0 == meterKey { item.decision = reading?.1 }
        return item
    }
    func meter() async throws {
        let key = meterKey
        let value = try await Darkroom.shared.resolve(frame, live)
        if key == meterKey { reading = (key, value) }
    }
    var printSize: CGSize { Framing(edit.crop).pixels(frame.size, geometry: edit.geometry).size }
    var aspect: CGFloat { printSize.width / printSize.height }
    func selectSubject() {
        let region = Viewport(size: .zero, aspect: aspect).crop(point: point, tileAspect: 1)
        update { $0.subject = Framing($0.crop).source(region, sourceSize: frame.size, geometry: $0.geometry) }
    }
    var filmName: String {
        if let virtual = edit.virtual { return virtual.name }
        guard let badge = edit.versions.badge else { return stock.name }
        return stock.name + " · " + badge
    }
    var current: Double { edit.offset(axis) }

    var choices: [Double] {
        let center = axis.alignCenter(stripCenters[axis], for: current)
        return axis.stops(centeredAt: center, value: current)
    }

    private func alignScales() {
        for control in Control.allCases {
            let value = edit.offset(control)
            stripCenters[control] = control.alignCenter(stripCenters[control], for: value)
        }
    }

    func commitFinish() {
        guard let finishPreview else { return }
        update(historyLabel: "Film settings", coalesceKey: "develop:finish") { $0.finish = finishPreview }
    }
    var canUndo: Bool { !previous.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var live: Edit {
        var copy = edit
        if let finishPreview { copy.finish = finishPreview }
        if let audition, audition != current {
            copy.manual[axis] = audition
            if copy.pins.contains(axis) { copy.frozen = nil }
        }
        return copy
    }
    convenience init(_ frame: Frame) {
        self.init(frame, savedData: Self.testing ? nil : UserDefaults.standard.data(forKey: frame.editKey), proofStore: .shared)
    }

    init(_ frame: Frame, savedData: Data?, proofStore: ProofStore = .shared) {
        self.frame = frame
        self.proofStore = proofStore
        var initial = Edit.fresh(for: frame)
        if frame.raw { initial.rawNoiseVersion = frame.initialRawNoiseVersion }
        initial.crop = frame.initialCrop
        edit = initial
        var migrated = false
        if let data = savedData,
           var saved = try? JSONDecoder().decode(Edit.self, from: data), frame.stocks.indices.contains(saved.index) {
            if frame.raw && saved.rawExposure == nil {
                saved.migrateRAWExposure()
                migrated = true
            }
            if frame.raw && saved.rawProfileVersion == nil {
                saved.migrateRAWProfile()
                migrated = true
            }
            if saved.autoExposure == nil { saved.autoExposure = false }
            if saved.areaGrain == nil { saved.areaGrain = saved.stockGrain == true && saved.virtual == nil }
            if saved.finishScale == nil {
                if frame.stocks[saved.index].id == "cinestill800t" {
                    saved.finish.halation = min(2.0, (saved.finish.halation / 0.7 * 1000).rounded() / 1000)
                }
                saved.finishScale = 1
            }
            edit = saved
        }
        switch frame.name {
        case "Breakwater": point = CGPoint(x: 0.665, y: 0.716)
        case "Headland": point = CGPoint(x: 0.432, y: 0.438)
        default: point = CGPoint(x: 0.5, y: 0.5)
        }
        alignScales()
        if migrated { saveEdit() }
    }
    static let testing = ProcessInfo.processInfo.arguments.contains("-Testing")
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil
    private func saveEdit() {
        guard !Self.testing, let data = try? JSONEncoder().encode(edit) else { return }
        UserDefaults.standard.set(data, forKey: frame.editKey)
    }
    private func restore(_ value: Edit) {
        audition = nil
        finishPreview = nil
        // A color scale on a different material must not open Advanced.
        if value.parentStock.slide && !edit.parentStock.slide { axis = .exposure }
        edit = value
        if !value.assisted || value.frozen == nil {
            pendingLabTechReEvaluation = false
        }
        alignScales()
        if activeDragKey != nil {
            dragDirtyEdit = true
        } else {
            saveEdit()
        }
        selectStage(edit.canOpenScanWorkspace ? editingStage : .develop)
    }
    func update(replay: Bool = false, preserveFrozen: Bool = false, manageScan: Bool = true,
                historyLabel: String? = nil, coalesceKey: String? = nil,
                _ change: (inout Edit) -> Void) {
        var copy = edit
        change(&copy)
        if !replay && manageScan && (copy.scanStorageKey != edit.scanStorageKey || copy.supportsScan != edit.supportsScan) {
            if copy.scan == edit.scan {
                if edit.supportsScan {
                    if let s = edit.scan, !s.isIdentity { copy.scans[edit.scanStorageKey] = s }
                    else { copy.scans.removeValue(forKey: edit.scanStorageKey) }
                }
                copy.restoreScanForCurrentOutput()
            } else {
                copy.storeScan(copy.scan)
            }
        }
        let anchorChanged = copy.autoExposure == true
            ? (edit.daylightGate != copy.daylightGate || edit.useHighlightRecovery != copy.useHighlightRecovery
               || edit.rawNoiseMode != copy.rawNoiseMode
               || edit.useRawBradford != copy.useRawBradford
               || abs(edit.lensShadingStrength - copy.lensShadingStrength) > 1e-4)
            : edit.rawExposure != copy.rawExposure || edit.cameraExposure(frame) != copy.cameraExposure(frame)
        if !replay && (edit.autoExposure != copy.autoExposure || anchorChanged) {
            copy.replayAnchor = nil
        }
        if !replay && !preserveFrozen && MeterKey(frame, edit) != MeterKey(frame, copy) { copy.frozen = nil }
        audition = nil
        finishPreview = nil
        guard copy != edit else { return }
        let changedStock = copy.index != edit.index || copy.virtual != edit.virtual || copy.stockVariant != edit.stockVariant
        if activeDragKey == nil || !dragRecordedUndo {
            previous.append(edit)
            if previous.count > 80 { previous.removeFirst() }
            future.removeAll()
            dragRecordedUndo = activeDragKey != nil
        }
        restore(copy)
        let resolvedLabel = historyLabel ?? inferHistoryLabel(changedStock: changedStock, edit: copy)
        recordHistory(label: resolvedLabel, coalesceKey: coalesceKey ?? activeDragKey)
    }

    private func inferHistoryLabel(changedStock: Bool, edit: Edit) -> String {
        if changedStock { return "Stock · \(edit.stockName)" }
        if editingStage == .output { return "Output · \(edit.stockName) (\(edit.outputCaption))" }
        return "Develop · \(edit.stockName)"
    }

    func beginDrag(coalesceKey: String) {
        activeDragKey = coalesceKey
        dragRecordedUndo = false
        dragRecordedHistory = false
        dragDirtyEdit = false
    }

    func endDrag() {
        let hadDrag = activeDragKey != nil
        let dirtyEdit = dragDirtyEdit
        activeDragKey = nil
        dragRecordedUndo = false
        dragRecordedHistory = false
        dragDirtyEdit = false
        if dirtyEdit { saveEdit() }
        if hadDrag { proofStore.persist() }
    }

    var historyRecord: FrameHistoryRecord {
        proofStore.record(for: frame.id)
    }

    var activeDecision: Decision? {
        effectiveDecisionForSnapshot()
    }

    func effectiveDecisionForSnapshot(override: Decision? = nil) -> Decision? {
        override ?? edit.frozen ?? stock.decision
    }

    /// Atomically applies a batch edit state (used by commit, rollback, and single-step group undo/redo)
    /// without disturbing the session's independent single-frame undo stack.
    func applyBatchState(_ next: Edit, decision: Decision?, historyLabel: String?, recordHistory: Bool = true) {
        endDrag()
        restore(next)
        if next.frozen == nil {
            if let decision {
                reading = (MeterKey(frame, next), decision)
            } else if reading?.0 != MeterKey(frame, next) {
                reading = nil
            }
        }
        if recordHistory, let historyLabel {
            self.recordHistory(
                label: historyLabel,
                coalesceKey: nil,
                editOverride: next,
                decisionOverride: decision ?? effectiveDecisionForSnapshot()
            )
        }
    }

    func recordHistory(label: String, coalesceKey: String? = nil, timestamp: Date = Date(),
                       editOverride: Edit? = nil, decisionOverride: Decision? = nil) {
        var snapshot = editOverride ?? edit
        let dec = decisionOverride ?? (editOverride == nil ? effectiveDecisionForSnapshot() : snapshot.frozen)
        if snapshot.assisted, let dec {
            snapshot.frozen = dec
        }
        guard let editData = try? ProofCoding.encodeEdit(snapshot) else { return }
        let decData = dec.flatMap { try? ProofCoding.encodeDecision($0) }
        let key = coalesceKey ?? activeDragKey
        let entry = FrameHistoryEntry(
            timestamp: timestamp,
            label: label,
            coalesceKey: key,
            stockID: snapshot.parentStock.id,
            stockName: snapshot.stockName,
            outputID: snapshot.scanOutputID,
            outputLabel: snapshot.outputCaption,
            hasScan: snapshot.activeScan != nil,
            variantID: snapshot.stockVariant,
            virtualFingerprint: snapshot.virtual?.fingerprint,
            editData: editData,
            decisionData: decData
        )
        proofStore.appendHistory(
            frameID: frame.id,
            entry: entry,
            persistNow: activeDragKey == nil,
            forceCoalesce: activeDragKey != nil && dragRecordedHistory
        )
        if activeDragKey != nil { dragRecordedHistory = true }
    }

    func availability(
        for proof: NamedProof,
        originalExistsOverride: Bool? = nil,
        knownStockIDsOverride: Set<String>? = nil,
        availableVariantsOverride: Set<String>? = nil
    ) -> ProofAvailability {
        proofStore.availability(
            for: proof,
            frame: frame,
            originalExistsOverride: originalExistsOverride,
            knownStockIDsOverride: knownStockIDsOverride,
            availableVariantsOverride: availableVariantsOverride
        )
    }

    func availability(
        for entry: FrameHistoryEntry,
        originalExistsOverride: Bool? = nil,
        knownStockIDsOverride: Set<String>? = nil,
        availableVariantsOverride: Set<String>? = nil
    ) -> ProofAvailability {
        proofStore.availability(
            for: entry,
            frame: frame,
            originalExistsOverride: originalExistsOverride,
            knownStockIDsOverride: knownStockIDsOverride,
            availableVariantsOverride: availableVariantsOverride
        )
    }

    @discardableResult
    func saveNamedProof(name: String, editOverride: Edit? = nil, decisionOverride: Decision? = nil) -> NamedProof? {
        var snapshot = editOverride ?? edit
        let dec = decisionOverride ?? (editOverride == nil ? effectiveDecisionForSnapshot() : snapshot.frozen)
        if snapshot.assisted, let dec {
            snapshot.frozen = dec
        }
        guard let editData = try? ProofCoding.encodeEdit(snapshot) else { return nil }
        let decData = dec.flatMap { try? ProofCoding.encodeDecision($0) }
        let proof = NamedProof(
            name: name,
            schemaVersion: snapshot.activeScan != nil ? 2 : 1,
            sourceName: frame.name,
            stockID: snapshot.parentStock.id,
            stockName: snapshot.stockName,
            outputID: snapshot.scanOutputID,
            outputLabel: snapshot.outputCaption,
            hasScan: snapshot.activeScan != nil,
            variantID: snapshot.stockVariant,
            virtualFingerprint: snapshot.virtual?.fingerprint,
            editData: editData,
            decisionData: decData
        )
        return proofStore.saveProof(frameID: frame.id, proof: proof)
    }

    func renameNamedProof(id: String, to newName: String) {
        proofStore.renameProof(frameID: frame.id, id: id, to: newName)
    }

    @discardableResult
    func duplicateNamedProof(id: String) -> NamedProof? {
        proofStore.duplicateProof(frameID: frame.id, id: id)
    }

    func deleteNamedProof(id: String) {
        proofStore.deleteProof(frameID: frame.id, id: id)
    }

    /// Restores a Named Proof as a NEW undoable edit, keeping the working version on the undo stack.
    func restoreNamedProof(_ proof: NamedProof) throws {
        let avail = availability(for: proof)
        if case .unavailable(let reason) = avail { throw Failure(reason) }
        try restoreSnapshotData(editData: proof.editData, decisionData: proof.decisionData,
                                label: "Restore proof · \(proof.name)")
    }

    /// Restores a history step as a NEW undoable edit, keeping the working version on the undo stack.
    func restoreHistoryEntry(_ entry: FrameHistoryEntry) throws {
        let avail = availability(for: entry)
        if case .unavailable(let reason) = avail { throw Failure(reason) }
        try restoreSnapshotData(editData: entry.editData, decisionData: entry.decisionData,
                                label: "Restore · \(entry.label)")
    }

    private func restoreSnapshotData(editData: Data, decisionData: Data?, label: String) throws {
        var decoded = try ProofCoding.decodeEdit(editData)
        if decoded.assisted, let decisionData, let frozen = try? ProofCoding.decodeDecision(decisionData) {
            decoded.frozen = frozen
        }
        endDrag()
        update(replay: true, preserveFrozen: true, manageScan: false,
               historyLabel: label, coalesceKey: nil) { $0 = decoded }
    }

    // MARK: - Pin & Compare (read-only; never modifies active edit or export)

    func pinNamedProof(_ proof: NamedProof) {
        let avail = availability(for: proof)
        if case .unavailable(let reason) = avail {
            pinnedError = reason
            return
        }
        let decoded = try? ProofCoding.decodeEdit(proof.editData)
        let sameCrop = decoded?.crop == edit.crop && decoded?.geometry == edit.geometry
        let ref = PinnedProofRef(
            id: "proof:\(proof.id)",
            kind: .namedProof,
            frameID: frame.id,
            title: proof.name,
            subtitle: "\(proof.stockName) · \(proof.outputLabel)",
            editData: proof.editData,
            decisionData: proof.decisionData,
            sameComposition: sameCrop
        )
        installPinnedProof(ref)
    }

    func pinHistoryEntry(_ entry: FrameHistoryEntry) {
        let avail = availability(for: entry)
        if case .unavailable(let reason) = avail {
            pinnedError = reason
            return
        }
        let decoded = try? ProofCoding.decodeEdit(entry.editData)
        let sameCrop = decoded?.crop == edit.crop && decoded?.geometry == edit.geometry
        let ref = PinnedProofRef(
            id: "history:\(entry.id)",
            kind: .historyStep,
            frameID: frame.id,
            title: entry.label,
            subtitle: "\(entry.stockName) · \(entry.outputLabel)",
            editData: entry.editData,
            decisionData: entry.decisionData,
            sameComposition: sameCrop
        )
        installPinnedProof(ref)
    }

    func pinOtherFrame(_ other: Session) {
        pinOtherFrame(frame: other.frame, edit: other.edit, decision: other.effectiveDecisionForSnapshot())
    }

    func pinOtherFrame(frame otherFrame: Frame, edit otherEdit: Edit, decision otherDecision: Decision? = nil) {
        guard FileManager.default.fileExists(atPath: otherFrame.url.path) else {
            pinnedError = "Original photograph ‘\(otherFrame.name)’ is missing or unreachable."
            return
        }
        var snapshot = otherEdit
        if snapshot.assisted, let otherDecision {
            snapshot.frozen = otherDecision
        }
        guard let editData = try? ProofCoding.encodeEdit(snapshot) else {
            pinnedError = "Could not freeze comparison snapshot for ‘\(otherFrame.name)’."
            return
        }
        let decData = otherDecision.flatMap { try? ProofCoding.encodeDecision($0) }
        let ref = PinnedProofRef(
            id: "frame:\(otherFrame.id)",
            kind: .otherFrame,
            frameID: otherFrame.id,
            title: otherFrame.name,
            subtitle: "\(snapshot.stockName) · \(snapshot.outputCaption)",
            editData: editData,
            decisionData: decData,
            sameComposition: false
        )
        installPinnedProof(ref)
    }

    func unpinProof() {
        pinnedProof = nil
        pinnedError = nil
    }

    private func installPinnedProof(_ ref: PinnedProofRef) {
        pinnedProof = ref
        pinnedLinkedView = ref.sameComposition
        pinnedError = nil
    }

    func renderPinnedProof(
        using darkroom: Darkroom = .shared,
        framesByID: [String: Frame] = [:],
        resolution: Resolution = .proof
    ) async throws -> CGImage {
        guard let ref = pinnedProof else {
            throw Failure("No proof is currently pinned.")
        }
        return try await proofStore.renderPinned(
            ref,
            using: darkroom,
            fallbackFrame: frame,
            framesByID: framesByID,
            resolution: resolution
        )
    }
    /// Commits a Scan workspace draft (and optional negative output paper switch) as one
    /// undoable edit while preserving proofed Lab Tech totals by default.
    func applyScanDraft(_ finish: ScanFinish, outputPaper: String? = nil,
                        outputDrafts: [String: ScanFinish]? = nil, frozenDecision: Decision? = nil) {
        let prevOutput = edit.scanOutputID
        let prevDecision = frozenDecision ?? edit.frozen ?? stock.decision
        let outputChanged = edit.parentStock.paper && outputPaper != nil && outputPaper != prevOutput
        let targetOutputLabel = outputPaper.map(ScanOutputLabels.title(for:)) ?? edit.outputCaption
        let label = outputChanged
            ? "Finish · \(edit.stockName) (\(targetOutputLabel))"
            : (finish.isIdentity ? "Finish · Reset (\(targetOutputLabel))" : "Finish · \(edit.stockName) (\(targetOutputLabel))")
        update(preserveFrozen: true, manageScan: false, historyLabel: label, coalesceKey: nil) { copy in
            if copy.parentStock.slide {
                copy.preserveScanIfSupported()
                copy.slideView = "lab_scan"
                copy.restoreScanForCurrentOutput()
            } else if copy.parentStock.paper, let paperCode = outputPaper {
                copy.preserveScanIfSupported()
                let defaultPaper = copy.parentStock.defaultPaper ?? "endura"
                copy.paper = (paperCode == defaultPaper) ? nil : paperCode
                copy.restoreScanForCurrentOutput()
            }
            copy.storeScan(finish, outputDrafts: outputDrafts)
            if copy.assisted, outputChanged || copy.frozen != nil, let decision = prevDecision {
                copy.frozen = decision
            }
        }
        pendingLabTechReEvaluation = outputChanged && edit.assisted && edit.frozen != nil
    }
    /// Explicitly clears any frozen Lab Tech decision so Lab Tech evaluates fresh for the
    /// current output paper, recorded as its own separate undoable action.
    func reEvaluateLabTechForCurrentOutput() {
        pendingLabTechReEvaluation = false
        guard edit.assisted, edit.frozen != nil else { return }
        update(preserveFrozen: true, manageScan: false, historyLabel: "Re-evaluate Lab Tech") { $0.frozen = nil }
    }
    func activate(_ newAxis: Control) {
        guard stock.controls.contains(newAxis) else { return }
        audition = nil
        if stock.hasPaper && newAxis != .exposure {
            editingStage = .output
            lastOutputControl = newAxis
        } else {
            editingStage = .develop
        }
        axis = newAxis
    }
    func resetRAWExposure() {
        guard frame.raw else { return }
        update {
            $0.selectRAWExposure(.camera)
            $0.autoExposure = false
            if $0.offset(.exposure) != 0 { $0.manual[.exposure] = 0 }
            $0.replayAnchor = nil
        }
    }
    func preview(_ value: Double?) {
        audition = value.map { axis.bounded($0, from: current) }
    }
    func apply(recenter: Bool = false) {
        guard let audition else { return }
        let value = audition
        if current == value || (value != 0 && abs(current - value) < 0.00001) {
            self.audition = nil
            if recenter { stripCenters[axis] = axis.center(around: current) }
            return
        }
        if recenter { stripCenters[axis] = axis.center(around: value) }
        update(historyLabel: "\(title(for: axis)) \(axis.shortLabel(value, unit: axis.ev))",
               coalesceKey: "develop:\(axis.rawValue)") { $0.manual[axis] = value }
    }
    func nudge(_ amount: Double) {
        preview(current + amount)
        apply()
    }
    func pin(_ c: Control) {
        let value = edit.total(c, stock)
        update {
            if $0.pins.contains(c) {
                $0.pins.remove(c)
            } else {
                $0.manual[c] = value
                $0.pins.insert(c)
            }
        }
    }
    func undo() {
        guard let last = previous.popLast() else { return }
        future.append(edit)
        restore(last)
    }
    func redo() {
        guard let next = future.popLast() else { return }
        previous.append(edit)
        restore(next)
    }
}

enum Mode: String, CaseIterable, Identifiable {
    case develop = "Develop", compare = "Compare", strips = "Test strips"
    var id: String { rawValue }
}

struct Layout {
    let size: CGSize
    var width: CGFloat { size.width }
    var stacked: Bool { width < 980 || size.height > width }
    var isOpticalLandscape: Bool { !stacked && width >= 980 }
    var railWidth: CGFloat { 384 }
    var compact: Bool { width < 655 }
    var short: Bool { size.height < 620 }
    var margin: CGFloat { compact ? 14 : 24 }
    var stock: CGFloat { min(244, width * 0.183) }
    var lab: CGFloat { min(296, width * 0.224) }
    var gutter: CGFloat { max(14, min(28, (width - 720) / 22)) }
    var stripWidth: CGFloat {
        if isOpticalLandscape {
            return max(260, min(780, width - railWidth - 48))
        }
        return stacked ? width - 2 * margin : width - stock - lab - 2 * gutter - 2
    }
    var tileWidth: CGFloat { (stripWidth - 12) / 5 }
    var tileHeight: CGFloat {
        if isOpticalLandscape {
            return min(82, max(54, tileWidth * 0.56))
        }
        return min(short ? 50 : 94, max(48, tileWidth * 0.59))
    }
    var tileAspect: CGFloat { tileWidth / max(1, tileHeight) }
    var scaleTitleHeight: CGFloat { stripWidth < 540 ? 54 : 46 }
    var tapeHeight: CGFloat { short ? 40 : 44 }
    // Allocate the tape and its 15 pt range bar to the slide proofs.
    var slideProofSize: CGSize {
        CGSize(width: (stripWidth - 3) / 2, height: tileHeight + tapeHeight + 15)
    }
    var opticalSlideProofSize: CGSize {
        CGSize(width: (stripWidth - 6) / 2, height: tileHeight)
    }
    var type: CGFloat { min(18, max(14, width / 72)) }
}
