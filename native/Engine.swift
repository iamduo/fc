import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// Use the SwiftUI property wrapper directly, including with SDKs that also export a State macro.
typealias ViewState<Value> = SwiftUI.State<Value>
typealias Object = [String:Any]
struct Edit: Codable, Equatable {
    struct Finish: Codable, Equatable {
        var grain = 1.0, halation = 1.0, diffusion = 1.0, gate_mm = 36.0
        var seed = 137
    }
    var material = "negative" {
        didSet {
            if material != "negative" {
                highlight_recovery = nil
                asymmetric_dir = nil
                two_pop_grain = nil
                bayer_chroma_clean = nil
            }
            let slide = material == "reversal"
            guard slide != (oldValue == "reversal") else { return }
            // Each family remembers its own Lab Tech switch, including through roll changes.
            let prior = assist
            assist = inactiveAssist ?? !slide
            // Omit defaults so a freshly opened edit round-trips via the worker.
            inactiveAssist = prior == (oldValue != "reversal") ? nil : prior
            if slide_view == nil { slide_view = slide ? "lightbox" : "lab_scan" }
        }
    }
    var assist = true, intent = "auto"
    var inactiveAssist: Bool?
    var slide_view: String?
    // Only an existing reversal edit can decode without a viewing choice.
    var effectiveSlideView: String { slide_view ?? (material == "reversal" ? "lab_scan" : "lightbox") }
    var slide_stock = "ektachrome100"
    var negative_stock: String?
    var negativeStock: String { negative_stock ?? "portra400" }
    var instant_stock: String?
    var instantStock: String { instant_stock ?? "fp100c" }
    var bw_stock: String?
    var bwStock: String { bw_stock ?? "acros100" }
    var bw_filter: BWContrastFilter? = nil
    var bw_grade: Double? = nil
    var bw_tone: BWPaperTone? = nil
    var bw_split_soft: Double? = nil
    var bw_split_hard: Double? = nil
    var effectiveBWGrade: Double { bw_grade ?? 2.0 }
    var isBWSplitGrade: Bool { material == "bw" && (bw_split_soft != nil || bw_split_hard != nil) }
    var filter_81c = false
    var lens_filter: LensFilter?
    var lens: LensFilter? {
        get { filter_81c ? .warm : lens_filter }
        set {
            // Decoding a saved edit writes the stored fields directly. Only
            // changing glass opts an older experiment into corrected filters.
            if newValue != lens, stock_variant != nil {
                stock_variant = StockVariant.current(stock_variant, in: stockVariants(for: stockID))
            }
            filter_81c = newValue == .warm
            lens_filter = filter_81c ? nil : newValue
        }
    }
    var stock_grain: Bool?
    var area_grain: Bool? = true
    var stock_variant: String?
    var highlight_recovery: Bool? = nil
    var asymmetric_dir: Bool? = nil
    var two_pop_grain: Bool? = nil
    var bayer_chroma_clean: Bool? = nil
    var chemical_acutance: Bool? = nil
    var lens_glass: LensGlassMode? = nil
    var dev_process: DevProcessMode? = nil
    var scene_light: SceneLightPrior? = nil
    var output_space: OutputColorSpace? = nil
    var enlarger_burn: EnlargerBurn? = nil
    var wide_tiff: Bool? = true
    // Edits made before this switch always metered the RAW on import.
    var auto_exposure: Bool? = false
    var autoExposure: Bool { auto_exposure ?? true }
    var raw_exposure: RAWExposure?
    var rawExposure: RAWExposure { raw_exposure ?? .linear }
    var raw_profile_version: Int?
    // Only new RAW edits opt in. A missing key preserves the old stock-specific behavior.
    var raw_chroma_clean: Bool?
    var raw_noise_version: Int?
    // Missing in pre-default saved edits; defaults to on for RAWs unless explicitly false (or replayed from a legacy recipe).
    var raw_bradford: Bool? = nil
    var rawBradford: Bool { raw_bradford != false }
    var lens_shading: Double? = nil
    var lensShading: Double { max(0.0, min(1.0, lens_shading ?? 0.0)) }
    var isDigital: Bool { material == "neutral" || material == "natural" }
    var one_light: Bool?
    var paper: String?
    var crop: [Double]?
    var geometry: CropGeometry?
    var subject: [Double]?
    var manual = ["film_ev":0.0,"print_ev":0.0,"warmth":0.0,"tint":0.0]
    var locks: [String] = []
    var finish = Finish()
    var finish_scale: Int? = 1
    var virtual: VirtualStock?
    var scan: ScanFinish? = nil
    var scans: [String: ScanFinish]? = nil

    init(material: String = "negative", assist: Bool? = nil, intent: String = "auto",
         slide_stock: String = "ektachrome100", negative_stock: String? = nil,
         instant_stock: String? = nil, virtual: VirtualStock? = nil, raw: Bool = false) {
        self.material = material
        self.assist = assist ?? (!raw && material != "reversal")
        self.raw_exposure = raw ? .camera : nil
        self.raw_profile_version = raw ? RAWExposure.currentProfileVersion : nil
        self.raw_chroma_clean = raw ? true : nil
        self.raw_noise_version = raw ? RAWNoise.currentVersion : nil
        self.raw_bradford = raw ? true : nil
        if raw && material == "reversal" { inactiveAssist = false }
        self.intent = intent
        self.slide_view = material == "reversal" ? "lightbox" : nil
        self.slide_stock = slide_stock
        self.negative_stock = negative_stock
        let isNeg = material == "negative"
        self.highlight_recovery = isNeg ? true : nil
        self.asymmetric_dir = isNeg ? true : nil
        self.two_pop_grain = isNeg ? true : nil
        self.bayer_chroma_clean = isNeg ? true : nil
        self.instant_stock = instant_stock
        self.virtual = virtual
    }

    // Match filmcomputer.photo.RAWS before the first worker or contact sheet request.
    private static let rawExtensions: Set<String> = [
        "arw", "cr2", "cr3", "crw", "dng", "erf", "fff", "iiq", "mef", "mos", "mrw", "nef",
        "nrw", "orf", "pef", "raf", "raw", "rw2", "rwl", "sr2", "srf", "srw", "x3f", "3fr"
    ]
    static func isRaw(_ source: URL) -> Bool {
        rawExtensions.contains(source.pathExtension.lowercased())
    }
    init(for source: URL) {
        self.init(raw: Self.isRaw(source))
    }

    mutating func migrateLegacyFinish() {
        guard finish_scale == nil else { return }
        if material == "negative" && negativeStock == "cinestill800t" {
            finish.halation = min(2.0, (finish.halation / 0.7 * 1000).rounded() / 1000)
        }
        finish_scale = 1
    }
    var defaultPaper: String? {
        guard material == "negative" else { return nil }
        switch negativeStock {
        case "pro400h", "superia400", "fujic200", "natura1600", "reala100", "pro160s", "pro160c":
            return "crystal_archive"
        case "vision3_250d", "vision3_50d", "vision3_200t", "vision3_500t",
             "eterna500", "eterna_vivid500", "exr_100t", "eastman_5247":
            return "kodak_2383"
        case "aerocolor125":
            return "lab_scan_m"
        default:
            return "endura"
        }
    }
    var isUnderReview: Bool {
        virtual == nil && underReviewStocks.contains(stockID)
    }
    var effectivePaper: String? {
        guard material == "negative" else { return nil }
        return paper ?? defaultPaper
    }
    var outputBadge: String? {
        if material == "reversal" { return effectiveSlideView == "lightbox" ? "Lightbox" : "Lab Scan" }
        guard material == "negative", let p = paper, p != defaultPaper else { return nil }
        switch p {
        case "endura": return "Endura"
        case "crystal_archive": return "CA II"
        case "kodak_2383": return "2383"
        case "lab_scan_m": return "Scan M"
        case "drum_scan": return "Drum"
        default: return nil
        }
    }
    var outputCaption: String {
        switch material {
        case "negative":
            switch effectivePaper {
            case "crystal_archive": return "Crystal Archive II paper"
            case "kodak_2383": return "Kodak 2383 print"
            case "lab_scan_m": return "ISO 5-3 Status M scan"
            case "drum_scan": return "4×5 PMT Drum Scan"
            default: return "Portra Endura paper"
            }
        case "reversal": return effectiveSlideView == "lightbox" ? "D50 Lightbox" : "Lab Scan"
        case "instant": return "Instant peel-apart print"
        case "bw":
            let toneTitle = (bw_tone ?? .neutralFB).title
            return String(format: "%@ · G%.1f", toneTitle, effectiveBWGrade)
        case "original": return "Direct positive"
        case "natural": return "Natural 2D color"
        default: return "sRGB baseline"
        }
    }
    var stockLabCaption: String {
        switch material {
        case "negative":
            switch effectivePaper {
            case "crystal_archive": return "Crystal Archive print"
            case "kodak_2383": return "Kodak 2383 print"
            case "lab_scan_m": return "Lab Scan M"
            case "drum_scan": return "4×5 Drum Scan"
            default: return "Endura print"
            }
        case "instant": return "Instant print"
        case "bw": return outputCaption
        case "reversal": return outputCaption
        default: return "D50 lightbox"
        }
    }
    var stockName: String {
        if let virtual { return virtual.name }
        switch material {
        case "reversal":
            let full = slideStocks.first { $0.0 == slide_stock }?.1 ?? "Slide film"
            return String(full.split(separator: " ").dropFirst().joined(separator: " "))
        case "negative":
            return negativeStocks.first { $0.0 == negativeStock }?.1 ?? "Portra 400"
        case "instant":
            return instantStocks.first { $0.0 == instantStock }?.1 ?? "FP-100C"
        case "bw":
            return bwStocks.first { $0.0 == bwStock }?.1 ?? "Acros 100 II"
        case "original": return "Original 01"
        case "natural": return "Natural"
        default: return "Neutral"
        }
    }
    var scanStockKey: String {
        if let virtual { return "virtual:\(virtual.fingerprint)" }
        if let variant = stock_variant { return "variant:\(variant)" }
        return stockID
    }
    var scanOutputID: String {
        if material == "reversal" { return effectiveSlideView }
        if material == "negative" { return effectivePaper ?? "endura" }
        return material
    }
    var scanStorageKey: String {
        ScanSupport.outputKey(stockKey: scanStockKey, outputID: scanOutputID)
    }
    var activeScan: ScanFinish? {
        guard let s = scan, !s.isIdentity,
              ScanSupport.supported(material: material, slideView: effectiveSlideView) else {
            return nil
        }
        return s
    }
    func scanForScanWorkspace() -> ScanFinish {
        let targetOutput = material == "reversal" ? "lab_scan" : scanOutputID
        let key = ScanSupport.outputKey(stockKey: scanStockKey, outputID: targetOutput)
        if let stored = scans?[key] { return stored }
        if scanOutputID == targetOutput, let current = scan { return current }
        return .identity
    }
    mutating func storeScan(_ value: ScanFinish?, forOutput outputOverride: String? = nil) {
        let targetOutput = outputOverride ?? scanOutputID
        let key = ScanSupport.outputKey(stockKey: scanStockKey, outputID: targetOutput)
        var map = scans ?? [:]
        if let v = value, !v.isIdentity {
            map[key] = v
            if targetOutput == scanOutputID { scan = v }
        } else {
            map.removeValue(forKey: key)
            if targetOutput == scanOutputID { scan = nil }
        }
        scans = map.isEmpty ? nil : map
    }
    mutating func switchScanOutput(from previousKey: String) {
        var map = scans ?? [:]
        if let current = scan, !current.isIdentity {
            map[previousKey] = current
        } else {
            map.removeValue(forKey: previousKey)
        }
        scans = map.isEmpty ? nil : map
        if ScanSupport.supported(material: material, slideView: effectiveSlideView) {
            scan = scans?[scanStorageKey]
        } else {
            scan = nil
        }
    }
    var json: Object {
        var settings = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? Object) ?? [:]
        // Keep point sampling in a pre-v2 replay even after the next edit
        // removes the frozen decision. New edits already have area_grain.
        let effectiveArea = area_grain ?? (stock_grain == true && virtual == nil)
        settings["area_grain"] = effectiveArea
        settings["wide_tiff"] = wide_tiff ?? false
        settings["auto_exposure"] = autoExposure
        if material == "negative" && stock_variant == nil && effectiveArea && stock_grain != true {
            settings["highlight_recovery"] = highlight_recovery ?? false
            settings["asymmetric_dir"] = asymmetric_dir ?? false
            settings["two_pop_grain"] = two_pop_grain ?? false
            settings["bayer_chroma_clean"] = bayer_chroma_clean ?? false
        } else {
            settings.removeValue(forKey: "highlight_recovery")
            settings.removeValue(forKey: "asymmetric_dir")
            settings.removeValue(forKey: "two_pop_grain")
            settings.removeValue(forKey: "bayer_chroma_clean")
        }
        // The worker defaults a missing key to the new RAW policy. Even snapshots
        // predating raw_exposure must send an explicit legacy value in transit.
        settings["raw_chroma_clean"] = raw_chroma_clean ?? false
        if raw_chroma_clean != true { settings.removeValue(forKey: "raw_noise_version") }
        settings["raw_bradford"] = rawBradford
        let ls = lensShading
        if ls > 1e-4 { settings["lens_shading"] = (ls * 1000).rounded() / 1000 } else { settings.removeValue(forKey: "lens_shading") }
        if !isDigital {
            if chemical_acutance == true { settings["chemical_acutance"] = true } else { settings.removeValue(forKey: "chemical_acutance") }
            if let g = lens_glass { settings["lens_glass"] = g.rawValue } else { settings.removeValue(forKey: "lens_glass") }
            if let d = dev_process { settings["dev_process"] = d.rawValue } else { settings.removeValue(forKey: "dev_process") }
            if let l = scene_light { settings["scene_light"] = l.rawValue } else { settings.removeValue(forKey: "scene_light") }
            if let cs = output_space { settings["output_space"] = cs.rawValue } else { settings.removeValue(forKey: "output_space") }
            if (material == "negative" || material == "bw"), let b = enlarger_burn, b.isActive {
                settings["enlarger_burn"] = b.canonicalDict()
            } else {
                settings.removeValue(forKey: "enlarger_burn")
            }
            if material == "bw" {
                if bwStock != "acros100" { settings["bw_stock"] = bwStock } else { settings.removeValue(forKey: "bw_stock") }
                if let bf = bw_filter { settings["bw_filter"] = bf.rawValue } else { settings.removeValue(forKey: "bw_filter") }
                if let bg = bw_grade, abs(bg - 2.0) > 1e-4 { settings["bw_grade"] = (bg * 100).rounded() / 100 } else { settings.removeValue(forKey: "bw_grade") }
                if let bt = bw_tone, bt != .neutralFB { settings["bw_tone"] = bt.rawValue } else { settings.removeValue(forKey: "bw_tone") }
                if bw_split_soft != nil || bw_split_hard != nil {
                    settings["bw_split_soft"] = ((bw_split_soft ?? 0.0) * 1000).rounded() / 1000
                    settings["bw_split_hard"] = ((bw_split_hard ?? 0.0) * 1000).rounded() / 1000
                } else {
                    settings.removeValue(forKey: "bw_split_soft")
                    settings.removeValue(forKey: "bw_split_hard")
                }
            } else {
                settings.removeValue(forKey: "bw_stock")
                settings.removeValue(forKey: "bw_filter")
                settings.removeValue(forKey: "bw_grade")
                settings.removeValue(forKey: "bw_tone")
                settings.removeValue(forKey: "bw_split_soft")
                settings.removeValue(forKey: "bw_split_hard")
            }
        } else {
            settings.removeValue(forKey: "chemical_acutance")
            settings.removeValue(forKey: "lens_glass")
            settings.removeValue(forKey: "dev_process")
            settings.removeValue(forKey: "scene_light")
            if material == "natural", let cs = output_space {
                settings["output_space"] = cs.rawValue
            } else {
                settings.removeValue(forKey: "output_space")
            }
            settings.removeValue(forKey: "enlarger_burn")
            settings.removeValue(forKey: "bw_stock")
            settings.removeValue(forKey: "bw_filter")
            settings.removeValue(forKey: "bw_grade")
            settings.removeValue(forKey: "bw_tone")
            settings.removeValue(forKey: "bw_split_soft")
            settings.removeValue(forKey: "bw_split_hard")
        }
        settings.removeValue(forKey: "finish_scale")
        settings.removeValue(forKey: "inactiveAssist")
        settings.removeValue(forKey: "scans")
        if let active = activeScan {
            settings["scan"] = active.flatJSON()
        } else {
            settings.removeValue(forKey: "scan")
        }
        if let g = geometry?.canonical {
            settings["geometry"] = g.json
        } else {
            settings.removeValue(forKey: "geometry")
        }
        settings["slide_view"] = material == "reversal" ? effectiveSlideView : nil
        return settings
    }
}

func surface(_ data:Data,_ dimensions:[Int],interpolate:Bool=true,srgb:Bool=false,outputSpace:Int32=0) -> CGImage? {
    guard dimensions.count==2,dimensions[0]>0, dimensions[1]>0,
          dimensions[0]<=4096,dimensions[1]<=4096,data.count==dimensions[0]*dimensions[1]*8,
          let provider=CGDataProvider(data:data as CFData),
          let space=(outputSpace > 0 ? OutputColorSpace.cgColorSpace(for: outputSpace) : CGColorSpace(name:srgb ? CGColorSpace.sRGB : CGColorSpace.linearSRGB)) else {return nil}
    let format=CGBitmapInfo.byteOrder16Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue))
    return CGImage(width:dimensions[0],height:dimensions[1],bitsPerComponent:16,bitsPerPixel:64,
                   bytesPerRow:8*dimensions[0],space:space,bitmapInfo:format,provider:provider,decode:nil,
                   shouldInterpolate:interpolate,intent:.relativeColorimetric)
}

struct Problem: LocalizedError {
    var message: String
    init(_ s:String) { message=s }
    var errorDescription: String? { message }
}

let root: URL = {
    if let override = ProcessInfo.processInfo.environment["FC_ROOT"], !override.isEmpty {
        return URL(fileURLWithPath: override)
    }
    let adjacent = Bundle.main.bundleURL.deletingLastPathComponent()
    if FileManager.default.fileExists(atPath: adjacent.appendingPathComponent("native/worker.sh").path) {
        return adjacent
    }
    if let file = Bundle.main.url(forResource: "Root", withExtension: "txt"),
       let stored = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       !stored.isEmpty {
        return URL(fileURLWithPath: stored)
    }
    return adjacent
}()
let labDirectory: URL = {
    if let lab = ProcessInfo.processInfo.environment["FC_LAB"], !lab.isEmpty {
        return URL(fileURLWithPath: lab)
    }
    if let file = Bundle.main.url(forResource: "Lab", withExtension: "txt"),
       let lab = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       !lab.isEmpty {
        return URL(fileURLWithPath: lab)
    }
    let localLab = root.appendingPathComponent(".work/lab")
    if FileManager.default.fileExists(atPath: localLab.appendingPathComponent("Proof-Map/stock-data").path) {
        return localLab
    }
    return root.deletingLastPathComponent().appendingPathComponent("pocketlab/.pocketlab-local")
}()
let films = [("natural","Natural"),("negative","Color negative"),("reversal","Reversal"),("instant","Instant"),("original","Original")]
let negativeStocks = [
    ("portra400","Portra 400"),("cinestill800t","CineStill 800T"),
    ("pro400h","Pro 400H"),("ektar100","Ektar 100"),
    ("vision3_250d","Vision3 250D"),("aerocolor125","Aerocolor 125"),
    ("gold200","Gold 200"),("portra160","Portra 160"),("portra800","Portra 800"),
    ("ultramax400","Ultramax 400"),("superia400","Superia X-Tra 400"),("fujic200","Fujifilm C200"),
    ("vision3_50d","Vision3 50D"),("vision3_200t","Vision3 200T"),("vision3_500t","Vision3 500T"),
    ("natura1600","Natura 1600"),("reala100","Superia Reala"),
    ("pro160s","Pro 160S"),("pro160c","Pro 160C"),
    ("eterna500","Eterna 500T"),("eterna_vivid500","Eterna Vivid 500"),
    ("agfa_vista100","Agfa Vista 100"),("vericolor3","Vericolor III"),
    ("exr_100t","EXR 100T 5248"),("eastman_5247","Eastman 5247 II")
]
let instantStocks = [("fp100c","FP-100C")]
let bwStocks = [
    ("acros100","Acros 100 II"),("trix400","Tri-X 400"),("delta100","Delta 100"),
    ("hp5plus","HP5 Plus 400"),("doublex5222","Double-X 5222"),("ortho80","Ortho Plus 80")
]
let outputOptions = [("endura","Endura"),("crystal_archive","Crystal Archive"),
                     ("kodak_2383","Kodak 2383"),("lab_scan_m","Lab Scan M"),("drum_scan","4×5 Drum Scan")]
let slideStocks = [("ektachrome100","Kodak Ektachrome 100"),("provia100f","Fujifilm Provia 100F"),
                   ("velvia100","Fujifilm Velvia 100"),("kodachrome64","Kodak Kodachrome 64"),
                   ("velvia50","Fujifilm Velvia 50"),
                   ("astia100f","Fujichrome Astia 100F"),("provia400x","Fujichrome Provia 400X"),
                   ("t64","Fujichrome T64"),("e100vs","Kodak Ektachrome E100VS"),
                   ("kodachrome25","Kodak Kodachrome 25"),("kodachrome200","Kodak Kodachrome 200")]
let underReviewStocks: Set<String> = [
    "gold200", "portra160", "portra800", "ultramax400", "superia400", "fujic200",
    "vision3_50d", "vision3_200t", "vision3_500t", "velvia50",
    "natura1600", "reala100", "pro160s", "pro160c", "eterna500", "eterna_vivid500",
    "agfa_vista100", "vericolor3", "exr_100t", "eastman_5247",
    "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"
]
let intents = [("auto","Auto"),("preserve","Preserve"),("portrait","Portrait"),("low-key","Low Key"),("high-key","High Key"),("silhouette","Silhouette")]

/// Offer a comparison when the final metering samples still have deep subject
/// shadows and bright highlights. Manual edits invalidate those measurements.
func offerTestStrips(_ edit:Edit, _ reply:Object) -> Bool {
    guard edit.assist, ["auto","portrait"].contains(edit.intent),
          !edit.locks.contains("film_ev"), edit.manual.values.allSatisfy({$0==0}),
          let scene=reply["scene"] as? Object,
          ["face","user"].contains(scene["subject_source"] as? String ?? ""),
          let d=reply["decision"] as? Object,d["status"] as? String=="apply",
          let after=d["after"] as? Object,
          let highlights=after["highlight"] as? Object,
          let white=highlights["L"] as? Double,white>88,
          let subjects=after["subjects"] as? [Object] else{return false}
    return subjects.contains { ($0["L"] as? Double ?? 100)<16 }
}

/// Multi-lane native engine keeps interactive previews decoupled from full-size
/// settled renders and background strips. Set FC_PYTHON_WORKER=1 only to compare
/// against the offline Python reference subprocess.
final class PipeEngine: @unchecked Sendable {
    private let usePythonSubprocess = ProcessInfo.processInfo.environment["FC_PYTHON_WORKER"] == "1"
    private let pythonLock = NSLock()
    private lazy var native = NativeMacEngine()
    private var child:Process?
    private var writer: FileHandle?
    private var reader: FileHandle?
    private var pending=Data()
    var usesNativeEngine: Bool { !usePythonSubprocess }
    var usesMetalPreview: Bool {
        !usePythonSubprocess && ProcessInfo.processInfo.environment["FC_METAL"] != "0"
    }
    var isRunning: Bool { usePythonSubprocess ? (child?.isRunning == true) : true }
    deinit {
        try? writer?.close()
        try? reader?.close()
        if child?.isRunning == true { child?.terminate() }
    }
    func call(_ payload:Object, cancelToken: UInt64 = 0, isCancelled: (() -> Bool)? = nil) throws -> (Object,[Data]) {
        if !usePythonSubprocess {
            return try native.call(payload, cancelToken: cancelToken, isCancelled: isCancelled)
        }
        pythonLock.lock()
        defer { pythonLock.unlock() }
        if child?.isRunning != true {
            // Let macOS address the initial file access request to the editor.
            // An interpreter waiting on Documents cannot report a startup error.
            if let path = payload["source"] as? String {
                try FileHandle(forReadingFrom: URL(fileURLWithPath: path)).close()
            }
            pending.removeAll()
            let task=Process(), input=Pipe(), output=Pipe()
            task.executableURL=URL(fileURLWithPath:"/bin/bash")
            task.arguments=[root.appendingPathComponent("native/worker.sh").path]
            task.currentDirectoryURL=root
            task.standardOutput=output;task.standardInput=input
            var env=ProcessInfo.processInfo.environment
            env["FC_LAB"]=labDirectory.path
            env["PATH"]="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
            task.environment=env
            try task.run()
            writer=input.fileHandleForWriting;reader=output.fileHandleForReading;child=task
        }
        var line=try JSONSerialization.data(withJSONObject:payload)
        line.append(10)
        try writer?.write(contentsOf:line)
        while pending.firstIndex(of:10)==nil {
            guard let chunk=reader?.availableData,!chunk.isEmpty else {
                throw Problem("The renderer stopped. Check access to the local Python environment and film profiles. Choose Sample or reopen the photo to retry.")
            }
            pending.append(chunk)
        }
        guard let boundary=pending.firstIndex(of:10) else {throw Problem("Empty response.")}
        let bytes=Data(pending.prefix(upTo:boundary))
        pending.removeSubrange(...boundary)
        if pending.isEmpty { pending = Data() }
        guard let response=try JSONSerialization.jsonObject(with:bytes) as? Object else {
            throw Problem("The renderer returned unreadable settings.")
        }
        guard response["ok"] as? Bool == true else {throw Problem(response["error"] as? String ?? "Rendering failed.")}
        let images=try (response["paths"] as? [String] ?? []).map {try Data(contentsOf:URL(fileURLWithPath:$0))}
        return (response,images)
    }
}

/// SwiftUI can evaluate a lazy cell after its parent switched modes. Each
/// item owns its image and metering result for the lifetime of that cell.
struct ProofItem: Identifiable {
    let id: Int
    let image: NSImage
    let metadata: [String:Double]
}

func proofImages(_ frames: [Data], reply: Object, interpolate: Bool = true) throws -> [NSImage] {
    let sizes = reply["surface_sizes"] as? [[Int]] ?? []
    let isSRGB = reply["surface_srgb"] as? Bool == true
    let outSpace = Int32((reply["surface_color_space"] as? NSNumber)?.intValue ?? 0)
    return try frames.enumerated().map { i, data in
        if i < sizes.count, let pixels = surface(data, sizes[i], interpolate: interpolate, srgb: isSRGB, outputSpace: outSpace) {
            return NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
        }
        guard let image = NSImage(data: data) else { throw Problem("Could not display the developed photo.") }
        return image
    }
}
struct Presentation {
    let items: [ProofItem]
    let region: CGRect?
    init() { items=[]; region=nil }
    init(_ frames:[NSImage], _ reply:Object, mode:String) throws {
        let expected = mode=="compare" ? 4 : (mode=="strips" ? 3:1)
        let rows=reply["strips"] as? [[String:Double]] ?? []
        guard frames.count==expected, mode != "strips" || rows.count==expected else {
            throw Problem("Incomplete preview. Try the view again.")
        }
        items=frames.enumerated().map { i,image in
            ProofItem(id:i,image:image,metadata:mode=="strips" ? rows[i] : [:])
        }
        if mode=="detail" {
            guard let r=reply["region"] as? [Int], r.count==4, r[2]>0, r[3]>0 else {
                throw Problem("Missing detail coordinates.")
            }
            region=CGRect(x:r[0],y:r[1],width:r[2],height:r[3])
        } else {region=nil}
    }
}

/// Coordinates are in native photo pixels. At 100% one source pixel
/// occupies one display pixel, including on a Retina display.
struct Inspection {
    static let levels:[Double] = [0.25,0.5,0.75,1,1.25,1.5,2,3,4,6,8,12,16,24,32]
    static let maximum = 32.0
    let source: CGSize
    let viewport: CGSize
    let zoom: Double
    var fit: Double { min(viewport.width/source.width,viewport.height/source.height) }
    // Below 1:1 offer only scales that can be covered by one native worker tile.
    var minimum: Double {
        let x = source.width>4096 ? viewport.width/4096 : 0
        let y = source.height>4096 ? viewport.height/4096 : 0
        return min(1,max(0.25,x,y))
    }
    var levels: [Double] {
        Self.levels.filter { $0>=1 || ($0>=minimum && $0>fit) }
    }
    func step(inward:Bool, fromFit:Bool) -> Double? {
        if inward {return levels.first { $0 > (fromFit ? fit : zoom)+0.0001 }}
        return levels.last { $0 < zoom-0.0001 && ($0>fit || fit>=1) }
    }
    // On displays larger than the worker's tile limit keep the inspection
    // area bounded. Never fill the edges of a settled 1:1 view with a proxy.
    var bounds: CGSize {
        CGSize(width:min(viewport.width,4096*zoom),height:min(viewport.height,4096*zoom))
    }
    var pixels: [Int] {
        [bounds.width,bounds.height].map {min(4096,max(1,Int(ceil($0/zoom))))}
    }
    // A fractional centre can leave both edge pixels partially visible.
    var tilePixels:[Int] { pixels.map {min(4096,$0+2)} }
    func center(_ normalized:[Double], drag:CGSize = .zero) -> CGPoint {
        func axis(_ t:Double,_ n:Double,_ length:Double,_ motion:Double) -> Double {
            let half=min(n,length/zoom)/2
            return min(n-half,max(half,min(n-half,max(half,t*n))-motion/zoom))
        }
        return CGPoint(x:axis(normalized[0],source.width,bounds.width,drag.width),
                       y:axis(normalized[1],source.height,bounds.height,drag.height))
    }
    /// Align the photo origin to the display pixel grid, including odd-sized tiles.
    func origin(_ normalized:[Double], drag:CGSize = .zero) -> CGPoint {
        let c=center(normalized,drag:drag)
        return CGPoint(x:-(c.x*zoom-bounds.width/2).rounded(.toNearestOrEven),
                       y:-(c.y*zoom-bounds.height/2).rounded(.toNearestOrEven))
    }
    func pixel(at position:CGPoint, origin:CGPoint) -> CGPoint? {
        let x=floor((position.x-origin.x)/zoom), y=floor((position.y-origin.y)/zoom)
        guard x>=0,y>=0,x<source.width,y<source.height else{return nil}
        return CGPoint(x:x,y:y)
    }
}

@MainActor final class Studio: ObservableObject {
    // History belongs to one original. A restored recipe includes a frozen Lab decision
    // that cannot be recovered from the four displayed offsets alone.
    private struct Snapshot {
        let edit: Edit
        var frozen: Object?
        var individual = false
        init(edit: Edit, frozen: Object? = nil, individual: Bool = false) {
            self.edit = edit
            self.frozen = frozen
            self.individual = individual
        }
        init(_ frame: MacFrame) {
            self.init(edit: frame.edit, frozen: frame.frozen, individual: frame.individual)
        }
    }

    let libraryURL: URL?
    let proofHistoryURL: URL?
    let presetLibraryURL: URL?
    var readOnly = false
    @Published var library = MacLibrary()
    @Published var proofHistory = ProofHistoryStore()
    @Published var presetLibrary = ScanPresetLibrary()
    @Published var pinnedProof: PinnedProofRef? = nil
    @Published var pinnedProofImage: NSImage? = nil
    @Published var pinnedProofError: String? = nil
    @Published var pinnedLayout: ProofCompareLayout = .sideBySide
    @Published var pinnedLinkedView = true
    @Published var pinnedWipeSplit: Double = 0.5
    @Published var showProofsSheet = false
    @Published var showBatchExportSheet = false
    @Published var showBurnGuides = false
    @Published var batchExportRepeatLast = false
    @Published var primaryFrameID: String? = nil
    @Published var contactSelection: Set<String> = []
    @Published var pinnedReference: PinnedReferenceFinish? = nil
    @Published var scanClipboard: ScanClipboard? = nil
    @Published var protectionPolicy = BatchProtectionPolicy()
    @Published var batchUndoStack: [BatchUndoOperation] = []
    @Published var batchRedoStack: [BatchUndoOperation] = []
    @Published var batchAuditLog: [BatchAuditRecord] = []
    @Published var contactBypassHeld = false
    @Published var libraryIssue = ""
    @Published var importing = false

    func callWorkerDirect(_ payload: Object) async throws -> (Object, [Data]) {
        let transport = engine
        let targetQueue = dispatchQueue(for: payload)
        return try await withCheckedThrowingContinuation { continuation in
            targetQueue.async {
                continuation.resume(with: Result { try transport.call(payload) })
            }
        }
    }

    func importFraming(_ paths: [String]) async throws -> [String: [Int]] {
        let transport = engine
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result {
                    let (reply, _) = try transport.call(["mode": "framing", "sources": paths])
                    return reply["framing"] as? [String: [Int]] ?? [:]
                })
            }
        }
    }
    @Published var browsing = false
    @Published var sheetID: String?
    @Published var tray = false
    @Published var splitDetail = false
    @Published var interval = 0.0
    var pendingRollName: String?
    var pendingRollStock: String?
    private var history: [String: ([Snapshot], [Snapshot])] = [:]

    static var onPreviewRendered: ((MacFrame, NSImage) -> Void)?

    init(libraryURL: URL? = nil, proofHistoryURL: URL? = nil, presetLibraryURL: URL? = nil) {
        self.libraryURL = libraryURL
        let defaultHistory = libraryURL != nil ? ProofHistoryStore.defaultURL(appFolder: "Film Computer") : nil
        let defaultPresets = libraryURL != nil ? ScanPresetLibrary.defaultURL(appFolder: "Film Computer") : nil
        self.proofHistoryURL = proofHistoryURL ?? defaultHistory
        self.presetLibraryURL = presetLibraryURL ?? defaultPresets
        if let hURL = self.proofHistoryURL {
            self.proofHistory = ProofHistoryStore.load(from: hURL)
        }
        if let pURL = self.presetLibraryURL {
            self.presetLibrary = ScanPresetLibrary.load(from: pURL)
        }
        guard let libraryURL else { return }
        browsing = true
        let transport = engine
        queue.async { _ = try? transport.call(["mode": "warmup"]) }
        guard FileManager.default.fileExists(atPath: libraryURL.path) else { return }
        do {
            var restored = try JSONDecoder().decode(MacLibrary.self, from: Data(contentsOf: libraryURL))
            var migrated = false
            for id in restored.frames.keys {
                restored.frames[id]?.edit.migrateLegacyFinish()
                if restored.frames[id]?.migrateRAWExposure() == true { migrated = true }
            }
            restored.index.reconcile(Set(restored.frames.keys))
            library = restored
            if let prot = restored.protection { protectionPolicy = prot }
            if migrated { persist() }
        } catch {
            readOnly = true
            libraryIssue = "Could not read your library. Changes will only last for this session."
        }
    }

    private func storeActive() {
        guard let id = currentID else { return }
        library.frames[id]?.edit = active.edit
        library.frames[id]?.individual = active.individual
        library.frames[id]?.decision = active.frozen.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        if !grouping { persist() }
    }
    func forget(_ ids: [String]) {
        let removed = Set(ids)
        if let id = currentID, removed.contains(id) { source = nil; session += 1 }
        for id in removed {
            library.frames[id] = nil
            history[id] = nil
        }
        library.order.removeAll { removed.contains($0) }
        library.index.reconcile(Set(library.frames.keys))
        if sheet == nil { sheetID = nil }
        persist()
    }
    func setFilm(_ stock: String, ids: [String], individual: Bool = true) {
        for id in ids {
            guard var frame = library.frames[id] else { continue }
            let previous = Snapshot(frame)
            frame.edit.setStock(stock)
            frame.individual = individual
            guard previous.edit != frame.edit || previous.individual != individual else { continue }
            if previous.edit != frame.edit { frame.decision = nil }
            if id == currentID {
                past.append(active)
                future.removeAll()
                active = Snapshot(frame)
                edit = frame.edit
                fileSaved = nil
                session += 1
                mode = "current"
                if !browsing { update(extra: ["resolve": true]) }
            } else {
                history[id] = (Array(((history[id]?.0 ?? []) + [previous]).suffix(80)), [])
            }
            library.frames[id] = frame
        }
        persist()
    }
    private var active = Snapshot(edit: Edit())
    private var past: [Snapshot] = []
    private var future: [Snapshot] = []
    private var refinement: Task<Void, Never>?
    private var refinementToken: UInt64 = 0
    private var detailToken: UInt64 = 0
    private var gesture = 0
    private var grouping = false
    private var recordedDrag = false
    @Published private(set) var isDragging = false
    var canUndo: Bool { !past.isEmpty && !exporting && !inStockLab && !browsing }
    var canRedo: Bool { !future.isEmpty && !exporting && !inStockLab && !browsing }
    @Published var inStockLab = false
    // Stage selection is view state. Merely visiting Output must never
    // rewrite a recipe, re-meter the frame, or add an undo step.
    @Published private var workingStage: EditingStage = .develop
    @Published private(set) var filmCalibrationOpen = false
    private(set) var compareOutputsOnOpen = false
    @Published var inScan = false
    var supportsOutput: Bool { ScanSupport.canOpenScanWorkspace(material: edit.material) }
    var editingStage: EditingStage {
        if inScan { return .finish }
        return supportsOutput ? workingStage : .develop
    }

    func selectStage(_ stage: EditingStage, filmCalibration: Bool = false) {
        guard hasImage, !inStockLab, !inScan, !exporting, stage == .develop || supportsOutput else { return }
        groupDrag(false)
        if stage == .finish {
            openScan()
            return
        }
        tray = false
        filmCalibrationOpen = filmCalibration && stage == .develop && edit.material == "reversal"
        workingStage = stage
        if mode != "current" && !(mode == "detail" && detailOrigin == "current") { setMode("current") }
    }

    func selectPrintOutput(_ code: String) {
        guard !inScan, !exporting, edit.material == "negative",
              NegativeOutputCode(rawValue: code) != nil, code != edit.effectivePaper else { return }
        let previous = edit.scanStorageKey
        edit.paper = code == edit.defaultPaper ? nil : code
        edit.switchScanOutput(from: previous)
        changed()
    }
    @Published private(set) var myStocks = VirtualStock.library(.standard)
    @Published private(set) var session = 0
    @Published private(set) var document = 0
    @Published private(set) var scalePoint: CGPoint?

    func placeScale(_ point: CGPoint) {
        scalePoint = CGPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
    }
    private func cancelRefinement() {
        refinement?.cancel()
        refinement = nil
        if refinementToken != 0 {
            pad_zoom_cancel_token(refinementToken)
            refinementToken = 0
        }
    }

    private func cancelDetail() {
        if detailToken != 0 {
            pad_zoom_cancel_token(detailToken)
            detailToken = 0
        }
    }

    private func dispatchQueue(for payload: Object) -> DispatchQueue {
        guard engine.usesNativeEngine else { return queue }
        switch NativeMacEngine.lane(for: payload) {
        case .interactive: return queue
        case .refinement: return refinementQueue
        case .auxiliary: return auxiliaryQueue
        }
    }

    func trimMemory() {
        cancelRefinement()
        cancelDetail()
        next?.cancel()
        next = nil
        let transport = engine
        queue.async {
            guard transport.isRunning else { return }
            _ = try? transport.call(["mode": "trim"])
        }
    }
    func groupDrag(_ dragging: Bool) {
        guard dragging != grouping else { return }
        if dragging {
            cancelRefinement()
        }
        let hadDragEdit = grouping && recordedDrag
        let finishPreview = hadDragEdit && !exporting && ["current", "unassisted"].contains(mode)
        gesture += 1
        grouping = dragging
        isDragging = dragging
        recordedDrag = false
        if !dragging && hadDragEdit {
            storeActive()
            recordPersistentHistory(label: inferHistoryLabel(changedStock: false),
                                    coalesceKey: "drag:\(active.edit.stockID):\(active.edit.scanOutputID)")
        }
        if finishPreview { update() }
    }
    private func remember(frozen: Object? = nil, label: String? = nil, coalesceKey: String? = nil) {
        guard edit != active.edit || frozen != nil else { return }
        if !grouping || !recordedDrag {
            past.append(active)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
            recordedDrag = grouping
        }
        let changedStock = active.edit.stockID != edit.stockID || active.edit.virtual != edit.virtual
        active = Snapshot(edit: edit, frozen: frozen, individual: active.individual || (changedStock && currentRoll != nil))
        if !grouping {
            storeActive()
            recordPersistentHistory(label: label ?? inferHistoryLabel(changedStock: changedStock),
                                    coalesceKey: coalesceKey)
        }
    }

    private func inferHistoryLabel(changedStock: Bool) -> String {
        if changedStock { return "Stock · \(edit.stockName)" }
        return "\(editingStage.rawValue) · \(edit.stockName) (\(edit.outputCaption))"
    }

    var currentFrameKey: String? { source?.path }

    var currentHistoryRecord: FrameHistoryRecord {
        guard let key = currentFrameKey else { return FrameHistoryRecord() }
        return proofHistory.record(for: key)
    }

    func persistProofHistory() {
        guard let url = proofHistoryURL, !readOnly else { return }
        do { try proofHistory.save(to: url) }
        catch { libraryIssue = "Could not save proof history. " + error.localizedDescription }
    }

    func persistPresetLibrary() {
        guard let url = presetLibraryURL, !readOnly else { return }
        do { try presetLibrary.save(to: url) }
        catch { libraryIssue = "Could not save finish presets. " + error.localizedDescription }
    }

    func reloadPersistentStores() {
        if let hURL = proofHistoryURL { proofHistory = ProofHistoryStore.load(from: hURL) }
        if let pURL = presetLibraryURL { presetLibrary = ScanPresetLibrary.load(from: pURL) }
    }

    private func recordPersistentHistory(label: String, coalesceKey: String?) {
        guard let key = currentFrameKey,
              let editData = try? JSONEncoder().encode(active.edit) else { return }
        let decData = active.frozen.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let entry = FrameHistoryEntry(
            label: label,
            coalesceKey: coalesceKey,
            stockID: active.edit.stockID,
            stockName: active.edit.stockName,
            outputID: active.edit.scanOutputID,
            outputLabel: active.edit.outputCaption,
            hasScan: active.edit.activeScan != nil,
            variantID: active.edit.stock_variant,
            virtualFingerprint: active.edit.virtual?.fingerprint,
            editData: editData,
            decisionData: decData
        )
        proofHistory.appendHistory(frameID: key, entry: entry)
        if !grouping { persistProofHistory() }
    }

    private static let knownStockIDs: Set<String> = {
        var ids = Set(selectableStocks.map(\.0))
        ids.formUnion(["portra400", "fp100c", "negative", "reversal", "instant", "original", "neutral", "natural"])
        return ids
    }()

    func availability(for proof: NamedProof, framePath: String? = nil) -> ProofAvailability {
        let path = framePath ?? currentFrameKey ?? ""
        let exists = !path.isEmpty && FileManager.default.fileExists(atPath: path)
        let variants = Set(allStockVariants.map(\.id))
        return proof.availability(originalExists: exists, knownStockIDs: Self.knownStockIDs, availableVariants: variants)
    }

    func availability(for entry: FrameHistoryEntry, framePath: String? = nil) -> ProofAvailability {
        let path = framePath ?? currentFrameKey ?? ""
        let exists = !path.isEmpty && FileManager.default.fileExists(atPath: path)
        let variants = Set(allStockVariants.map(\.id))
        return entry.availability(originalExists: exists, knownStockIDs: Self.knownStockIDs, availableVariants: variants)
    }

    @discardableResult
    func saveNamedProof(name: String, scanDraft: ScanFinish? = nil, outputPaper: String? = nil,
                        outputDrafts: [String: ScanFinish]? = nil) -> NamedProof? {
        guard scanDraft == nil || canCommitScan(outputPaper: outputPaper) else { return nil }
        let savedEdit = scanDraft.map { scanDraftEdit($0, outputPaper: outputPaper, outputDrafts: outputDrafts) } ?? active.edit
        let decision = scanDraft == nil ? active.frozen : scanDecision(for: savedEdit)
        guard let key = currentFrameKey,
              let editData = try? JSONEncoder().encode(savedEdit) else { return nil }
        let decData = decision.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let proof = NamedProof(
            name: name,
            schemaVersion: savedEdit.activeScan != nil ? 2 : 1,
            sourceName: self.name,
            stockID: savedEdit.stockID,
            stockName: savedEdit.stockName,
            outputID: savedEdit.scanOutputID,
            outputLabel: savedEdit.outputCaption,
            hasScan: savedEdit.activeScan != nil,
            variantID: savedEdit.stock_variant,
            virtualFingerprint: savedEdit.virtual?.fingerprint,
            editData: editData,
            decisionData: decData
        )
        let saved = proofHistory.saveProof(frameID: key, proof: proof)
        persistProofHistory()
        return saved
    }

    func renameNamedProof(id: String, to newName: String) {
        guard let key = currentFrameKey else { return }
        proofHistory.renameProof(frameID: key, id: id, to: newName)
        persistProofHistory()
    }

    @discardableResult
    func duplicateNamedProof(id: String) -> NamedProof? {
        guard let key = currentFrameKey else { return nil }
        let dup = proofHistory.duplicateProof(frameID: key, id: id)
        persistProofHistory()
        return dup
    }

    func deleteNamedProof(id: String) {
        guard let key = currentFrameKey else { return }
        proofHistory.deleteProof(frameID: key, id: id)
        persistProofHistory()
    }

    /// Restore a saved proof as a NEW undoable edit, preserving the current working edit on the undo stack.
    func restoreNamedProof(_ proof: NamedProof) throws {
        let avail = availability(for: proof)
        if case .unavailable(let reason) = avail { throw Problem(reason) }
        try restoreSnapshotData(editData: proof.editData, decisionData: proof.decisionData,
                                label: "Restore proof · \(proof.name)")
    }

    /// Restore a history step as a NEW undoable edit, preserving the current working edit on the undo stack.
    func restoreHistoryEntry(_ entry: FrameHistoryEntry) throws {
        let avail = availability(for: entry)
        if case .unavailable(let reason) = avail { throw Problem(reason) }
        try restoreSnapshotData(editData: entry.editData, decisionData: entry.decisionData,
                                label: "Restore · \(entry.label)")
    }

    private func restoreSnapshotData(editData: Data, decisionData: Data?, label: String) throws {
        let decoded = try JSONDecoder().decode(Edit.self, from: editData)
        let frozen = decisionData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? Object }
        groupDrag(false)
        edit = decoded
        remember(frozen: frozen, label: label)
        session += 1
        fileSaved = nil
        picking = false
        mode = "current"
        update(extra: ["resolve": frozen == nil])
    }

    // MARK: - Pin & Compare (never overwrites pinned proof or active export)

    private var pinnedTask: Task<Void, Never>?

    func pinNamedProof(_ proof: NamedProof) {
        guard let key = currentFrameKey else { return }
        let avail = availability(for: proof, framePath: key)
        if case .unavailable(let reason) = avail {
            pinnedProofError = reason
            return
        }
        let decoded = try? JSONDecoder().decode(Edit.self, from: proof.editData)
        let sameCrop = decoded?.crop == edit.crop && decoded?.geometry == edit.geometry
        let ref = PinnedProofRef(
            id: "proof:\(proof.id)",
            kind: .namedProof,
            frameID: key,
            title: proof.name,
            subtitle: "\(proof.stockName) · \(proof.outputLabel)",
            editData: proof.editData,
            decisionData: proof.decisionData,
            sameComposition: sameCrop
        )
        installPinnedProof(ref)
    }

    func pinHistoryEntry(_ entry: FrameHistoryEntry) {
        guard let key = currentFrameKey else { return }
        let avail = availability(for: entry, framePath: key)
        if case .unavailable(let reason) = avail {
            pinnedProofError = reason
            return
        }
        let decoded = try? JSONDecoder().decode(Edit.self, from: entry.editData)
        let sameCrop = decoded?.crop == edit.crop && decoded?.geometry == edit.geometry
        let ref = PinnedProofRef(
            id: "history:\(entry.id)",
            kind: .historyStep,
            frameID: key,
            title: entry.label,
            subtitle: "\(entry.stockName) · \(entry.outputLabel)",
            editData: entry.editData,
            decisionData: entry.decisionData,
            sameComposition: sameCrop
        )
        installPinnedProof(ref)
    }

    func pinOtherFrame(_ frameID: String) {
        guard let frame = library.frames[frameID],
              let editData = try? JSONEncoder().encode(frame.edit) else {
            pinnedProofError = "Selected frame is no longer in the library."
            return
        }
        guard FileManager.default.fileExists(atPath: frame.url.path) else {
            pinnedProofError = "Original photograph ‘\(frame.url.lastPathComponent)’ is missing."
            return
        }
        let ref = PinnedProofRef(
            id: "frame:\(frameID)",
            kind: .otherFrame,
            frameID: frame.url.path,
            title: frame.url.lastPathComponent,
            subtitle: "\(frame.edit.stockName) · \(frame.edit.outputCaption)",
            editData: editData,
            decisionData: frame.decision,
            sameComposition: false
        )
        installPinnedProof(ref)
    }

    func unpinProof() {
        pinnedTask?.cancel()
        pinnedTask = nil
        pinnedProof = nil
        pinnedProofImage = nil
        pinnedProofError = nil
    }

    private func installPinnedProof(_ ref: PinnedProofRef) {
        pinnedProof = ref
        pinnedLinkedView = ref.sameComposition
        pinnedProofError = nil
        pinnedProofImage = nil
        renderPinnedProof(ref)
    }

    /// Render the pinned reference directly from its frozen Edit & Decision without mutating active state.
    func renderPinnedProof(_ ref: PinnedProofRef) {
        pinnedTask?.cancel()
        pinnedTask = Task {
            do {
                guard FileManager.default.fileExists(atPath: ref.frameID) else {
                    if !Task.isCancelled { pinnedProofError = "Pinned original file is unavailable." }
                    return
                }
                let pinnedEdit = try JSONDecoder().decode(Edit.self, from: ref.editData)
                var req: Object = [
                    "source": ref.frameID, "linear_surface": true,
                    "settings": pinnedEdit.json, "mode": "current", "edge": 1160,
                    "scan_preview": true, "scan_role": "pinned",
                ]
                if let d = ref.decisionData,
                   let frozen = try? JSONSerialization.jsonObject(with: d) as? Object {
                    req["frozen"] = frozen
                }
                let (reply, frames) = try await requestFrames(req)
                guard !Task.isCancelled else { return }
                pinnedProofImage = try proofImages(frames, reply: reply).first
            } catch {
                if !Task.isCancelled { pinnedProofError = error.localizedDescription }
            }
        }
    }

    // MARK: - Reusable Finish Presets

    @discardableResult
    func createFinishPreset(
        name: String,
        group: String = "General",
        from finish: ScanFinish,
        groups: Set<ScanFieldGroup>,
        extraFields: Set<String> = [],
        compatibleOutputs: [String] = ScanFieldGroup.validOutputs,
        preferredOutput: String? = nil
    ) throws -> (preset: FinishPreset, renamed: Bool) {
        let preset = try FinishPreset.create(
            name: name, group: group, from: finish,
            groups: groups, extraFields: extraFields,
            compatibleOutputs: compatibleOutputs, preferredOutput: preferredOutput
        )
        let added = presetLibrary.add(preset, renameOnConflict: true)
        persistPresetLibrary()
        return added
    }

    func updateFinishPreset(_ preset: FinishPreset, from finish: ScanFinish) {
        let updated = preset.updated(from: finish)
        presetLibrary.update(updated)
        persistPresetLibrary()
    }

    @discardableResult
    func saveAsFinishPreset(name: String, group: String, basedOn preset: FinishPreset, from finish: ScanFinish) throws -> (preset: FinishPreset, renamed: Bool) {
        let created = try FinishPreset.create(
            name: name, group: group, from: finish,
            fields: preset.fields,
            compatibleOutputs: preset.compatible_outputs,
            preferredOutput: preset.preferred_output
        )
        let added = presetLibrary.add(created, renameOnConflict: true)
        persistPresetLibrary()
        return added
    }

    func renameFinishPreset(id: String, to newName: String) {
        presetLibrary.rename(id: id, to: newName)
        persistPresetLibrary()
    }

    func deleteFinishPreset(id: String) {
        presetLibrary.delete(id: id)
        persistPresetLibrary()
    }

    func setPersonalDefaultPreset(id: String?) {
        presetLibrary.personalDefaultID = id
        persistPresetLibrary()
    }

    @discardableResult
    func importFinishPreset(from data: Data) throws -> (preset: FinishPreset, renamed: Bool) {
        let imported = try presetLibrary.importData(data)
        persistPresetLibrary()
        return imported
    }

    func exportFinishPresetPanel(_ preset: FinishPreset) {
        let panel = NSSavePanel()
        panel.title = "Export Finish Preset"
        panel.allowedContentTypes = [.json]
        let safe = preset.name.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "\(safe).\(FinishPreset.fileExtension)"
        if panel.runModal() == .OK, let out = panel.url {
            do {
                try preset.exportJSON().write(to: out, options: .atomic)
            } catch {
                libraryIssue = "Could not export preset: \(error.localizedDescription)"
            }
        }
    }

    func importFinishPresetPanel() -> (preset: FinishPreset, renamed: Bool)? {
        let panel = NSOpenPanel()
        panel.title = "Import Finish Preset"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try importFinishPreset(from: data)
        } catch {
            libraryIssue = error.localizedDescription
            return nil
        }
    }
    func undo(_ redo: Bool = false) {
        guard !exporting, !inStockLab, !inScan, let target = redo ? future.popLast() : past.popLast() else { return }
        var previous = active.edit
        let viewerChanged = previous.material == "reversal" && previous.effectiveSlideView != target.edit.effectiveSlideView
        previous.slide_view = target.edit.slide_view
        previous.scan = target.edit.scan
        previous.scans = target.edit.scans
        if redo { past.append(active) } else { future.append(active) }
        active = target
        storeActive()
        groupDrag(false)
        edit = target.edit
        session += 1
        fileSaved = nil
        picking = false
        mode = "current"
        update(extra: ["resolve": !viewerChanged || previous != target.edit])
    }

    // A Scan session owns decisions from the same developed negative. The
    // worker computes output-specific renderer identities without re-metering.
    @Published private var scanDecisions: [String: Object] = [:]

    func canCommitScan(outputPaper: String?) -> Bool {
        guard edit.material == "negative", let paper = outputPaper, paper != edit.effectivePaper else { return true }
        return scanDecisions[paper] != nil
    }

    private func scanDecision(for draft: Edit) -> Object? {
        if draft.material == "negative" {
            if let decision = scanDecisions[draft.scanOutputID] { return decision }
            if draft.effectivePaper != edit.effectivePaper { return nil }
        }
        return active.frozen
    }

    func openScan(compareOutputs: Bool = false) {
        guard hasImage, supportsOutput, !inScan, !inStockLab, !exporting else { return }
        compareOutputsOnOpen = compareOutputs && edit.material == "negative"
        scanDecisions.removeAll()
        inScan = true
    }

    func scanDraftEdit(_ draft: ScanFinish, outputPaper: String? = nil,
                       outputDrafts: [String: ScanFinish]? = nil) -> Edit {
        let prevKey = edit.scanStorageKey
        let prevPaper = edit.effectivePaper
        var revised = edit
        if revised.material == "reversal" {
            revised.slide_view = "lab_scan"
            revised.switchScanOutput(from: prevKey)
        } else if revised.material == "negative", let p = outputPaper, NegativeOutputCode(rawValue: p) != nil, p != prevPaper {
            revised.paper = (p == revised.defaultPaper) ? nil : p
            revised.switchScanOutput(from: prevKey)
        }
        if revised.material == "negative", let outputDrafts {
            for output in NegativeOutputCode.allCases {
                revised.storeScan(outputDrafts[output.rawValue], forOutput: output.rawValue)
            }
        }
        revised.storeScan(draft.isIdentity ? nil : draft)
        return revised
    }

    func applyScanDraft(_ draft: ScanFinish, outputPaper: String? = nil, outputDrafts: [String: ScanFinish]? = nil) {
        guard canCommitScan(outputPaper: outputPaper) else { return }
        let revised = scanDraftEdit(draft, outputPaper: outputPaper, outputDrafts: outputDrafts)
        let decision = scanDecision(for: revised)
        groupDrag(false)
        edit = revised
        // Preserve proofed Lab Tech totals on commit (fresh Lab Tech evaluation is offered separately).
        let label = "Finish · \(revised.outputCaption)"
        if revised != active.edit { remember(frozen: decision, label: label) }
        scanDecisions.removeAll()
        inScan = false
        session += 1
        fileSaved = nil
        setMode("current")
    }

    func reEvaluateLabTechForCurrentOutput() {
        guard hasImage, edit.assist else { return }
        remember(frozen: nil)
        fileSaved = nil
        update(extra: ["resolve": true])
    }

    func renderNegativeOutputs(compareMode: ScanOutputCompareMode, draftScan: ScanFinish, savedScans: [String: ScanFinish]) async throws -> ([Object], [NSImage]) {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var draft = edit
        draft.scan = draftScan.isIdentity ? nil : draftScan
        var savedDict: [String: [String: Double]] = [:]
        for (k, v) in savedScans where !v.isIdentity {
            savedDict[k] = v.flatJSON()
        }
        var request: Object = [
            "source": url.path, "linear_surface": true, "settings": draft.json,
            "mode": "scan_outputs", "compare_mode": compareMode.rawValue,
            "saved_scans": savedDict, "edge": 640, "freeze_decision": true,
        ]
        if let frozen = active.frozen { request["frozen"] = frozen }
        request["freeze_scan_outputs"] = scanDecisions.isEmpty
        let (reply, frames) = try await requestFrames(request)
        if inScan, let decisions = reply["scan_decisions"] as? [String: Object] { scanDecisions = decisions }
        let meta = reply["outputs"] as? [Object] ?? []
        let imgs = try proofImages(frames, reply: reply)
        return (meta, imgs)
    }

    func cancelScanDraft() {
        scanDecisions.removeAll()
        inScan = false
    }

    func renderScanPreview(scan: ScanFinish?, slideViewOverride: String? = nil, paperOverride: String? = nil, bypass: Bool = false, edge: Int = 1160,
                           clippingOverlay: Bool = false, tonalMask: String? = nil, includeScopes: Bool = false, baseline: Bool = false) async throws -> (NSImage, ScanClippingStats, ScanScopesData?) {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var draft = edit
        if let slideViewOverride { draft.slide_view = slideViewOverride }
        draft.scan = bypass ? nil : scan
        var settings = draft.json
        // A range adjustment can move the mask before any color shift is
        // visible. Identity edits are still omitted from saved recipes.
        if tonalMask != nil, !bypass, let scan { settings["scan"] = scan.flatJSON() }
        var request: Object = ["source": url.path, "linear_surface": true, "settings": settings,
                               "mode": "current", "edge": edge, "scan_preview": true, "scan_clipping": true]
        if baseline {
            request["scan_role"] = "baseline"
            request["scan_clipping"] = false
        }
        if draft.material == "negative" && scanDecisions.isEmpty { request["freeze_scan_outputs"] = true }
        if bypass { request["bypass_scan"] = true }
        if clippingOverlay { request["clipping_overlay"] = true }
        if let tonalMask { request["tonal_mask"] = tonalMask }
        if includeScopes { request["scan_scopes"] = true }
        if draft.material == "negative" { request["scan_paper"] = paperOverride }
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, frames) = try await requestFrames(request)
        if inScan, let decisions = reply["scan_decisions"] as? [String: Object] { scanDecisions = decisions }
        guard let img = try proofImages(frames, reply: reply).first else { throw Problem("Missing Finish preview.") }
        return (img, ScanClippingStats.parse(reply["clipping"] as? Object), ScanScopesData.parse(reply["scopes"] as? Object))
    }

    func sampleScanNeutral(at point: CGPoint, slideViewOverride: String? = nil, paperOverride: String? = nil) async throws -> ScanNeutralSample {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var draft = edit
        if let slideViewOverride { draft.slide_view = slideViewOverride }
        draft.scan = nil
        var request: Object = ["source": url.path, "settings": draft.json,
                               "mode": "scan_sample_neutral",
                               "point": [point.x, point.y], "radius": 0.025]
        if draft.material == "negative" { request["scan_paper"] = paperOverride }
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, _) = try await requestFrames(request)
        return ScanNeutralSample.parse(reply["sample"] as? Object)
    }

    func suggestScanBalance(scan: ScanFinish, slideViewOverride: String? = nil, paperOverride: String? = nil) async throws -> (ScanBalanceSuggestion, [NSImage]) {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var draft = edit
        if let slideViewOverride { draft.slide_view = slideViewOverride }
        draft.scan = scan
        var request: Object = ["source": url.path, "linear_surface": true, "settings": draft.json,
                               "mode": "scan_suggest_balance", "edge": 480]
        if draft.material == "negative" { request["scan_paper"] = paperOverride }
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, frames) = try await requestFrames(request)
        let suggestion = ScanBalanceSuggestion.parse(reply["suggestion"] as? Object)
        let images = try proofImages(frames, reply: reply)
        return (suggestion, images)
    }

    func scanScaleFrames(axis: ScanControl, stops: [Double], scan: ScanFinish, slideViewOverride: String? = nil, paperOverride: String? = nil) async throws -> [ProofItem] {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var draft = edit
        if let slideViewOverride { draft.slide_view = slideViewOverride }
        var settings = draft.json
        // The strip may activate a previously inactive range or radius.
        settings["scan"] = scan.flatJSON()
        var request: Object = ["source": url.path, "linear_surface": true, "settings": settings,
                               "mode": "scan_scale", "axis": axis.rawValue, "stops": stops, "edge": 820]
        if draft.material == "negative" { request["scan_paper"] = paperOverride }
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, frames) = try await requestFrames(request)
        guard let rows = reply["scale"] as? [[String: Double]], rows.count == 5, frames.count == 5 else {
            throw Problem("Incomplete Finish scale.")
        }
        return try proofImages(frames, reply: reply).enumerated().map { idx, image in
            ProofItem(id: idx, image: image, metadata: rows[idx])
        }
    }

    func renderScanDetail(scan: ScanFinish?, slideViewOverride: String? = nil, paperOverride: String? = nil, point: CGPoint, viewport: CGSize, bypass: Bool = false, loupe: Bool = false) async throws -> NSImage {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var draft = edit
        if let slideViewOverride { draft.slide_view = slideViewOverride }
        draft.scan = bypass ? nil : scan
        var request: Object = ["source": url.path, "linear_surface": true, "settings": draft.json,
                               "mode": "detail", "split": true,
                               "point": [point.x, point.y],
                               "viewport": [max(64, min(4096, Int(viewport.width))),
                                            max(64, min(4096, Int(viewport.height)))]]
        if loupe { request["scan_role"] = "loupe" }
        if bypass { request["bypass_scan"] = true }
        if draft.material == "negative" { request["scan_paper"] = paperOverride }
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, frames) = try await requestFrames(request)
        guard let tile = try proofImages(frames, reply: reply, interpolate: false).first else {
            throw Problem("Missing 1:1 Finish detail.")
        }
        return tile
    }

    func stockLabFrames(axis: String, changes: [String: Double], slideView: String?, includeSource: Bool) async throws -> (Object, [NSImage]) {
        guard let url = source, inStockLab else { throw Problem("Open Stock Lab first.") }
        guard edit.stock_variant == nil else { throw Problem("Choose a released version to use Stock Lab.") }
        var draft = edit
        if let slideView { draft.slide_view = slideView }
        var request: Object = ["source": url.path, "linear_surface": true, "settings": draft.json,
                               "mode": "lab", "axis": axis, "changes": changes, "include_source": includeSource]
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, frames) = try await requestFrames(request)
        return (reply, try proofImages(frames, reply: reply))
    }

    func applyVariation(_ frozen: Object, name: String, save: Bool, storage: UserDefaults = .standard) throws {
        guard inStockLab, let settings = frozen["settings"] as? Object else { throw Problem("Preview this stock first.") }
        var revised = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: settings))
        // This is a recipe, not a new import. Omitted RAW processing switches
        // must keep their saved meaning when the variation is renamed.
        if revised.raw_bradford == nil { revised.raw_bradford = false }
        revised.finish_scale = 1
        revised.inactiveAssist = edit.inactiveAssist
        if revised.material != "reversal" { revised.slide_view = edit.slide_view }
        guard var stock = revised.virtual else { throw Problem("Missing variation.") }
        stock.name = name.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
        guard !stock.name.isEmpty, stock.name.unicodeScalars.count <= 48,
              !stock.name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw Problem("Enter a name of up to 48 characters.")
        }
        if save {
            guard !myStocks.contains(where: { $0.name.localizedCaseInsensitiveCompare(stock.name) == .orderedSame }) else {
                throw Problem("Choose a new name to keep the existing stock.")
            }
            let library = myStocks + [stock]
            storage.set(try JSONEncoder().encode(library), forKey: VirtualStock.libraryKey)
            myStocks = library
        }
        revised.virtual = stock
        revised.stock_variant = nil
        var applied = frozen
        applied["settings"] = revised.json
        groupDrag(false)
        edit = revised
        remember(frozen: applied)
        inStockLab = false
        session += 1
        fileSaved = nil
        setMode("current")
    }

    func useStock(_ stock: VirtualStock) {
        let prevID = edit.stockID
        if stock.parent == "negative" {
            edit.material = "negative"
            edit.negative_stock = nil
        } else if negativeStocks.contains(where: { $0.0 == stock.parent }) {
            edit.material = "negative"
            edit.negative_stock = stock.parent == "portra400" ? nil : stock.parent
        } else if instantStocks.contains(where: { $0.0 == stock.parent }) || stock.parent == "instant" {
            edit.material = "instant"
            edit.instant_stock = stock.parent == "fp100c" || stock.parent == "instant" ? nil : stock.parent
        } else if stock.parent == "original" {
            edit.material = stock.parent
        } else {
            edit.material = "reversal"
            edit.slide_stock = stock.parent == "reversal" ? "ektachrome100" : stock.parent
        }
        if edit.stockID != prevID { edit.paper = nil }
        edit.resetStockVersion()
        edit.virtual = stock
        changed()
    }
    func deleteStock(_ stock: VirtualStock, storage: UserDefaults = .standard) {
        myStocks = VirtualStock.remove(stock, from: storage)
        if edit.virtual == stock {
            edit.virtual = nil
            changed()
        }
    }
    func spotMeterScalePoint() {
        let p = scalePoint ?? CGPoint(x: 0.5, y: 0.5)
        let w = 0.16, h = 0.16
        edit.subject = Framing(edit.crop).source(CGRect(x: min(max(p.x - w / 2, 0), 1 - w),
                                                        y: min(max(p.y - h / 2, 0), 1 - h), width: w, height: h),
                                                 sourceSize: originalSize, geometry: edit.geometry)
        picking = false
        edit.assist = true
        changed()
    }

    // Use the same serial transport and decoded source as Develop. A scale response
    // never changes the primary presentation, recipe, or export eligibility.
    func scaleFrames(axis: String, stops: [Double]? = nil) async throws -> [ProofItem] {
        guard let url = source else { throw Problem("Open a photograph first.") }
        var request: Object = ["source": url.path, "linear_surface": true, "settings": edit.json,
                               "mode": "scale", "axis": axis]
        request["stops"] = stops
        if let frozen = active.frozen { request["frozen"] = frozen }
        let (reply, frames) = try await requestFrames(request)
        guard let rows = reply["scale"] as? [[String: Double]], rows.count == 5, frames.count == 5,
              rows.allSatisfy({ $0["value"] != nil && $0["delta"] != nil }),
              stops != nil || rows.filter({ $0["delta"] == 0 }).count == 1 else { throw Problem("Incomplete visual scale.") }
        return try proofImages(frames, reply: reply).enumerated().map { index, image in
            ProofItem(id: index, image: image, metadata: rows[index])
        }
    }

    // A poll only checks for completion. The serial pipe remains available for
    // the main image while background work uses the same decoded photograph.
    func filmFrames() async throws -> [NSImage] {
        guard let source else { throw Problem("Open a photograph first.") }
        let stocks = selectableStocks.map { id, _ -> Object in
            var candidate = edit
            if id != edit.stockID || edit.virtual != nil { candidate.setStock(id) }
            var row: Object = ["material": candidate.material, "slide_stock": candidate.slide_stock,
                               "negative_stock": candidate.negativeStock, "instant_stock": candidate.instantStock,
                               "bw_stock": candidate.bwStock,
                               "area_grain": candidate.area_grain ?? (candidate.stock_grain == true),
                               "stock_grain": candidate.stock_grain == true, "assist": candidate.assist,
                               "slide_view": candidate.material == "reversal" ? candidate.effectiveSlideView : "lab_scan"]
            row["stock_variant"] = candidate.stock_variant
            return row
        }
        var req: Object = ["source": source.path, "linear_surface": true, "settings": edit.json,
                           "mode": "films", "stocks": stocks]
        req["frozen"] = active.frozen
        let (reply, frames) = try await requestFrames(req)
        return try proofImages(frames, reply: reply)
    }

    func detailFrame(at point: CGPoint, size: CGSize) async throws -> NSImage {
        guard let source else { throw Problem("No photograph.") }
        var req: Object = ["source": source.path, "linear_surface": true, "settings": edit.json,
                           "mode": "detail", "split": true, "point": [point.x,point.y],
                           "viewport": [Int(size.width), Int(size.height)]]
        req["frozen"] = active.frozen
        let (reply, frames) = try await requestFrames(req)
        guard let tile = try proofImages(frames, reply: reply, interpolate: false).first else {
            throw Problem("Missing detail")
        }
        return tile
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    }

    func requestFrames(_ payload: Object, cancelToken explicitToken: UInt64? = nil) async throws -> (Object, [Data]) {
        let transport = engine, id = UUID().uuidString
        let flag = CancelFlag()
        let targetQueue = dispatchQueue(for: payload)
        let token: UInt64
        if let explicitToken {
            token = explicitToken
        } else if transport.usesNativeEngine,
                  NativeMacEngine.lane(for: payload) == .refinement,
                  (payload["mode"] as? String) != "export" {
            let pane: Int32 = (payload["split"] as? Bool == true) ? 1 : 0
            token = pad_zoom_begin(pane)
        } else {
            token = 0
        }
        func send(_ message: Object) async throws -> (Object, [Data]) {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    targetQueue.async {
                        if flag.isCancelled || (token != 0 && pad_zoom_is_cancelled(token) != 0) {
                            continuation.resume(throwing: CancellationError())
                            return
                        }
                        continuation.resume(with: Result {
                            try transport.call(message, cancelToken: token, isCancelled: { flag.isCancelled })
                        })
                    }
                }
            } onCancel: {
                flag.cancel()
                if token != 0 { pad_zoom_cancel_token(token) }
            }
        }
        try Task.checkCancellation()
        var request = payload
        request["job"] = id
        do {
            var result = try await send(request)
            var pollDelay = 3
            while result.0["pending"] as? Bool == true {
                try await Task.sleep(for: .milliseconds(pollDelay))
                pollDelay = min(12, pollDelay * 2)
                result = try await send(["mode": "poll", "job": id])
            }
            try Task.checkCancellation()
            return result
        } catch {
            flag.cancel()
            if token != 0 { pad_zoom_cancel_token(token) }
            if Task.isCancelled && !transport.usesNativeEngine {
                queue.async { _ = try? transport.call(["mode": "cancel", "job": id]) }
            }
            throw error
        }
    }
    @Published var edit = Edit() {
        didSet {
            if filmCalibrationOpen && (edit.material != "reversal" || edit.scanStockKey != oldValue.scanStockKey) {
                filmCalibrationOpen = false
            }
        }
    }
    @Published var presentation=Presentation()
    @Published var zoom=1.0
    @Published var viewport=CGSize(width:1024,height:768)
    private(set) var detailOrigin="current"
    var originalSize = CGSize(width: 1, height: 1)
    var nativeSize: CGSize { Framing(edit.crop).pixels(originalSize, geometry: edit.geometry).size }

    func cropProof() async throws -> (CGImage, CGRect?) {
        guard let source else { throw Problem("No photograph.") }
        var request: Object = ["source": source.path, "mode": "current", "settings": edit.json,
                               "linear_surface": true, "uncropped": true, "edge": 1440]
        request["frozen"] = active.frozen
        let (reply, frames) = try await requestFrames(request)
        let isSRGB = reply["surface_srgb"] as? Bool == true
        guard let data = frames.first, let sizes = reply["surface_sizes"] as? [[Int]],
              let size = sizes.first, let image = surface(data, size, srgb: isSRGB) else { throw Problem("Missing crop proof.") }
        return (image, Framing.camera(reply["camera_metadata"] as? [Int] ?? []))
    }

    func setCrop(_ crop: [Double]?, geometry: CropGeometry? = nil) {
        let canonical = geometry?.canonical
        guard edit.crop != crop || edit.geometry != canonical else { return }
        edit.crop = crop
        edit.geometry = canonical
        var saved = active.frozen
        if var settings = saved?["settings"] as? Object {
            settings["crop"] = crop
            if let canonical { settings["geometry"] = canonical.json }
            else { settings.removeValue(forKey: "geometry") }
            saved?["settings"] = settings
        }
        remember(frozen: saved)
        scalePoint = nil
        fileSaved = nil
        session += 1
        setMode("current")
    }
    var overview:NSImage?
    var filterProof: NSImage? {
        let items = presentation.items
        if items.count == 4 { return items[edit.assist ? 3 : 1].image }
        if items.count == 3 { return items.first { $0.metadata["delta"] == 0 }?.image }
        return items.first?.image ?? overview
    }
    var inspection:Inspection { Inspection(source:nativeSize,viewport:viewport,zoom:zoom) }
    var hasImage:Bool { !browsing && !presentation.items.isEmpty }
    @Published var name="No photograph"
    @Published var waiting=false
    @Published var settled=false
    @Published var refining=false
    @Published var shadowTradeoff=false
    @Published var exporting=false
    @Published var over=false
    @Published var error=""
    @Published var info=""
    @Published var decision="Choose a photograph to begin."
    @Published var status="ready"
    @Published var subjectText=""
    @Published var meta=""
    @Published var photoMetadata: PhotoMetadataSummary? = nil
    @Published var isRaw=false
    @Published private var cameraReading: (version: Int, ev: Double, curve: Bool)?
    // During replay, reset and undo the previous profile's reading may still
    // be visible while the worker is decoding this version.
    var cameraEV: Double? {
        cameraReading?.version == edit.raw_profile_version ? cameraReading?.ev : nil
    }
    var cameraToneCurve: Bool {
        cameraEV != nil && cameraReading?.curve == true
    }
    @Published var values:[String:Double]=[:]
    @Published var mode="current"
    @Published var picking=false
    @Published var point=[0.5,0.5]
    @Published var source: URL?
    @Published var credit=""
    @Published var fileSaved: URL?
    var next:DispatchWorkItem?
    var queue=DispatchQueue(label:"studio.engine",qos:.userInteractive)
    private let refinementQueue=DispatchQueue(label:"studio.engine.refinement",qos:.utility)
    private let auxiliaryQueue=DispatchQueue(label:"studio.engine.auxiliary",qos:.utility)
    private let engine=PipeEngine()
    private var number=0
    private var inFlight=false
    private var deferred:(Object,Int)?
    private var refinementInFlight=false
    private var deferredRefinement:(Object,Int)?
    var proofLabel: String {
        switch mode {
        case "strips": return "Click to keep a version. White and black show the fraction near each display limit."
        case "proof": return "Native render · fit to window"
        case "detail": return detailOrigin=="unassisted" ? "Without assist · Drag to pan" : "Drag to pan · Double-click to fit"
        case "compare": return "Four working previews · same starting exposure"
        case "unassisted": return settled ? "Full-size render · manual settings" : "Working preview · manual settings"
        default: return settled ? "Full-size render · fit to window" : "Working preview"
        }
    }
    func load(_ url:URL,credit text:String=""){
        guard !exporting, !inStockLab else{return}
        groupDrag(false)
        if let id = currentID { history[id] = (past, future) }
        (past, future) = history[url.path] ?? ([], [])
        active = library.frames[url.path].map(Snapshot.init) ?? Snapshot(edit: Edit(for: url))
        browsing = false
        tray = false
        session += 1; document += 1; scalePoint = nil
        filmCalibrationOpen = false
        presentation=Presentation();overview=nil;zoom=1;detailOrigin="current"
        source=url;name=url.lastPathComponent;credit=text
        point=[0.5,0.5];picking=false;edit=active.edit;mode="current"
        cameraReading=nil
        photoMetadata = ExportMetadata.summary(for: url)
        meta="";isRaw=false;info="";decision="Reading the scene…";status="";subjectText="";values=[:];fileSaved=nil
        update(extra: ["resolve": true])
    }
    func sample(){
        let url=labDirectory.appendingPathComponent("FilmComputerPublicRAWs/p02.raf")
        load(url,credit:"Lamplit portrait · DanielLikesDT · PIXLS.US · CC BY-SA 4.0")
    }
    func open(){
        let panel=NSOpenPanel()
        panel.title="Open a photograph"
        panel.allowsMultipleSelection = libraryURL != nil
        panel.canChooseDirectories=false
        panel.allowedContentTypes=[.image,.rawImage,.data]
        if panel.runModal() == .OK {
            if libraryURL == nil, let url = panel.url { load(url) }
            else { intake(panel.urls) }
        } else {
            pendingRollName = nil
            pendingRollStock = nil
        }
    }
    func loadRecipe(){
        let panel=NSOpenPanel()
        panel.title="Load the settings for this photograph";panel.allowedContentTypes=[.json]
        if panel.runModal() == .OK,let url=panel.url {mode="current";update(extra:["recipe":url.path],command:"load")}
    }
    func save(tiff:Bool=false,accelerated:Bool=false,jpeg:Bool=false){
        guard let url=source,!waiting else{return}
        let panel=NSSavePanel()
        panel.title="Export print"
        panel.allowedContentTypes=tiff ? [.tiff] : jpeg ? [.jpeg] : [.png]
        panel.nameFieldStringValue=url.deletingPathExtension().lastPathComponent+"-"+edit.material+(tiff ? ".tif":jpeg ? ".jpg":".png")
        panel.message="Choose a new filename to preserve the original."

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

        let sizeRow = NSStackView()
        sizeRow.orientation = .horizontal
        sizeRow.spacing = 8
        let sizeLabel = NSTextField(labelWithString: "Long edge:")
        let sizePopup = NSPopUpButton()
        for edge in ExportOptions.edgePresets {
            let dims = ExportOptions(outputEdge: edge).resolvedDimensions(for: nativeSize)
            let label = edge == 0
                ? "Original (\(Int(nativeSize.width)) × \(Int(nativeSize.height)) px)"
                : "\(edge) px (\(Int(dims.width)) × \(Int(dims.height)) px)"
            sizePopup.addItem(withTitle: label)
            sizePopup.lastItem?.tag = edge
        }
        sizeRow.addArrangedSubview(sizeLabel)
        sizeRow.addArrangedSubview(sizePopup)
        stack.addArrangedSubview(sizeRow)

        var qualitySlider: NSSlider?
        if jpeg {
            let qRow = NSStackView()
            qRow.orientation = .horizontal
            qRow.spacing = 8
            let qLabel = NSTextField(labelWithString: "JPEG quality:")
            let slider = NSSlider(value: 96, minValue: 60, maxValue: 100, target: nil, action: nil)
            slider.numberOfTickMarks = 9
            slider.frame.size.width = 160
            let qValue = NSTextField(labelWithString: "96%")
            qValue.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            @MainActor class QualityWatcher: NSObject {
                let label: NSTextField
                init(_ l: NSTextField) { label = l }
                @objc func update(_ sender: NSSlider) {
                    label.stringValue = "\(Int(sender.doubleValue.rounded()))%"
                }
            }
            let watcher = QualityWatcher(qValue)
            slider.target = watcher
            slider.action = #selector(QualityWatcher.update(_:))
            objc_setAssociatedObject(slider, "watcher", watcher, .OBJC_ASSOCIATION_RETAIN)
            qRow.addArrangedSubview(qLabel)
            qRow.addArrangedSubview(slider)
            qRow.addArrangedSubview(qValue)
            stack.addArrangedSubview(qRow)
            qualitySlider = slider
        }

        let metadataCheck = NSButton(checkboxWithTitle: "Preserve EXIF metadata (capture date, camera, lens, GPS)", target: nil, action: nil)
        metadataCheck.state = .on
        stack.addArrangedSubview(metadataCheck)

        let recipe = NSButton(checkboxWithTitle: "Include a replayable .film.json recipe", target: nil, action: nil)
        recipe.state = .on
        stack.addArrangedSubview(recipe)

        stack.setFrameSize(stack.fittingSize)
        panel.accessoryView = stack
        if panel.runModal() == .OK,let out=panel.url {
            guard !FileManager.default.fileExists(atPath:out.path) else {error="Use a new file name to keep your original and previous exports.";return}
            let chosenEdge = sizePopup.selectedItem?.tag ?? 0
            let chosenQuality = jpeg ? Int((qualitySlider?.doubleValue ?? 96).rounded()) : 96
            exporting=true;fileSaved=nil
            update(extra:[
                "target":out.path,
                "accelerated":accelerated,
                "sidecar":recipe.state == .on,
                "output_edge":chosenEdge,
                "jpeg_quality":chosenQuality,
                "preserve_metadata":metadataCheck.state == .on
            ],command:"export")
        }
    }
    func resizeInspection(_ pixels:CGSize) {
        guard pixels.width>0,pixels.height>0,pixels != viewport else {return}
        viewport=pixels
        if mode=="detail" && !exporting {
            zoom=max(zoom,inspection.minimum)
            update(delay:0.14)
        }
    }
    var canInspect:Bool {
        hasImage && ["current","proof","unassisted","detail"].contains(mode) && !picking && !exporting && !inStockLab
    }
    func fitPhoto(){
        if mode=="detail" {setMode(detailOrigin)}
    }
    func stepZoom(inward:Bool){
        guard canInspect else{return}
        if let level=inspection.step(inward:inward,fromFit:mode != "detail") {
            magnify(level)
        } else if !inward && zoom>inspection.fit {fitPhoto()}
    }
    func magnify(_ value:Double){
        guard canInspect,value.isFinite else{return}
        if value<1 && inspection.fit<1 && (value<inspection.minimum || value<=inspection.fit) {
            fitPhoto();return
        }
        let target=min(Inspection.maximum,max(inspection.fit>=1 ? 1:inspection.minimum,value))
        if mode=="detail" && zoom==target && error.isEmpty {return}
        if mode != "detail" {detailOrigin=mode}
        zoom=target
        mode="detail"
        update(delay:0.04)
    }
    func pan(_ pixels:CGSize){
        guard mode=="detail", !exporting else{return}
        let c=inspection.center(point,drag:pixels)
        guard c != inspection.center(point) else{return}
        point=[c.x/nativeSize.width,c.y/nativeSize.height]
        if let r=presentation.region, !waiting, error.isEmpty {
            let origin=inspection.origin(point)
            let visible=CGRect(x:-origin.x/zoom,y:-origin.y/zoom,
                               width:inspection.bounds.width/zoom,height:inspection.bounds.height/zoom)
            if r.contains(visible.intersection(CGRect(origin:.zero,size:nativeSize))) {return}
        }
        update(delay:0.06)
    }
    func setMode(_ value:String){
        if value=="detail" && mode != "detail" {
            detailOrigin=["proof","unassisted"].contains(mode) ? mode : "current"
            zoom=max(zoom,inspection.minimum)
        }
        if value=="compare" && edit.isDigital {error="Select a film before comparing it with Natural.";return}
        if value=="strips" && edit.locks.contains("film_ev") {error="Unlock film exposure to compare test strips.";return}
        picking=false;mode=value;update()
    }
    func changed(slow:Bool=false){
        var previous = active.edit
        previous.lens = edit.lens
        previous.slide_view = edit.slide_view
        previous.scan = edit.scan
        previous.scans = edit.scans
        if edit != active.edit { remember(frozen: previous == edit ? active.frozen : nil) }
        fileSaved=nil
        if mode=="proof" || mode=="strips" || (mode=="compare" && edit.isDigital) {mode="current"}
        if mode=="unassisted" && edit.assist {mode="current"}
        if slow && grouping && ["current", "unassisted"].contains(mode) {
            let dragEdge = (engine.usesMetalPreview && edit.stock_variant == nil && edit.activeScan?.hasDetail != true) ? 1160 : 800
            update(extra: ["gesture": gesture, "edge": dragEdge])
        } else {
            update(delay: slow ? 0 : 0.01)
        }
    }
    func setAutoExposure(_ enabled: Bool) {
        guard isRaw, !exporting, enabled != edit.autoExposure else { return }
        edit.auto_exposure = enabled
        changed()
    }
    func setRAWExposure(_ exposure: RAWExposure) {
        let upgrade = exposure == .camera && edit.raw_profile_version != RAWExposure.currentProfileVersion
        guard isRaw, !exporting, !edit.autoExposure, exposure != edit.rawExposure || upgrade else { return }
        edit.raw_exposure = exposure
        if upgrade { edit.raw_profile_version = RAWExposure.currentProfileVersion }
        changed()
    }
    func resetRAWExposure() {
        guard isRaw, !exporting else { return }
        edit.raw_exposure = .camera
        edit.raw_profile_version = RAWExposure.currentProfileVersion
        edit.auto_exposure = false
        edit.manual["film_ev"] = 0
        changed()
    }
    func setRAWBradford(_ enabled: Bool) {
        guard isRaw, !exporting, enabled != edit.rawBradford else { return }
        edit.raw_bradford = enabled
        changed()
    }
    func setLensShading(_ amount: Double) {
        guard isRaw, !exporting else { return }
        let clamped = max(0.0, min(1.0, (amount * 100).rounded() / 100))
        guard abs(clamped - edit.lensShading) > 1e-4 else { return }
        edit.lens_shading = clamped > 1e-4 ? clamped : nil
        changed(slow: true)
    }
    func applySlideView(_ view: String) {
        guard edit.material == "reversal", edit.effectiveSlideView != view else { return }
        inStockLab = false
        let prevKey = edit.scanStorageKey
        edit.slide_view = view
        edit.switchScanOutput(from: prevKey)
        remember(frozen: active.frozen)
        fileSaved = nil
        update()
    }
    var slideViewSelection: Binding<String> {
        Binding(get: { self.edit.effectiveSlideView }, set: { self.applySlideView($0) })
    }
    func select(_ key:String) {
        let prevKey = edit.scanStorageKey
        edit.virtual=nil;edit.material=key;edit.resetStockVersion()
        edit.switchScanOutput(from: prevKey)
        changed()
    }
    func lock(_ key:String){
        if edit.locks.contains(key){edit.locks.removeAll{$0==key}}
        else {
            if edit.assist,let current=values[key] {edit.manual[key]=current}
            edit.locks.append(key)
        }
        changed()
    }
    func pick(_ x:CGFloat,_ y:CGFloat){
        guard (!waiting || refining),["current","proof","unassisted"].contains(mode) else{return}
        point=[x,y]
        if picking {
            let w=0.16,h=0.16
            edit.subject = Framing(edit.crop).source(CGRect(x: min(max(x-w/2,0),1-w),
                                                           y: min(max(y-h/2,0),1-h), width: w, height: h),
                                                     sourceSize: originalSize, geometry: edit.geometry)
            picking=false;edit.assist=true;changed()
        }else{magnify(1)}
    }
    func update(delay:Double=0,extra:Object=[:],command:String?=nil){
        guard let url=source else{return}
        cancelRefinement()
        cancelDetail()
        number+=1;next?.cancel();waiting=true;error=""
        refining=extra["settled"] as? Bool == true
        if command != "export" {settled=false;shadowTradeoff=false}
        let index=number
        var req:Object=["source":url.path,"linear_surface":true,"settings":edit.json,"mode":command ?? mode,"point":point]
        if let frozen = active.frozen, edit == active.edit, command != "load" { req["frozen"] = frozen }
        if mode=="detail" && command==nil {
            req["viewport"]=inspection.tilePixels
            req["unassisted"]=detailOrigin=="unassisted"
        }
        if mode == "strips", interval > 0 { req["interval"] = interval }
        for (key,value) in extra{req[key]=value}
        if refining {
            let tok = engine.usesNativeEngine ? pad_zoom_begin(0) : 0
            refinementToken = tok
            refinement = Task { [weak self] in
                guard let self else { return }
                let result: Result<(Object, [Data]), Error>
                do { result = .success(try await self.requestFrames(req, cancelToken: tok)) }
                catch { result = .failure(error) }
                guard !Task.isCancelled, self.number == index else { return }
                if self.refinementToken == tok { self.refinementToken = 0 }
                self.receive(result, request: req, index: index)
            }
            return
        }
        // One render in progress and one replaceable latest value. A stream of
        // pointer events must never keep restarting a trailing timer.
        if delay == 0 { enqueue(req, index); return }
        let work=DispatchWorkItem { [weak self] in self?.enqueue(req,index) }
        next=work;DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    func enqueue(_ request:Object,_ index:Int){
        guard index==number else{return}
        if engine.usesNativeEngine && NativeMacEngine.lane(for: request) == .refinement {
            enqueueRefinement(request, index)
            return
        }
        if inFlight {deferred=(request,index);return}
        inFlight=true
        let transport=engine
        queue.async {
            let result=Result {try transport.call(request)}
            DispatchQueue.main.async {
                self.inFlight=false
                if index == self.number {
                    self.receive(result, request: request, index: index)
                } else if self.grouping, request["gesture"] as? Int == self.gesture,
                          request["mode"] as? String == self.mode,
                          case let .success((reply, frames)) = result,
                          let images = try? proofImages(frames, reply: reply),
                          let draft = try? Presentation(images, reply, mode: self.mode) {
                    // Within this drag only, show completed intermediate pixels.
                    // Never install stale settings, status, metering or errors.
                    self.presentation = draft
                }
                if let (r,i)=self.deferred {self.deferred=nil;self.enqueue(r,i)}
            }
        }
    }

    private func enqueueRefinement(_ request: Object, _ index: Int) {
        guard index == number else { return }
        if refinementInFlight { deferredRefinement = (request, index); return }
        refinementInFlight = true
        let transport = engine
        let isExport = (request["mode"] as? String) == "export"
        let tok: UInt64 = isExport ? 0 : pad_zoom_begin(0)
        if tok != 0 { detailToken = tok }
        refinementQueue.async {
            let result = Result {
                try transport.call(request, cancelToken: tok, isCancelled: {
                    tok != 0 && pad_zoom_is_cancelled(tok) != 0
                })
            }
            DispatchQueue.main.async {
                self.refinementInFlight = false
                if tok != 0 && self.detailToken == tok { self.detailToken = 0 }
                if index == self.number {
                    self.receive(result, request: request, index: index)
                }
                if let (r, i) = self.deferredRefinement {
                    self.deferredRefinement = nil
                    self.enqueueRefinement(r, i)
                }
            }
        }
    }

    private func receive(_ result: Result<(Object, [Data]), Error>, request: Object, index: Int) {
        self.waiting=false;self.exporting=false;self.refining=false
        do {
            let (reply,frames)=try result.get()
            if let path=request["target"] as? String {
                self.fileSaved=URL(fileURLWithPath:path)
            }else {
                let proofs=try proofImages(frames, reply: reply, interpolate: self.mode != "detail")
                let shown=try Presentation(proofs,reply,mode:self.mode)
                if request["mode"] as? String=="load",let s=reply["settings"] {
                    var loaded=try JSONDecoder().decode(Edit.self,from:JSONSerialization.data(withJSONObject:s))
                    loaded.finish_scale = 1
                    if loaded.raw_bradford == nil { loaded.raw_bradford = false }
                    if let active = loaded.activeScan {
                        loaded.storeScan(active)
                    }
                    // Recipes store only the active family. A new RAW slide should
                    // still start with Lab Tech off when switching to a negative.
                    if loaded.material == "reversal", loaded.auto_exposure != nil,
                       (reply["photo"] as? Object)?["latitude"] as? String == "raw" {
                        loaded.inactiveAssist = false
                    }
                    self.edit=loaded
                    self.remember(frozen: reply["frozen"] as? Object)
                    self.session += 1; self.fileSaved = nil; self.picking = false
                } else if self.edit.material == "reversal", self.edit == self.active.edit,
                          let resolved = reply["frozen"] as? Object {
                    // A contact sheet can evict the worker's last result. Keep the
                    // accepted decision in this snapshot without making an edit.
                    self.active.frozen = resolved
                }
                if let p=reply["photo"] as? Object,let w=p["native_width"] as? Int,let h=p["native_height"] as? Int,w>0,h>0 {
                    self.originalSize=CGSize(width:w,height:h)
                }
                if proofs.count==1 && shown.region==nil {
                    self.overview=proofs.first
                    if request["gesture"] == nil && request["mode"] as? String == "current",
                       let id = self.currentID, let frame = self.library.frames[id],
                       let img = proofs.first {
                        Studio.onPreviewRendered?(frame, img)
                    }
                }
                self.presentation=shown
                let nowSettled = reply["settled"] as? Bool == true
                if self.settled != nowSettled { self.settled = nowSettled }
                if request["gesture"] == nil && !self.settled && ["current","unassisted"].contains(self.mode) {
                    // Never let an older full-size pass replace a newer edit.
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.14) {
                        guard self.number==index, !self.exporting, !self.grouping else{return}
                        self.update(extra:["settled":true])
                    }
                }
                let scene=reply["scene"] as? Object ?? [:]
                let d=reply["decision"] as? Object ?? [:]
                let p=reply["photo"] as? Object ?? [:]
                let newValues = reply["resolved"] as? [String:Double] ?? [:]
                if self.values != newValues { self.values = newValues }
                let newStatus = d["status"] as? String ?? "manual"
                if self.status != newStatus { self.status = newStatus }
                let newDecision = d["reason"] as? String ?? ""
                if self.decision != newDecision { self.decision = newDecision }
                let newTradeoff = self.mode=="current" && offerTestStrips(self.edit,reply)
                if self.shadowTradeoff != newTradeoff { self.shadowTradeoff = newTradeoff }
                let kind=scene["subject_source"] as? String ?? ""
                if self.scalePoint == nil {
                    let face = (scene["faces"] as? [[Double]])?.first
                    if let box = Framing(self.edit.crop).visible(self.edit.subject ?? face, sourceSize: self.originalSize, geometry: self.edit.geometry) {
                        self.placeScale(CGPoint(x: box.midX, y: box.midY))
                    } else { self.placeScale(CGPoint(x: 0.5, y: 0.5)) }
                }
                let newSubjectText = ["user":"Your selection","face":"Face evidence","scene":"Whole scene"][kind] ?? ""
                if self.subjectText != newSubjectText { self.subjectText = newSubjectText }
                let raw=p["latitude"] as? String=="raw"
                if raw, self.edit.rawExposure == .camera, !self.edit.autoExposure,
                   let version = p["raw_profile_version"] as? Int, let ev = p["anchor_ev"] as? Double {
                    self.cameraReading = (version, ev, p["camera_curve"] as? Bool == true)
                }
                if self.isRaw != raw { self.isRaw = raw }
                let latitude=raw ? "RAW":"SDR · limited latitude"
                let newMeta = "\(Int(self.nativeSize.width)) × \(Int(self.nativeSize.height))    \(latitude)"
                if self.meta != newMeta { self.meta = newMeta }
                let backends = reply["preview_backends"] as? [String] ?? ["reference"]
                let label = backends.map { ["cpu":"CPU", "metal":"Metal", "reference":"Reference"][$0] ?? $0 }
                    .joined(separator: " + ")
                self.info = String(format: "%@ · %.0f ms", label, (reply["seconds"] as? Double ?? 0)*1000)
            }
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}
