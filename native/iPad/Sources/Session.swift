import SwiftUI
import UIKit

enum Control: String, Codable, CaseIterable, Identifiable {
    case exposure = "film_ev", paper = "print_ev", warmth, tint
    var id: String { rawValue }
    var name: String {
        switch self {
        case .exposure: "Exposure"
        case .paper: "Paper"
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
    func label(_ value: Double, unit: Bool = false) -> String {
        let n = abs(value) < 0.005 ? 0 : value
        return String(format: n > 0 ? "%+.2f" : "%.2f", n) + (unit && ev ? " EV" : "")
    }
    func bounded(_ n: Double, from old: Double) -> Double {
        min(max(old, limit), max(min(old, -limit), (n * 100).rounded() / 100))
    }
    // Full always shows both limits. Keep a locked or replayed total that
    // exceeds normal travel reachable without extending the opposite end.
    func fullStops(at value: Double) -> [Double] {
        let half = bounded(limit / 2, from: 0)
        return [min(-limit, value), -half, 0, half, max(limit, value)]
    }
    func steps(at value: Double) -> [Double] {
        // Keep five different choices, including a pinned total outside normal travel.
        let below = Int(max(0, (value + limit) / step + 1e-7))
        let above = Int(max(0, (limit - value) / step + 1e-7))
        let current = max(4 - above, min(2, below))
        return (0..<5).map { value + Double($0 - current) * step }
    }
}

struct Stock: Decodable, Identifiable {
    let id, name, family, model, fast, revision: String
    let axes: [String: StockAxis]?
    let baseline: StockProfile?
    let areaModel, areaRevision: String?
    let grainModel, grainRevision: String?
    let grainScale: Double?
    var parent: String { id == "ektachrome100" ? "reversal" : id }
    var decision: Decision?
    var paper: Bool { id == "negative" }
    var slide: Bool { family == "Reversal" }
    var controls: [Control] { Control.allCases.filter { $0 != .paper || paper } }
    var lab: [String: Double] { decision?.delta ?? [:] }
    var reason: String { decision?.reason ?? "Reading the photograph…" }
}

struct Catalog: Decodable {
    let stocks: [Stock]
    let examples: [Frame]
    let raw: Set<String>
    let compatible: [String]
    let lenses: [LensFilter]
    let lensModel: String
    let inputVersion, transform: String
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
    var stocks: [Stock] { Catalog.shared.stocks }
    static let root: URL = Session.testing
        ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        : URL.applicationSupportDirectory.appendingPathComponent("FilmComputer/Roll")
    var folder: URL { example ? Catalog.folder : Self.root.appendingPathComponent(id) }
    var url: URL { folder.appendingPathComponent(file) }
    var raw: Bool { Catalog.shared.raw.contains(url.pathExtension.lowercased()) }
    var editKey: String { "filmcomputer.photo.1." + id }
    var size: CGSize { CGSize(width: width, height: height) }
    var aspect: CGFloat { CGFloat(width) / CGFloat(height) }

    static func localFrame(_ id: String) -> Frame? {
        let dir = root.appendingPathComponent(id)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("frame.json")),
              let f = try? JSONDecoder().decode(Frame.self, from: data), f.id == id,
              !f.example, FileManager.default.fileExists(atPath: f.url.path) else { return nil }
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
    var grain = 0.7
    var halation = 0.7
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
    var intent: Intent = .auto
    var subject: [Double]?
    var finish = Finish()
    var filter = false
    var lens_filter: LensFilter?
    var lens: LensFilter? {
        get { filter ? .warm : lens_filter }
        set {
            filter = newValue == .warm
            lens_filter = filter ? nil : newValue
        }
    }
    // Missing in pre-v2 saved edits. Only freshly created edits default to area sampling.
    var areaGrain: Bool? = true
    var wideTIFF: Bool? = true
    var stockGrain: Bool?
    var virtual: VirtualStock?
    var frozen: Decision?
    var index = 0
    // Optional so existing saved edits decode unchanged.
    var individualStock: Bool?
    var assisted = true
    var manual: [Control: Double] = [:]
    var pins: Set<Control> = []

    func offset(_ c: Control) -> Double { manual[c, default: 0] }
    func contribution(_ c: Control, _ stock: Stock) -> Double {
        assisted && !pins.contains(c) ? stock.lab[c.id, default: 0] : 0
    }
    func total(_ c: Control, _ stock: Stock) -> Double { offset(c) + contribution(c, stock) }
}

@Observable final class Session: Identifiable {
    let frame: Frame
    var id: String { frame.id }
    private(set) var edit = Edit()
    private var previous: [Edit] = []
    private var future: [Edit] = []
    var axis: Control = .exposure
    var point: CGPoint
    var detailVisible: Bool?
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
    var printSize: CGSize { Framing(edit.crop).pixels(frame.size).size }
    var aspect: CGFloat { printSize.width / printSize.height }
    func selectSubject() {
        let region = Viewport(size: .zero, aspect: aspect).crop(point: point, tileAspect: 1)
        update { $0.subject = Framing($0.crop).source(region) }
    }
    var filmName: String { edit.virtual?.name ?? stock.name }
    var current: Double { edit.offset(axis) }
    private var fineAxes: Set<Control> = []
    var fine: Bool { fineAxes.contains(axis) }

    // Deliberately switching to Fine centers the window once. Lifting a
    // finger or moving to another stop never pulls the ruler back to center.
    func setFine(_ enabled: Bool) {
        guard enabled != fine else { return }
        audition = nil
        if enabled {
            fineAxes.insert(axis)
            let travel = axis.limit - 2 * axis.step
            let center = (current / axis.step).rounded() * axis.step
            stripCenters[axis] = abs(current) > axis.limit ? current : min(travel, max(-travel, center))
        } else {
            fineAxes.remove(axis)
        }
    }

    var choices: [Double] {
        guard fine else { return axis.fullStops(at: current) }
        let stops = axis.steps(at: stripCenters[axis, default: 0])
        if abs(current) > axis.limit { return stops }
        return stops.map { axis.bounded($0, from: current) }
    }

    private func alignScales() {
        for control in fineAxes {
            let value = edit.offset(control)
            let center = stripCenters[control, default: 0]
            let step = control.step
            if abs(value) > control.limit {
                stripCenters[control] = value
            } else if abs(center) > control.limit || abs(value - center) > 2 * step + 1e-8 {
                let anchor = abs(center) > control.limit ? 0 : center
                let shift = max(0, ceil(abs(value - anchor) / step - 1e-8) - 2) * step
                stripCenters[control] = anchor + (value < anchor ? -shift : shift)
            }
        }
    }

    func commitFinish() {
        guard let finishPreview else { return }
        update { $0.finish = finishPreview }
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
        self.init(frame, savedData: Self.testing ? nil : UserDefaults.standard.data(forKey: frame.editKey))
    }

    init(_ frame: Frame, savedData: Data?) {
        self.frame = frame
        edit = Edit(crop: frame.initialCrop)
        if let data = savedData,
           var saved = try? JSONDecoder().decode(Edit.self, from: data), frame.stocks.indices.contains(saved.index) {
            if saved.areaGrain == nil { saved.areaGrain = saved.stockGrain == true && saved.virtual == nil }
            edit = saved
        }
        switch frame.name {
        case "Breakwater": point = CGPoint(x: 0.665, y: 0.716)
        case "Headland": point = CGPoint(x: 0.432, y: 0.438)
        default: point = CGPoint(x: 0.5, y: 0.5)
        }
        alignScales()
    }
    static let testing = ProcessInfo.processInfo.arguments.contains("-Testing")
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil
    private func restore(_ value: Edit) {
        audition = nil
        finishPreview = nil
        edit = value
        alignScales()
        if !Self.testing { UserDefaults.standard.set(try? JSONEncoder().encode(edit), forKey: frame.editKey) }
        if !stock.controls.contains(axis) { axis = .exposure }
    }
    func update(replay: Bool = false, _ change: (inout Edit) -> Void) {
        var copy = edit
        change(&copy)
        if !replay && MeterKey(frame, edit) != MeterKey(frame, copy) { copy.frozen = nil }
        audition = nil
        finishPreview = nil
        guard copy != edit else { return }
        previous.append(edit)
        if previous.count > 80 { previous.removeFirst() }
        future.removeAll()
        restore(copy)
    }
    func activate(_ newAxis: Control) {
        guard stock.controls.contains(newAxis) else { return }
        audition = nil
        axis = newAxis
    }
    func preview(_ value: Double?) {
        audition = value.map { axis.bounded($0, from: current) }
    }
    func apply() {
        guard let audition else { return }
        if abs(current - audition) < 0.00001 { self.audition = nil; return }
        update { $0.manual[axis] = audition }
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
    var stacked: Bool { width < 990 || size.height > width }
    var compact: Bool { width < 655 }
    var short: Bool { size.height < 620 }
    var margin: CGFloat { compact ? 14 : 24 }
    var bar: CGFloat { compact ? 100 : (short ? 52 : 64) }
    var stock: CGFloat { min(244, width * 0.183) }
    var lab: CGFloat { min(296, width * 0.224) }
    var gutter: CGFloat { max(14, min(28, (width - 720) / 22)) }
    var stripWidth: CGFloat {
        stacked ? width - 2 * margin : width - stock - lab - 2 * gutter - 2
    }
    var tileWidth: CGFloat { (stripWidth - 12) / 5 }
    var tileHeight: CGFloat { min(short ? 50 : 94, max(48, tileWidth * 0.59)) }
    var tileAspect: CGFloat { tileWidth / tileHeight }
    var type: CGFloat { min(18, max(14, width / 72)) }
}
