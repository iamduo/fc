import Foundation
import CoreGraphics

struct MeterKey: Hashable {
    let wideTIFF: Bool
    let frame: String
    let index: Int
    let intent: Intent
    let subject: [Double]?
    let assisted: Bool
    let locked: [Control: Double]
    let frozen: Decision?

    init(_ frame: Frame, _ edit: Edit) {
        wideTIFF = edit.wideTIFF == true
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
    let profile: StockProfile?
    init(_ stock: Stock, draft: VirtualStock? = nil) throws {
        let url = Catalog.folder.appendingPathComponent(stock.id + ".fcp")
        if let draft {
            guard draft.valid(for: stock), let base = stock.baseline else { throw Failure("Incompatible Stock Lab profile.") }
            var data = [Double](repeating: 0, count: 777)
            guard let ptr = pad_draft(url.path, draft.controls, &data) else { throw Failure("Could not develop the stock variation.") }
            pointer = ptr
            func rows(_ start: Int, _ count: Int) -> [[Double]] {
                (0..<3).map { i in
                    let at = start + count * i
                    return Array(data[at..<(at + count)])
                }
            }
            profile = StockProfile(sensitivity: rows(0,81), dyes: rows(243,81), curves: rows(486,97),
                                   base: base.base, interaction: base.interaction + (draft.changes["interaction"] ?? 0))
            return
        }
        profile = stock.baseline
        guard let p = pad_stock(url.path) else { throw Failure("Could not load \(stock.name).") }
        pointer = p
    }
    deinit { pad_close(pointer) }
}

enum Resolution: Hashable {
    case interactive, proof, native
}

struct PrintKey: Hashable {
    let id: String
    let edit: Edit
    var resolution: Resolution

    init(_ frame: Frame, _ edit: Edit, _ resolution: Resolution) {
        id = frame.id
        // An untouched offset and a zero on the strip give identical prints.
        var canonical = edit
        canonical.individualStock = nil
        canonical.manual = edit.manual.filter { $0.value != 0 }
        self.edit = canonical
        self.resolution = resolution
    }
}

enum PreviewBackend { case automatic, metal, cpu }

private final class MetalPreview {
    private let pointer: UnsafeMutableRawPointer
    private let w: Int
    private let h: Int

    init?(_ raster: Raster) {
        guard let pointer = pad_gpu_create(raster.data, Int32(raster.w), Int32(raster.h)) else { return nil }
        self.pointer = pointer
        w = raster.w
        h = raster.h
    }

    deinit { pad_gpu_close(pointer) }

    func image(_ film: Film, controls: [Double], seed: UInt32, filter: Int32) -> CGImage? {
        var bytes: UnsafePointer<UInt16>?
        guard let surface = pad_gpu_render(pointer, film.pointer, controls, seed, filter, &bytes),
              let bytes else { return nil }
        guard let provider = CGDataProvider(dataInfo: surface, data: bytes, size: w * h * 8,
                                            releaseData: { info, _, _ in pad_gpu_release(info) }) else {
            pad_gpu_release(surface)
            return nil
        }
        return CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64,
                       bytesPerRow: w * 8, space: Raster.srgb, bitmapInfo: .init(rawValue: Raster.info),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private func framed(_ image: CGImage, _ edit: Edit) throws -> CGImage {
    guard let crop = edit.crop else { return image }
    let pixels = Framing(crop).pixels(CGSize(width: image.width, height: image.height))
    guard let result = image.cropping(to: pixels) else { throw Failure("Could not crop the print.") }
    return result
}

private func render(_ rgb: Raster, stock: Stock, process: Film, edit: Edit, reuse: Bool = false,
                    metal: MetalPreview? = nil, backend: PreviewBackend = .cpu, sourceEdge: Int = 0) throws -> CGImage {
    try Task.checkCancellation()
    let finish = edit.finish
    let values = Control.allCases.map { $0 == .paper && !stock.paper ? 0 : edit.total($0, stock) }
    var grain = finish.grain
    if edit.areaScale(stock) > 0, grain > 0, sourceEdge > max(rgb.w, rgb.h) {
        let gain = pad_preview_gain(process.pointer, finish.gate_mm, Int32(sourceEdge), Int32(max(rgb.w,rgb.h)))
        grain = min(2, grain * gain)
    }
    let controls = values + [grain, finish.halation, finish.diffusion, finish.gate_mm, edit.areaScale(stock)]
    var filter: Int32 = 0
    if stock.slide, let lens = edit.lens {
        guard let index = Catalog.shared.lenses.firstIndex(of: lens) else { throw Failure("Missing lens filter.") }
        filter = Int32(index + 1)
    }
    if let image = metal?.image(process, controls: controls, seed: finish.seed, filter: filter) {
        try Task.checkCancellation()
        return try framed(image, edit)
    }
    if backend == .metal { throw Failure("Metal preview failed.") }
    let result = reuse ? rgb : Raster(rgb.w, rgb.h)
    guard pad_render(process.pointer, rgb.data, Int32(rgb.w), Int32(rgb.h), controls,
                     finish.seed, filter, result.data) == 1 else {
        throw Failure("The print could not be developed.")
    }
    try Task.checkCancellation()
    let image = try result.image()
    try Task.checkCancellation()
    return try framed(image, edit)
}

// One native job at a time, independent of the interactive queue. A long
// demosaic or print must never hold up the ruler. The two queues share no
// mutable stock tables. A cached negative is only ever read.
private actor NativePrinter {
    private var full: (PrintKey, CGImage)?
    private var material: (String, Film)?

    func discard() {
        full = nil
        material = nil
    }

    func develop(_ frame: Frame, stock: Stock, key: PrintKey, cached: Raster?) throws -> CGImage {
        try Task.checkCancellation()
        if let (last, image) = full, key == last { return image }
        full = nil
        let model = key.edit.model(stock)
        if material?.0 != model { material = (model, try Film(stock, draft: key.edit.virtual)) }
        let rgb = try cached ?? Raster.read(frame.url, anchor: frame.anchor, wideTIFF: key.edit.wideTIFF == true)
        guard rgb.w == frame.width, rgb.h == frame.height else {
            throw Failure("Decoded dimensions differ from the imported photograph.")
        }
        // fc_neutral and fc_expose consume a pixel before writing it. Reuse
        // only a freshly decoded native buffer, never a cached source.
        let image = try render(rgb, stock: stock, process: material!.1, edit: key.edit, reuse: cached == nil)
        full = (key, image)
        return image
    }
}

// Serialize the memory-heavy work off the main actor. All five crops and the
// loupe share the developed surface. Panning changes geometry only.
actor Darkroom {
    static let shared = Darkroom()
    private let previewEdge: Int32 = 1440
    private var variation: (VirtualStock, Film)?
    private var films: [String: Film] = [:]
    private var wideTIFF = true
    private var working: (String, Raster)?
    private var negative: (String, Raster)?
    private var faces: [Double]?
    private var decisions: [MeterKey: Decision] = [:]
    private var prints: [PrintKey: CGImage] = [:]
    private var order: [PrintKey] = []
    private var small: Raster?
    private let printer = NativePrinter()
    private var metal: MetalPreview?
    private let backend: PreviewBackend

    private let gallery: Bool
    init(backend: PreviewBackend = .automatic, gallery: Bool = false) {
        self.backend = backend
        self.gallery = gallery
    }

    func discard() async {
        prints.removeAll()
        order.removeAll()
        metal = nil
        small = nil
        working = nil
        negative = nil
        faces = nil
        variation = nil
        films.removeAll()
        await printer.discard()
    }

    private func film(_ stock: Stock, _ draft: VirtualStock? = nil) throws -> Film {
        if let draft {
            if let (last, film) = variation, last == draft { return film }
            // Drop any GPU bindings before a material address can be reused.
            metal = nil
            let film = try Film(stock, draft: draft)
            variation = (draft, film)
            return film
        }
        if let result = films[stock.id] { return result }
        let result = try Film(stock)
        films[stock.id] = result
        return result
    }
    private func cache(_ frame: Frame, _ original: Raster, wideTIFF: Bool = true) {
        self.wideTIFF = wideTIFF
        // Keep one decoded negative on larger iPads. Reusing the full RGB buffer
        // saves another demosaic when going from Develop to inspection or export.
        let budget = min(UInt64(480 << 20), ProcessInfo.processInfo.physicalMemory / 16)
        negative = !gallery && original.isNative && original.count * 12 <= budget ? (frame.id, original) : nil
        metal = nil
        small = nil
        working = (frame.id, original.scaled(Int(previewEdge)))
        faces = nil
    }
    private func source(_ frame: Frame, _ edit: Edit) throws -> Raster {
        let wide = edit.wideTIFF == true
        if let (key, raster) = working, key == frame.id, wide == wideTIFF { return raster }
        negative = nil
        let original = try Raster.read(frame.url, anchor: frame.anchor, previewEdge: previewEdge, wideTIFF: wide)
        cache(frame, original, wideTIFF: wide)
        return working!.1
    }

    func importPhoto(_ url: URL, name: String? = nil) async throws -> Frame {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let id = try Raster.digest(url)
        await printer.discard()
        if let frame = Frame.localFrame(id) ?? Catalog.shared.examples.first(where: { $0.id == id }) {
            return frame
        }
        try FileManager.default.createDirectory(at: Frame.root, withIntermediateDirectories: true)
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
        let original = try Raster.read(target, previewEdge: previewEdge)
        let crop = Catalog.shared.raw.contains(target.pathExtension.lowercased())
            ? Framing.cameraCrop(cameraMetadata(target)) : nil
        let frame = Frame(id: id, name: name ?? url.deletingPathExtension().lastPathComponent, file: file,
                          width: original.nativeWidth, height: original.nativeHeight, anchor: original.anchor, example: false, initialCrop: crop)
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
        let rgb = try source(frame, edit)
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

    // Reuse a just-edited RAW on return to the sheet. Never load a different
    // negative here, since that would evict the editor's working buffers.
    func warmContactPrint(_ frame: Frame, _ edit: Edit) throws -> CGImage? {
        guard working?.0 == frame.id else { return nil }
        return try contactPrint(frame, edit)
    }

    // The contact sheet meters the same working negative as Develop. Use
    // smaller surfaces for display and never retain a full RAW in the gallery.
    func contactPrint(_ frame: Frame, _ edit: Edit) throws -> CGImage {
        try Task.checkCancellation()
        var stock = frame.stocks[edit.index]
        stock.decision = try resolve(frame, edit)
        let rgb = try source(frame, edit).scaled(720)
        return try render(rgb, stock: stock, process: film(stock, edit.virtual), edit: edit, metal: MetalPreview(rgb), sourceEdge: max(frame.width,frame.height))
    }

    func labFrame(_ frame: Frame, _ edit: Edit) throws -> (CGImage, StockProfile) {
        try Task.checkCancellation()
        var stock = frame.stocks[edit.index]
        stock.decision = try resolve(frame, edit)
        let rgb = try source(frame, edit).scaled(680)
        let material = try film(stock, edit.virtual)
        guard let profile = material.profile else { throw Failure("Missing layer data.") }
        let result = try render(rgb, stock: stock, process: material, edit: edit, metal: MetalPreview(rgb), sourceEdge: max(frame.width,frame.height))
        return (result, profile)
    }

    private func cached(_ key: PrintKey) -> CGImage? {
        guard let image = prints[key] else { return nil }
        if order.last != key {
            order.removeAll { $0 == key }
            order.append(key)
        }
        return image
    }

    private func cameraMetadata(_ url: URL) -> [Int] {
        var data = [Int32](repeating: 0, count: 14)
        pad_framing(url.path, &data)
        return data.map(Int.init)
    }

    func cropProof(_ frame: Frame, _ edit: Edit) async throws -> (CGImage, CGRect?) {
        var full = edit
        full.crop = nil
        let image = try await develop(frame, full)
        return (image, frame.raw ? Framing.camera(cameraMetadata(frame.url)) : nil)
    }

    func develop(_ frame: Frame, _ edit: Edit, resolution: Resolution = .proof) async throws -> CGImage {
        try Task.checkCancellation()
        let key = PrintKey(frame, edit, resolution)
        if resolution == .interactive, let image = cached(PrintKey(frame, edit, .proof)) { return image }
        if let image = cached(key) { return image }
        var stock = frame.stocks[edit.index]
        stock.decision = try resolve(frame, edit)
        if resolution == .native {
            let original = negative?.0 == frame.id && wideTIFF == (edit.wideTIFF == true) ? negative?.1 : nil
            return try await printer.develop(frame, stock: stock, key: key, cached: original)
        }
        let proof = try source(frame, edit)
        let image: CGImage
        // Metal keeps the full proof sharp during a gesture. Promote the
        // last sample directly on release, without another development.
        if resolution == .proof, let sample = cached(PrintKey(frame, edit, .interactive)),
           CGSize(width: sample.width, height: sample.height) == Framing(edit.crop).pixels(CGSize(width: proof.w, height: proof.h)).size {
            image = sample
        } else {
            let process = try film(stock, edit.virtual)
            if backend != .cpu && metal == nil { metal = MetalPreview(proof) }
            var rgb = proof
            if resolution == .interactive && metal == nil {
                if small == nil { small = proof.scaled(640) }
                rgb = small!
            }
            image = try render(rgb, stock: stock, process: process, edit: edit,
                               metal: metal, backend: backend, sourceEdge: max(frame.width,frame.height))
        }
        // Keep the five strip proofs warm while dragging through many values.
        let limit = resolution == .interactive ? 2 : 9
        let peers = order.filter { $0.resolution == resolution }
        if peers.count >= limit, let oldest = peers.first {
            prints.removeValue(forKey: oldest)
            order.removeAll { $0 == oldest }
        }
        order.append(key)
        prints[key] = image
        return image
    }
}
