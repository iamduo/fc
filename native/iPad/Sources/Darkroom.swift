import Foundation
import CoreGraphics

struct MeterKey: Hashable {
    let frame: String
    let index: Int
    let intent: Intent
    let subject: [Double]?
    let assisted: Bool
    let locked: [Control: Double]
    let frozen: Decision?

    init(_ frame: Frame, _ edit: Edit) {
        self.frame = frame.id
        index = edit.index
        intent = edit.intent
        subject = edit.subject
        assisted = edit.assisted
        locked = Dictionary(uniqueKeysWithValues: edit.pins.map { ($0, edit.offset($0)) })
        frozen = edit.frozen
    }
}

private final class Film {
    let pointer: UnsafeMutableRawPointer
    init(_ stock: Stock) throws {
        let url = Catalog.folder.appendingPathComponent(stock.id + ".fcp")
        guard let p = pad_stock(url.path) else { throw Failure("Could not load \(stock.name).") }
        pointer = p
    }
    deinit { pad_close(pointer) }
}

struct PrintKey: Hashable {
    let id: String
    let edit: Edit
    var native = false
}

// Serialize the memory-heavy work off the main actor. All five crops and the
// loupe share the developed surface. Panning changes geometry only.
actor Darkroom {
    static let shared = Darkroom()
    private let previewEdge: Int32 = 1440
    private var films: [String: Film] = [:]
    private var working: (String, Raster)?
    private var negative: (String, Raster)?
    private var faces: [Double]?
    private var decisions: [MeterKey: Decision] = [:]
    private var prints: [PrintKey: CGImage] = [:]
    private var order: [PrintKey] = []
    private var full: (PrintKey, CGImage)?

    func discard() {
        prints.removeAll()
        order.removeAll()
        full = nil
        working = nil
        negative = nil
        faces = nil
        films.removeAll()
    }

    private func film(_ stock: Stock) throws -> Film {
        if let result = films[stock.id] { return result }
        let result = try Film(stock)
        films[stock.id] = result
        return result
    }
    private func cache(_ frame: Frame, _ original: Raster) {
        // Keep one decoded negative on larger iPads. Reusing the full RGB buffer
        // saves another demosaic when going from Develop to inspection or export.
        let budget = min(UInt64(480 << 20), ProcessInfo.processInfo.physicalMemory / 16)
        negative = original.isNative && original.count * 12 <= budget ? (frame.id, original) : nil
        working = (frame.id, original.scaled(Int(previewEdge)))
        faces = nil
    }
    private func source(_ frame: Frame, native: Bool = false) throws -> Raster {
        if let (key, raster) = working, key == frame.id,
           !native || (raster.w == frame.width && raster.h == frame.height) { return raster }
        if native, let (key, pixels) = negative, key == frame.id { return pixels }
        if negative?.0 != frame.id { negative = nil; full = nil }
        let original = try Raster.read(frame.url, anchor: frame.anchor, previewEdge: native ? 0 : previewEdge)
        if native {
            guard original.w == frame.width, original.h == frame.height else {
                throw Failure("Decoded dimensions differ from the imported photograph.")
            }
            return original
        }
        cache(frame, original)
        return working!.1
    }

    func importPhoto(_ url: URL, name: String? = nil) throws -> Frame {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = try Raster.digest(url)
        if let frame = try Frame.load().first(where: { $0.id == id }) { return frame }
        let fm = FileManager.default
        let folder = Frame.root.appendingPathComponent(id)
        let staging = Frame.root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let file = "source." + url.pathExtension.lowercased()
        let target = staging.appendingPathComponent(file)
        try fm.copyItem(at: url, to: target)
        guard try Raster.digest(target) == id else { throw Failure("The original changed during import.") }
        negative = nil
        full = nil
        let original = try Raster.read(target, previewEdge: previewEdge)
        let frame = Frame(id: id, name: name ?? url.deletingPathExtension().lastPathComponent, file: file,
                          width: original.nativeWidth, height: original.nativeHeight, anchor: original.anchor, example: false)
        try JSONEncoder().encode(frame).write(to: staging.appendingPathComponent("frame.json"), options: .atomic)
        try fm.moveItem(at: staging, to: folder)
        cache(frame, original)
        return frame
    }

    func resolve(_ frame: Frame, _ edit: Edit) throws -> Decision {
        try Task.checkCancellation()
        if !edit.assisted { return Decision() }
        if let frozen = edit.frozen { return frozen }
        let key = MeterKey(frame, edit)
        if let d = decisions[key] { return d }
        let rgb = try source(frame)
        let stock = try film(frame.stocks[edit.index])
        if faces == nil && edit.subject == nil { faces = rgb.faces() }
        let boxes = edit.subject.map { $0 + [1] } ?? faces ?? []
        let count = edit.subject == nil ? boxes.count / 5 : -1
        let mask = Control.allCases.enumerated().reduce(0) {
            $0 | (edit.pins.contains($1.element) ? 1 << $1.offset : 0)
        }
        var result = [Double](repeating: 0, count: 8)
        var message = [CChar](repeating: 0, count: 256)
        try Task.checkCancellation()
        guard pad_meter(stock.pointer, rgb.data, Int32(rgb.w), Int32(rgb.h), edit.intent.rawValue,
                        Int32(mask), Control.allCases.map(edit.offset), boxes, Int32(count),
                        frame.raw ? 0 : 1, &result, &message, 256) == 1 else {
            throw Failure("Could not meter the photograph.")
        }
        let d = Decision(delta: Dictionary(uniqueKeysWithValues: zip(Control.allCases.map(\.id), result)),
                         reason: String(cString: message), status: ["hold", "apply", "abstain"][Int(result[7])],
                         source: ["scene", "user", "face"][Int(result[6])], gain: result[4], risk: result[5])
        if decisions.count >= 160 { decisions.removeAll() }
        decisions[key] = d
        return d
    }

    func develop(_ frame: Frame, _ edit: Edit, native: Bool = false) throws -> CGImage {
        try Task.checkCancellation()
        let key = PrintKey(id: frame.id, edit: edit, native: native)
        if let image = prints[key] { return image }
        if let (last, image) = full, key == last { return image }
        if native { full = nil }
        var stock = frame.stocks[edit.index]
        stock.decision = try resolve(frame, edit)
        let process = try film(stock)
        let rgb = try source(frame, native: native)
        // fc_neutral and fc_expose consume a pixel before writing it.
        // Only reuse a freshly decoded native buffer, never a cached source.
        let canReuse = native && rgb !== negative?.1 && rgb !== working?.1
        let result = canReuse ? rgb : Raster(rgb.w, rgb.h)
        let finish = edit.finish
        let values = Control.allCases.map { $0 == .paper && !stock.paper ? 0 : edit.total($0, stock) }
        let controls = values + [finish.grain, finish.halation, finish.diffusion, finish.gate_mm]
        try Task.checkCancellation()
        guard pad_render(process.pointer, rgb.data, Int32(rgb.w), Int32(rgb.h), controls,
                         finish.seed, stock.slide && edit.filter ? 1 : 0, result.data) == 1 else {
            throw Failure("The print could not be developed.")
        }
        try Task.checkCancellation()
        let image = try result.image()
        if native {
            full = (key, image)
        } else {
            if order.count >= 9 { prints.removeValue(forKey: order.removeFirst()) }
            order.append(key)
            prints[key] = image
        }
        return image
    }
}
