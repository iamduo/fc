import Foundation
import CoreGraphics
import Darwin

struct CameraExposure: Equatable {
    var legacyEV: Double = 0
    var curve: [Double]?
    // The calibrated curve replaces the old exposure gain.
    var anchor: Double { curve == nil ? legacyEV : 0 }

    static func baseline(_ url: URL) -> Double { profile(url).anchor }

    static func profile(_ url: URL) -> CameraExposure {
        let ext = url.pathExtension.lowercased()
        let profiles = Catalog.shared.cameraProfiles
        guard ext == "dng" || profiles.keys.contains(where: { $0.hasPrefix(ext + "/") }) else { return .init() }
        var camera = [CChar](repeating: 0, count: 130)
        var dngEV = 0.0
        guard pad_camera_metadata(url.path, &camera, Int32(camera.count), &dngEV) == 1 else { return .init() }
        let key = ext + "/" + String(cString: camera).lowercased()
        if ext == "dng" {
            let total = (profiles[key] ?? 0) + dngEV
            return .init(legacyEV: total.isFinite && abs(total) <= 8 ? total : 0)
        }
        return .init(legacyEV: profiles[key] ?? 0, curve: Catalog.shared.cameraCurves[key])
    }
}

struct MeterKey: Hashable {
    let wideTIFF: Bool
    let oneLight: Bool
    let highlightRecovery: Bool
    let rawNoiseMode: Int
    let asymmetricDir: Bool
    let devProcess: DevProcessMode?
    let sceneLight: SceneLightPrior?
    let autoExposure: Bool
    let rawExposure: RAWExposure?
    let rawBradford: Bool
    let lensShadingMilli: Int
    let cameraCurve: [Double]?
    let anchor: Double?
    let highlightVariant: String?
    let paper: String?
    let frame: String
    let index: Int
    let intent: Intent
    let subject: [Double]?
    let assisted: Bool
    let locked: [Control: Double]
    let frozen: Decision?

    init(_ frame: Frame, _ edit: Edit) {
        wideTIFF = edit.wideTIFF == true
        oneLight = frame.raw && edit.oneLight == true
        highlightRecovery = frame.raw && edit.useHighlightRecovery
        rawNoiseMode = frame.raw ? edit.rawNoiseMode : 0
        asymmetricDir = edit.useAsymmetricDir
        devProcess = edit.activeDevProcess
        sceneLight = edit.activeSceneLight
        autoExposure = frame.raw && edit.autoExposure == true
        rawExposure = frame.raw && !autoExposure ? edit.rawExposure : nil
        rawBradford = frame.raw && edit.useRawBradford
        lensShadingMilli = frame.raw ? Int((edit.lensShadingStrength * 1000).rounded()) : 0
        cameraCurve = edit.cameraExposure(frame).curve
        anchor = edit.inputAnchor(frame)
        highlightVariant = frame.raw ? edit.highlightVariant : nil
        paper = frame.stocks[edit.index].overridePaper(edit.paper)
        self.frame = frame.id
        index = edit.index
        intent = edit.intent
        subject = edit.subject
        assisted = edit.assisted
        locked = Dictionary(uniqueKeysWithValues: edit.pins.map { ($0, edit.offset($0)) })
        frozen = edit.frozen
    }
}

private final class SceneHandle {
    let pointer: UnsafeMutableRawPointer
    init(_ rgb: Raster, boxes: [Double], count: Int32) throws {
        guard let p = pad_scene_create(rgb.data, Int32(rgb.w), Int32(rgb.h), boxes, count) else {
            throw Failure("Could not analyze the photograph.")
        }
        pointer = p
    }
    deinit { pad_scene_close(pointer) }
}

private struct WorkingKey: Hashable {
    let id: String
    let wideTIFF: Bool
    let oneLight: Bool
    let highlightRecovery: Bool
    let rawNoiseMode: Int
    let rawBradford: Bool
    let lensShadingMilli: Int
    let anchor: Double?
    let cameraCurve: [Double]?
    let highlightVariant: String?

    var highlightPackPath: String? {
        highlightVariant.map { Catalog.folder.appendingPathComponent($0 + ".fcv").path }
    }

    // A nil anchor means a fresh meter. Separate that from both as-shot
    // negatives and exact recipe replays, including their Vision results.
    var stem: String {
        let suffix = anchor.map { "-a" + String($0.bitPattern, radix: 16) } ?? ""
        // Camera and Linear can both have a zero anchor. Never share their
        // negative or Vision boxes when a camera curve is active.
        let profile = cameraCurve == nil ? "" : "-p\(RAWExposure.currentProfileVersion)"
        let hl = highlightVariant.map { "-h-\($0)" } ?? ""
        let noise = rawNoiseMode == 0 ? "" : (rawNoiseMode == 1 ? "-bcc" : "-nr\(rawNoiseMode)")
        let br = rawBradford ? "-br" : ""
        let ls = lensShadingMilli > 0 ? "-ls\(lensShadingMilli)" : ""
        return "\(id)-\(wideTIFF ? "w" : "s")\(oneLight ? "-o" : "")\(highlightRecovery ? "-hr" : "")" + noise + br + ls + suffix + profile + hl
    }
}

// Replaceable on-device cache of 1440px linear Rec.2020 working negatives and
// Vision face boxes. Shared between the Contact Sheet and Develop so opening a
// previously seen or imported RAW skips LibRaw demosaic and face detection.
private enum WorkingStore {
    private static let magic: UInt64 = 0x4643574E_30303032
    private static let maxBytes: Int64 = 512 * 1024 * 1024

    private struct Header {
        var magic: UInt64
        var version: UInt64
        var w: Int32
        var h: Int32
        var nativeWidth: Int32
        var nativeHeight: Int32
        var anchor: Double
        var sourceSize: Int64
        var sceneWB0: Double
        var sceneWB1: Double
        var sceneWB2: Double
    }

    private struct SavedFaces: Codable {
        let version: String
        let faces: [Double]
    }

    private static var folder: URL {
        Session.testing ? Frame.root.appendingPathComponent("Working")
            : URL.cachesDirectory.appendingPathComponent("WorkingNegative-v1")
    }

    private static func versionHash() -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in Catalog.shared.inputVersion.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    private static func sourceFileSize(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return nil }
        return size.int64Value
    }

    private static func readAll(_ fd: Int32, into ptr: UnsafeMutableRawPointer, count: Int) -> Bool {
        var offset = 0
        while offset < count {
            let n = Darwin.read(fd, ptr.advanced(by: offset), count - offset)
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                return false
            }
            offset += n
        }
        return true
    }

    private static func writeAll(_ fd: Int32, from ptr: UnsafeRawPointer, count: Int) -> Bool {
        var offset = 0
        while offset < count {
            let n = Darwin.write(fd, ptr.advanced(by: offset), count - offset)
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                return false
            }
            offset += n
        }
        return true
    }

    static func load(_ frame: Frame, key: WorkingKey) -> (Raster, [Double]?)? {
        guard let srcSize = sourceFileSize(frame.url) else { return nil }
        let url = folder.appendingPathComponent(key.stem + ".fcr")
        let fd = Darwin.open(url.path, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0 else { return nil }
        var header = Header(magic: 0, version: 0, w: 0, h: 0, nativeWidth: 0, nativeHeight: 0,
                            anchor: 0, sourceSize: -1, sceneWB0: .nan, sceneWB1: .nan, sceneWB2: .nan)
        let headerSize = MemoryLayout<Header>.size
        let okHeader = withUnsafeMutableBytes(of: &header) { buf in
            readAll(fd, into: buf.baseAddress!, count: headerSize)
        }
        guard okHeader,
              header.magic == magic,
              header.version == versionHash(),
              header.sourceSize == srcSize,
              header.w > 0, header.h > 0, header.w <= 4096, header.h <= 4096,
              Int(header.nativeWidth) == frame.width, Int(header.nativeHeight) == frame.height,
              header.anchor.isFinite,
              key.anchor == nil || header.anchor == key.anchor else {
            return nil
        }
        let bodyBytes = Int(header.w) * Int(header.h) * 12
        guard st.st_size == off_t(headerSize + bodyBytes) else { return nil }
        let wb: [Double]? = (header.sceneWB0.isFinite && header.sceneWB1.isFinite && header.sceneWB2.isFinite)
            ? [header.sceneWB0, header.sceneWB1, header.sceneWB2] : nil
        let raster = Raster(Int(header.w), Int(header.h), anchor: header.anchor,
                            nativeSize: (Int(header.nativeWidth), Int(header.nativeHeight)), sceneWB: wb)
        guard readAll(fd, into: raster.data, count: bodyBytes) else { return nil }
        _ = utimes(url.path, nil)
        let faces: [Double]?
        if let data = try? Data(contentsOf: folder.appendingPathComponent(key.stem + ".faces.json")),
           let saved = try? JSONDecoder().decode(SavedFaces.self, from: data),
           saved.version == Catalog.shared.inputVersion {
            faces = saved.faces
        } else {
            faces = nil
        }
        return (raster, faces)
    }

    static func save(_ raster: Raster, frame: Frame, key: WorkingKey) {
        guard let srcSize = sourceFileSize(frame.url) else { return }
        let dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = folder.appendingPathComponent(key.stem + ".fcr")
        let tmp = dir.appendingPathComponent(".tmp-\(UUID().uuidString)")
        let fd = Darwin.open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { return }
        var header = Header(magic: magic, version: versionHash(),
                            w: Int32(raster.w), h: Int32(raster.h),
                            nativeWidth: Int32(raster.nativeWidth), nativeHeight: Int32(raster.nativeHeight),
                            anchor: raster.anchor, sourceSize: srcSize,
                            sceneWB0: raster.sceneWB?[0] ?? .nan,
                            sceneWB1: raster.sceneWB?[1] ?? .nan,
                            sceneWB2: raster.sceneWB?[2] ?? .nan)
        let okH = withUnsafeBytes(of: &header) { buf in
            writeAll(fd, from: buf.baseAddress!, count: MemoryLayout<Header>.size)
        }
        let okB = okH && writeAll(fd, from: raster.data, count: raster.count * 12)
        Darwin.close(fd)
        if okB, Darwin.rename(tmp.path, dst.path) == 0 {
            trimIfNeeded(in: dir)
        } else {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    static func saveFaces(_ faces: [Double], key: WorkingKey) {
        let dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let saved = SavedFaces(version: Catalog.shared.inputVersion, faces: faces)
        if let data = try? JSONEncoder().encode(saved) {
            try? data.write(to: folder.appendingPathComponent(key.stem + ".faces.json"), options: .atomic)
        }
    }

    static func remove(_ id: String) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(id + "-") {
            try? fm.removeItem(at: file)
        }
    }

    private static func trimIfNeeded(in dir: URL) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var entries: [(URL, Int64, Date)] = []
        var total: Int64 = 0
        for url in urls where url.pathExtension == "fcr" {
            let vals = try? url.resourceValues(forKeys: Set(keys))
            let size = Int64(vals?.fileSize ?? 0)
            let date = vals?.contentModificationDate ?? .distantPast
            entries.append((url, size, date))
            total += size
        }
        guard total > maxBytes else { return }
        entries.sort { $0.2 < $1.2 }
        for (url, size, _) in entries where total > maxBytes {
            try? fm.removeItem(at: url)
            let faces = url.deletingPathExtension().appendingPathExtension("faces.json")
            try? fm.removeItem(at: faces)
            total -= size
        }
    }
}

private final class WorkingEntry {
    let raster: Raster
    var faces: [Double]?
    var scenes: [[Double]?: SceneHandle] = [:]
    var contactRaster: Raster?
    init(_ raster: Raster) { self.raster = raster }
}

private extension Edit {
    // The independent coating is immutable. Highlight-recovery variants run
    // before the unchanged standard film model and return nil here.
    func variantKey(_ stock: Stock) throws -> String? {
        guard let stockVariant else { return nil }
        guard virtual == nil, areaGrain == true, stockGrain != true else {
            throw Failure("Incompatible film version.")
        }
        guard let version = stock.variants?.first(where: { $0.id == stockVariant }) else {
            throw Failure("Incompatible film version.")
        }
        if version.isHighlightRecovery { return nil }
        return "\(stock.id)@variant:\(stockVariant)"
    }
}

private final class Film {
    let pointer: UnsafeMutableRawPointer?
    let variant: OpaquePointer?
    let profile: StockProfile?
    init(_ stock: Stock, draft: VirtualStock? = nil, baseFilm: Film? = nil, oneLight: Bool = false,
         sceneWB: [Double]? = nil, paper: String? = nil, variantID: String? = nil,
         asymDir: Bool = false, twoPopGrain: Bool = false,
         acutanceMode: Int32 = 0, lensGlass: Int32 = 0, devProcess: Int32 = 0, sceneLight: Int32 = 0) throws {
        if let variantID {
            guard stock.slide, draft == nil,
                  let version = stock.variants?.first(where: { $0.id == variantID }) else {
                throw Failure("Incompatible film version.")
            }
            let file = Catalog.folder.appendingPathComponent(version.id + ".fcv")
            guard let p = pad_variant_open(file.path) else { throw Failure("Could not load \(version.name).") }
            variant = p
            pointer = nil
            profile = nil
            return
        }
        variant = nil
        let pcode = stock.overridePaper(paper)
        let url = Catalog.folder.appendingPathComponent(stock.id + ".fcp")
        let useAsym: Int32 = (asymDir && stock.supportsNegativeFidelity) ? 1 : 0
        let useTwoPop: Int32 = (twoPopGrain && stock.supportsNegativeFidelity) ? 1 : 0
        if let draft {
            guard draft.valid(for: stock), let base = stock.baseline else { throw Failure("Incompatible Stock Lab profile.") }
            var data = [Double](repeating: 0, count: 777)
            let parent = try baseFilm ?? Film(stock, oneLight: oneLight, sceneWB: sceneWB, paper: pcode,
                                              asymDir: asymDir, twoPopGrain: twoPopGrain,
                                              acutanceMode: acutanceMode, lensGlass: lensGlass,
                                              devProcess: devProcess, sceneLight: sceneLight)
            guard let ptr = pad_draft_from(parent.pointer, url.path, draft.controls, &data) else {
                throw Failure("Could not develop the stock variation.")
            }
            if acutanceMode != 0 || lensGlass != 0 || devProcess != 0 || sceneLight != 0 {
                _ = pad_stock_set_optical_lab(ptr, url.path, acutanceMode, lensGlass, devProcess, sceneLight)
            }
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
        if !oneLight && stock.usesLabTiming, let wb = sceneWB, wb.count == 3 {
            let loaded = baseFilm.flatMap { pad_stock_timed_from($0.pointer, wb) }
                ?? pad_stock_timed_paper_fidelity(url.path, pcode, wb, useAsym, useTwoPop)
            guard let p = loaded else { throw Failure("Could not load \(stock.name).") }
            if acutanceMode != 0 || lensGlass != 0 || devProcess != 0 || sceneLight != 0 {
                guard pad_stock_set_optical_lab(p, url.path, acutanceMode, lensGlass, devProcess, sceneLight) == 1 else {
                    pad_close(p)
                    throw Failure("Could not configure Optical Lab for \(stock.name).")
                }
            }
            pointer = p
        } else {
            guard let p = pad_stock_paper_fidelity(url.path, pcode, (oneLight && stock.hasOneLightEnlarger) ? 1 : 0,
                                                   useAsym, useTwoPop) else { throw Failure("Could not load \(stock.name).") }
            if acutanceMode != 0 || lensGlass != 0 || devProcess != 0 || sceneLight != 0 {
                guard pad_stock_set_optical_lab(p, url.path, acutanceMode, lensGlass, devProcess, sceneLight) == 1 else {
                    pad_close(p)
                    throw Failure("Could not configure Optical Lab for \(stock.name).")
                }
            }
            pointer = p
        }
    }
    deinit {
        if let variant { pad_variant_close(variant) }
        if let pointer { pad_close(pointer) }
    }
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
        canonical.scan = edit.activeScan
        canonical.scans = [:]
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

    func image(_ film: Film, controls: [Double], seed: UInt32, filter: Int32, scan: ScanFinish? = nil, outputSpace: Int32 = 0) -> CGImage? {
        var bytes: UnsafePointer<UInt16>?
        let surface: UnsafeMutableRawPointer?
        if let scan, !scan.isIdentity {
            guard !scan.hasDetail else { return nil }
            let params = scan.params28()
            surface = pad_gpu_render_scan(pointer, film.pointer, controls, seed, filter, params, &bytes)
        } else {
            surface = pad_gpu_render(pointer, film.pointer, controls, seed, filter, &bytes)
        }
        guard let surface, let bytes else { return nil }
        guard let provider = CGDataProvider(dataInfo: surface, data: bytes, size: w * h * 8,
                                            releaseData: { info, _, _ in pad_gpu_release(info) }) else {
            pad_gpu_release(surface)
            return nil
        }
        return CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64,
                       bytesPerRow: w * 8, space: OutputColorSpace.cgColorSpace(for: outputSpace),
                       bitmapInfo: .init(rawValue: Raster.info),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private func transformCGImage16(_ image: CGImage, tileOriginX: Int, tileOriginY: Int,
                                srcW: Int, srcH: Int, crop: [Double]?, geometry: CropGeometry,
                                regionX: Int, regionY: Int, regionW: Int, regionH: Int) throws -> CGImage {
    let tileW = image.width, tileH = image.height
    var ownedSrc: [UInt16] = []
    var cfData: CFData? = nil
    let srcPtr: UnsafePointer<UInt16>
    if image.bitsPerComponent == 16 && image.bitsPerPixel == 64 && image.bytesPerRow == tileW * 8,
       let data = image.dataProvider?.data, CFDataGetLength(data) >= tileW * tileH * 8 {
        cfData = data
        srcPtr = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UInt16.self)
    } else {
        ownedSrc = [UInt16](repeating: 0, count: tileW * tileH * 4)
        let ok = ownedSrc.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: tileW, height: tileH,
                                      bitsPerComponent: 16, bytesPerRow: tileW * 8, space: Raster.srgb,
                                      bitmapInfo: Raster.info) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: tileW, height: tileH))
            return true
        }
        guard ok else { throw Failure("Could not prepare image for framing.") }
        srcPtr = ownedSrc.withUnsafeBufferPointer { $0.baseAddress! }
    }
    let outLen = regionW * regionH * 8
    guard let outBytes = malloc(outLen) else { throw Failure("Insufficient memory to transform print.") }
    let dstPtr = outBytes.assumingMemoryBound(to: UInt16.self)
    withExtendedLifetime((cfData, ownedSrc)) {
        if let crop {
            crop.withUnsafeBufferPointer { cp in
                pad_frame_geometry_u16(srcPtr, Int32(tileW), Int32(tileH), Int32(tileOriginX), Int32(tileOriginY),
                                       Int32(srcW), Int32(srcH), cp.baseAddress,
                                       Int32(geometry.rotate), geometry.flip_h ? 1 : 0, geometry.flip_v ? 1 : 0, geometry.angle,
                                       Int32(regionX), Int32(regionY), Int32(regionW), Int32(regionH), dstPtr)
            }
        } else {
            pad_frame_geometry_u16(srcPtr, Int32(tileW), Int32(tileH), Int32(tileOriginX), Int32(tileOriginY),
                                   Int32(srcW), Int32(srcH), nil,
                                   Int32(geometry.rotate), geometry.flip_h ? 1 : 0, geometry.flip_v ? 1 : 0, geometry.angle,
                                   Int32(regionX), Int32(regionY), Int32(regionW), Int32(regionH), dstPtr)
        }
    }
    let outSpace = image.colorSpace ?? Raster.srgb
    guard let provider = CGDataProvider(dataInfo: nil, data: outBytes, size: outLen,
                                        releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) }),
          let outImg = CGImage(width: regionW, height: regionH, bitsPerComponent: 16, bitsPerPixel: 64,
                               bytesPerRow: regionW * 8, space: outSpace, bitmapInfo: .init(rawValue: Raster.info),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else {
        free(outBytes)
        throw Failure("Could not finalize transformed print.")
    }
    return outImg
}

private func framed(_ image: CGImage, _ edit: Edit) throws -> CGImage {
    if let geom = edit.geometry?.canonical {
        let outRect = Framing(edit.crop).pixels(CGSize(width: image.width, height: image.height), geometry: geom)
        return try transformCGImage16(image, tileOriginX: 0, tileOriginY: 0,
                                      srcW: image.width, srcH: image.height,
                                      crop: edit.crop, geometry: geom,
                                      regionX: 0, regionY: 0,
                                      regionW: Int(outRect.width), regionH: Int(outRect.height))
    }
    guard let crop = edit.crop else { return image }
    let pixels = Framing(crop).pixels(CGSize(width: image.width, height: image.height))
    guard let result = image.cropping(to: pixels) else { throw Failure("Could not crop the print.") }
    return result
}

private func renderControls(stock: Stock, process: Film, edit: Edit, width: Int, height: Int,
                            sourceEdge: Int = 0) throws -> ([Double], Int32) {
    // Each serial render queue owns its films. Always set the final projection,
    // including on a cache hit after switching back to Lab Scan. Metering uses
    // the unchanged spectral observer and never reads this display matrix.
    if let pointer = process.pointer {
        if stock.slide && edit.lightbox {
            guard let matrix = stock.lightbox?.matrix, matrix.count == 9 else { throw Failure("Missing lightbox calibration.") }
            _ = pad_stock_set_output_space(pointer, edit.outputSpaceInt, matrix)
        } else {
            _ = pad_stock_set_output_space(pointer, edit.outputSpaceInt, nil)
        }
        if let burn = edit.activeEnlargerBurn {
            let b10 = burn.params10
            _ = pad_stock_set_enlarger_burn(pointer, b10)
        } else {
            _ = pad_stock_set_enlarger_burn(pointer, nil)
        }
        if stock.isBW {
            _ = pad_stock_set_bw_paper_split(
                pointer, edit.effectiveBWGrade, edit.bwToneInt,
                edit.isBWSplitGrade ? 1 : 0, edit.bwSplitSoft ?? 0.0, edit.bwSplitHard ?? 0.0
            )
        }
    }
    let finish = edit.finish
    let values = Control.allCases.map { c -> Double in
        if c == .paper && !stock.hasPaper { return 0 }
        if (c == .warmth || c == .tint) && stock.isBW { return 0 }
        return edit.total(c, stock)
    }
    var grain = finish.grain
    if let pointer = process.pointer, edit.areaScale(stock) > 0, grain > 0, sourceEdge > max(width, height) {
        let gain = pad_preview_gain(pointer, finish.gate_mm, Int32(sourceEdge), Int32(max(width, height)))
        grain = min(2, grain * gain)
    }
    let controls = values + [grain, finish.halation, finish.diffusion, finish.gate_mm, edit.areaScale(stock)]
    var filter: Int32 = 0
    if stock.isBW, let bf = edit.activeBWFilter {
        filter = bf.filterSlot
    } else if !stock.isDigital, let lens = edit.lens {
        guard let index = Catalog.shared.lenses.firstIndex(of: lens) else { throw Failure("Missing lens filter.") }
        filter = Int32(index + 1)
    }
    return (controls, filter)
}

// Transfer the 16-bit surface directly to Core Graphics, including when a
// large native print would otherwise need a second full-sized RGB buffer.
private func renderSurface(_ w: Int, _ h: Int, outputSpace: Int32 = 0, paint: (UnsafeMutablePointer<UInt16>) -> Int32) throws -> CGImage? {
    let size = w * h * 8
    guard let bytes = malloc(size) else { throw RawMemoryFailure(message: "Insufficient memory for the print.") }
    var owned = true
    defer { if owned { free(bytes) } }
    let status = paint(bytes.assumingMemoryBound(to: UInt16.self))
    if status == 2 { throw CancellationError() }
    if Int(status) == PAD_RAW_MEMORY { throw RawMemoryFailure(message: "Insufficient memory for the print.") }
    try Task.checkCancellation()
    guard status == 1, let provider = CGDataProvider(dataInfo: nil, data: bytes, size: size,
        releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) }) else { return nil }
    owned = false
    return CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: w * 8,
                   space: OutputColorSpace.cgColorSpace(for: outputSpace),
                   bitmapInfo: .init(rawValue: Raster.info), provider: provider,
                   decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

private func render(_ rgb: Raster, stock: Stock, process: Film, edit: Edit, reuse: Bool = false,
                    metal: MetalPreview? = nil, backend: PreviewBackend = .cpu, sourceEdge: Int = 0) throws -> CGImage {
    try Task.checkCancellation()
    let (controls, filter) = try renderControls(stock: stock, process: process, edit: edit,
                                                width: rgb.w, height: rgb.h, sourceEdge: sourceEdge)
    let activeScan = edit.activeScan
    if let variant = process.variant {
        let w = Int32(rgb.w), h = Int32(rgb.h)
        let image = try withExtendedLifetime((rgb, process)) {
            try renderSurface(rgb.w, rgb.h) { pixels in
                if let activeScan {
                    let params = activeScan.params28()
                    return pad_variant_render_scan(variant, rgb.data, nil, w, h, 0, 0, w, h, w, h, controls,
                                                   edit.finish.seed, filter, edit.lightbox ? 1 : 0, params, 0, pixels)
                }
                return pad_variant_render(variant, rgb.data, nil, w, h, 0, 0, w, h, w, h, controls,
                                          edit.finish.seed, filter, edit.lightbox ? 1 : 0, 0, pixels)
            }
        }
        guard let image else { throw Failure("Could not develop this film version.") }
        return try framed(image, edit)
    }
    if let image = metal?.image(process, controls: controls, seed: edit.finish.seed, filter: filter,
                                scan: activeScan, outputSpace: edit.outputSpaceInt) {
        try Task.checkCancellation()
        return try framed(image, edit)
    }
    if backend == .metal && activeScan?.hasDetail != true { throw Failure("Metal preview failed.") }
    let result = reuse ? rgb : Raster(rgb.w, rgb.h)
    let ok: Int32
    if let activeScan {
        let params = activeScan.params28()
        ok = pad_render_scan(process.pointer, rgb.data, Int32(rgb.w), Int32(rgb.h), controls,
                             edit.finish.seed, filter, params, result.data)
    } else {
        ok = pad_render(process.pointer, rgb.data, Int32(rgb.w), Int32(rgb.h), controls,
                        edit.finish.seed, filter, result.data)
    }
    guard ok == 1 else {
        throw Failure("The print could not be developed.")
    }
    try Task.checkCancellation()
    let image = try result.image(outputSpace: edit.outputSpaceInt)
    try Task.checkCancellation()
    return try framed(image, edit)
}

// One native job at a time, independent of the interactive queue. A long
// demosaic or print must never hold up the ruler. The two queues share no
// mutable stock tables. A cached negative is only ever read.
private actor NativePrinter {
    private var full: (PrintKey, CGImage)?
    private var material: (String, UInt64, Film)?
    private var decoded: (WorkingKey, UInt64, Raster)?
    private var cachedToken: (WorkingKey, UInt64)?
    private var tokenCounter: UInt64 = 1

    private static var nativeBudget: UInt64 {
        min(UInt64(512 << 20), ProcessInfo.processInfo.physicalMemory / 16)
    }

    private static func hasHeadroom(for bytes: UInt64, reserve: UInt64 = 512 << 20) -> Bool {
        let avail = pad_available_memory()
        return avail == 0 || avail > bytes + reserve
    }

    private func nextToken() -> UInt64 {
        tokenCounter &+= 1
        if tokenCounter == 0 { tokenCounter = 1 }
        return tokenCounter
    }

    func discard() {
        full = nil
        material = nil
        decoded = nil
        cachedToken = nil
        pad_gpu_trim()
    }

    func trimScratch() {
        full = nil
        pad_gpu_trim()
    }

    func hasDecoded(_ wkey: WorkingKey) -> Bool {
        decoded?.0 == wkey
    }

    func remove(_ id: String) {
        if full?.0.id == id { full = nil }
        if decoded?.0.id == id { decoded = nil }
    }

    private func obtainFilm(_ stock: Stock, edit: Edit, sceneWB: [Double]? = nil) throws -> (UInt64, Film) {
        let wb = (edit.oneLight != true && stock.usesLabTiming) ? sceneWB : nil
        let model = try edit.variantKey(stock) ?? edit.model(stock, sceneWB: wb)
        if let current = material, current.0 == model { return (current.1, current.2) }
        material = nil
        let film = try Film(stock, draft: edit.virtual, oneLight: edit.oneLight == true, sceneWB: wb,
                            paper: edit.paper, variantID: edit.independentVariant,
                            asymDir: edit.useAsymmetricDir, twoPopGrain: edit.useTwoPopGrain,
                            acutanceMode: edit.useChemicalAcutance ? 1 : 0,
                            lensGlass: edit.activeLensGlass?.rawInt ?? 0,
                            devProcess: edit.activeDevProcess?.rawInt ?? 0,
                            sceneLight: edit.activeSceneLight?.rawInt ?? 0)
        let tok = nextToken()
        material = (model, tok, film)
        return (tok, film)
    }

    private func obtainRaster(_ frame: Frame, wkey: WorkingKey, cached: Raster?) throws -> (Raster, UInt64, Bool) {
        if let cached {
            if decoded?.0 != wkey { decoded = nil }
            let tok: UInt64
            if let existing = cachedToken, existing.0 == wkey {
                tok = existing.1
            } else {
                tok = nextToken()
                cachedToken = (wkey, tok)
            }
            return (cached, tok, true)
        }
        if let existing = decoded, existing.0 == wkey {
            return (existing.2, existing.1, true)
        }
        // Release all retained native and GPU scratch memory before LibRaw checks os_proc_available_memory().
        full = nil
        decoded = nil
        if UInt64(frame.width) * UInt64(frame.height) > 35_000_000 { material = nil }
        pad_gpu_trim()
        malloc_zone_pressure_relief(nil, 0)
        let rgb = try Raster.read(frame.url, anchor: wkey.anchor, wideTIFF: wkey.wideTIFF,
                                  daylightGate: wkey.oneLight, cameraCurve: wkey.cameraCurve,
                                  highlightPack: wkey.highlightPackPath,
                                  highlightRecovery: wkey.highlightRecovery,
                                  rawNoiseMode: wkey.rawNoiseMode,
                                  rawBradford: wkey.rawBradford,
                                  lensShading: Double(wkey.lensShadingMilli) / 1000.0)
        guard rgb.w == frame.width, rgb.h == frame.height else {
            throw Failure("Decoded dimensions differ from the imported photograph.")
        }
        let tok = nextToken()
        let bytes = UInt64(rgb.count) * 12
        if bytes <= Self.nativeBudget && Self.hasHeadroom(for: bytes) {
            decoded = (wkey, tok, rgb)
            return (rgb, tok, true)
        }
        return (rgb, tok, false)
    }

    func warm(_ frame: Frame, wkey: WorkingKey, cached: Raster?) {
        if cached != nil || decoded?.0 == wkey { return }
        let pixels = UInt64(frame.width) * UInt64(frame.height)
        let bytes = pixels * 12
        guard pixels <= 45_000_000, bytes <= Self.nativeBudget,
              Self.hasHeadroom(for: pixels * 24) else { return }
        guard !Task.isCancelled else { return }
        full = nil
        decoded = nil
        pad_gpu_trim()
        guard let rgb = try? Raster.read(frame.url, anchor: wkey.anchor, wideTIFF: wkey.wideTIFF,
                                        daylightGate: wkey.oneLight, cameraCurve: wkey.cameraCurve,
                                        highlightPack: wkey.highlightPackPath,
                                        highlightRecovery: wkey.highlightRecovery,
                                        rawNoiseMode: wkey.rawNoiseMode,
                                        rawBradford: wkey.rawBradford,
                                        lensShading: Double(wkey.lensShadingMilli) / 1000.0),
              rgb.w == frame.width, rgb.h == frame.height else { return }
        guard !Task.isCancelled else { return }
        if Self.hasHeadroom(for: bytes) {
            decoded = (wkey, nextToken(), rgb)
        }
    }

    func develop(_ frame: Frame, stock: Stock, key: PrintKey, wkey: WorkingKey, cached: Raster?) throws -> CGImage {
        try Task.checkCancellation()
        if let (last, image) = full, key == last { return image }
        full = nil
        let (rgb, _, retained) = try obtainRaster(frame, wkey: wkey, cached: cached)
        let wb = frame.raw ? rgb.sceneWB : nil
        let (_, film) = try obtainFilm(stock, edit: key.edit, sceneWB: wb)
        // fc_neutral and fc_expose consume a pixel before writing it. Reuse
        // only a freshly decoded unretained native buffer, never a cached source.
        let image = try render(rgb, stock: stock, process: film, edit: key.edit, reuse: !retained)
        // A crop can retain the entire native print through its data provider.
        let imageBytes = UInt64(rgb.count) * 8
        if imageBytes <= Self.nativeBudget && Self.hasHeadroom(for: imageBytes) {
            full = (key, image)
        }
        return image
    }

    func developRegion(_ frame: Frame, stock: Stock, key: PrintKey, wkey: WorkingKey,
                       visible: CGRect, cached: Raster?, backend: PreviewBackend, zoomAnchor: Double?,
                       cancelToken: UInt64 = 0) throws -> (CGRect, CGImage) {
        try Task.checkCancellation()
        if pad_zoom_is_cancelled(cancelToken) != 0 { throw CancellationError() }
        let nativeSize = CGSize(width: frame.width, height: frame.height)
        let activeGeom = key.edit.geometry?.canonical
        let framedRect = Framing(key.edit.crop).pixels(nativeSize, geometry: activeGeom)
        let clamped = visible.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let target = clamped.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : clamped
        let minX = Int(framedRect.minX), minY = Int(framedRect.minY)
        let maxX = Int(framedRect.maxX), maxY = Int(framedRect.maxY)
        let x0 = max(minX, min(maxX - 1, Int(floor(framedRect.minX + target.minX * framedRect.width))))
        let y0 = max(minY, min(maxY - 1, Int(floor(framedRect.minY + target.minY * framedRect.height))))
        let x1 = max(x0 + 1, min(maxX, Int(ceil(framedRect.minX + target.maxX * framedRect.width))))
        let y1 = max(y0 + 1, min(maxY, Int(ceil(framedRect.minY + target.maxY * framedRect.height))))
        let regionW = x1 - x0
        let regionH = y1 - y0
        let covered = CGRect(
            x: (CGFloat(x0) - framedRect.minX) / framedRect.width,
            y: (CGFloat(y0) - framedRect.minY) / framedRect.height,
            width: CGFloat(regionW) / framedRect.width,
            height: CGFloat(regionH) / framedRect.height
        )

        var srcX = x0, srcY = y0, srcW = regionW, srcH = regionH
        if let geom = activeGeom {
            var ox: Int32 = 0, oy: Int32 = 0, ow: Int32 = 0, oh: Int32 = 0
            if let crop = key.edit.crop {
                crop.withUnsafeBufferPointer { cp in
                    pad_frame_source_bounds(Int32(frame.width), Int32(frame.height), cp.baseAddress,
                                            Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                            Int32(x0 - minX), Int32(y0 - minY), Int32(regionW), Int32(regionH),
                                            &ox, &oy, &ow, &oh)
                }
            } else {
                pad_frame_source_bounds(Int32(frame.width), Int32(frame.height), nil,
                                        Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                        Int32(x0 - minX), Int32(y0 - minY), Int32(regionW), Int32(regionH),
                                        &ox, &oy, &ow, &oh)
            }
            srcX = Int(ox); srcY = Int(oy); srcW = Int(ow); srcH = Int(oh)
        }

        let pixels = UInt64(frame.width) * UInt64(frame.height)
        func renderTile(_ rgb: Raster?, _ source: OpaquePointer?, _ srcTok: UInt64,
                        _ sceneWB: [Double]?) throws -> CGImage? {
            try Task.checkCancellation()
            if pad_zoom_is_cancelled(cancelToken) != 0 { throw CancellationError() }
            let (stockTok, film) = try obtainFilm(stock, edit: key.edit, sceneWB: sceneWB)
            let maxEdge = Darkroom.nativeTileEdge
            let dstW: Int
            let dstH: Int
            if max(srcW, srcH) > maxEdge {
                let ratio = Double(maxEdge) / Double(max(srcW, srcH))
                dstW = max(1, Int((Double(srcW) * ratio).rounded()))
                dstH = max(1, Int((Double(srcH) * ratio).rounded()))
            } else {
                dstW = srcW
                dstH = srcH
            }
            let (controls, filter) = try renderControls(stock: stock, process: film, edit: key.edit,
                                                        width: frame.width, height: frame.height)
            let activeScan = key.edit.activeScan
            let maybeTile: CGImage? = try withExtendedLifetime((rgb, film)) {
                try renderSurface(dstW, dstH, outputSpace: key.edit.outputSpaceInt) { pixels in
                    if let variant = film.variant {
                        if let activeScan {
                            let params = activeScan.params28()
                            return pad_variant_render_scan(variant, rgb?.data, source, Int32(frame.width), Int32(frame.height),
                                                           Int32(srcX), Int32(srcY), Int32(srcW), Int32(srcH),
                                                           Int32(dstW), Int32(dstH), controls, key.edit.finish.seed, filter,
                                                           key.edit.lightbox ? 1 : 0, params, cancelToken, pixels)
                        }
                        return pad_variant_render(variant, rgb?.data, source, Int32(frame.width), Int32(frame.height),
                                                  Int32(srcX), Int32(srcY), Int32(srcW), Int32(srcH),
                                                  Int32(dstW), Int32(dstH), controls, key.edit.finish.seed, filter,
                                                  key.edit.lightbox ? 1 : 0, cancelToken, pixels)
                    }
                    if let activeScan {
                        let params = activeScan.params28()
                        if activeScan.hasDetail {
                            return pad_cpu_render_subregion_scan(rgb?.data, source, Int32(frame.width), Int32(frame.height),
                                                                 Int32(srcX), Int32(srcY), Int32(srcW), Int32(srcH),
                                                                 Int32(dstW), Int32(dstH),
                                                                 film.pointer, controls, key.edit.finish.seed, filter,
                                                                 params, cancelToken, pixels)
                        }
                        return pad_gpu_render_subregion_scan(rgb?.data, source, Int32(frame.width), Int32(frame.height), srcTok,
                                                             Int32(srcX), Int32(srcY), Int32(srcW), Int32(srcH),
                                                             Int32(dstW), Int32(dstH),
                                                             film.pointer, stockTok, controls, key.edit.finish.seed, filter,
                                                             params, cancelToken, pixels)
                    }
                    return pad_gpu_render_subregion(rgb?.data, source, Int32(frame.width), Int32(frame.height), srcTok,
                                                    Int32(srcX), Int32(srcY), Int32(srcW), Int32(srcH),
                                                    Int32(dstW), Int32(dstH),
                                                    film.pointer, stockTok, controls, key.edit.finish.seed, filter,
                                                    cancelToken, pixels)
                }
            }
            guard let rawTile = maybeTile else { return nil }
            guard let geom = activeGeom else { return rawTile }
            if dstW == srcW && dstH == srcH {
                return try transformCGImage16(rawTile, tileOriginX: srcX, tileOriginY: srcY,
                                              srcW: frame.width, srcH: frame.height,
                                              crop: key.edit.crop, geometry: geom,
                                              regionX: x0 - minX, regionY: y0 - minY,
                                              regionW: regionW, regionH: regionH)
            }
            // Downscaled zoomed-out tile: map into proportionally scaled coordinate system.
            let scale = Double(dstW) / Double(srcW)
            let sFullW = max(1, Int((Double(frame.width) * scale).rounded()))
            let sFullH = max(1, Int((Double(frame.height) * scale).rounded()))
            let sOriginX = min(sFullW - 1, max(0, Int((Double(srcX) * scale).rounded())))
            let sOriginY = min(sFullH - 1, max(0, Int((Double(srcY) * scale).rounded())))
            let sRegX = max(0, Int((Double(x0 - minX) * scale).rounded()))
            let sRegY = max(0, Int((Double(y0 - minY) * scale).rounded()))
            let sRegW = max(1, Int((Double(regionW) * scale).rounded()))
            let sRegH = max(1, Int((Double(regionH) * scale).rounded()))
            return try transformCGImage16(rawTile, tileOriginX: sOriginX, tileOriginY: sOriginY,
                                          srcW: sFullW, srcH: sFullH,
                                          crop: key.edit.crop, geometry: geom,
                                          regionX: sRegX, regionY: sRegY,
                                          regionW: sRegW, regionH: sRegH)
        }

        if backend != .cpu || key.edit.activeScan?.hasDetail == true || key.edit.independentVariant != nil {
            // Do not retain an entire export behind a tiny CGImage crop.
            full = nil
            let tile: CGImage?
            if frame.raw && cached == nil && decoded?.0 != wkey &&
                (pixels * 12 > Self.nativeBudget || !Self.hasHeadroom(for: pixels * 23)) {
                // Share one sensor unpack across all padded tiles in this pass.
                decoded = nil
                pad_gpu_trim()
                tile = try Raster.withZoomRaw(frame.url, width: frame.width, height: frame.height,
                                              anchor: zoomAnchor, daylightGate: wkey.oneLight, cameraCurve: wkey.cameraCurve,
                                              highlightPack: wkey.highlightPackPath,
                                              highlightRecovery: wkey.highlightRecovery,
                                              rawNoiseMode: wkey.rawNoiseMode,
                                              rawBradford: wkey.rawBradford,
                                              lensShading: Double(wkey.lensShadingMilli) / 1000.0,
                                              cancelToken: cancelToken) { source, wb in
                    try renderTile(nil, source, 0, wb)
                }
            } else {
                let (rgb, tok, retained) = try obtainRaster(frame, wkey: wkey, cached: cached)
                tile = try renderTile(rgb, nil, retained ? tok : 0, frame.raw ? rgb.sceneWB : nil)
            }
            if let tile { return (covered, tile) }
            if key.edit.independentVariant != nil || backend == .metal || pixels > 20_000_000 {
                throw Failure("Could not render native detail.")
            }
        }

        let fullImage = try develop(frame, stock: stock, key: key, wkey: wkey, cached: cached)
        let cropRect = CGRect(x: x0 - minX, y: y0 - minY, width: regionW, height: regionH)
        guard let cropped = fullImage.cropping(to: cropRect) else { throw Failure("Could not crop the print.") }
        return (covered, cropped)
    }
}

// Serialize the memory-heavy work off the main actor. All five crops and the
// loupe share the developed surface. Panning changes geometry only.
actor Darkroom {
    static let shared = Darkroom()
    static let nativeTileEdge = 2880
    private let previewEdge: Int32 = 1440
    private var variation: (VirtualStock, Bool, String, String, Bool, Bool, String, Film)?
    private var independent: (String, Film)?
    private var films: [String: Film] = [:]
    private var workingCache: [WorkingKey: WorkingEntry] = [:]
    private var workingOrder: [WorkingKey] = []
    private var negative: (WorkingKey, Raster)?
    private var decisions: [MeterKey: Decision] = [:]
    private var prints: [PrintKey: CGImage] = [:]
    private var order: [PrintKey] = []
    private var small: (WorkingKey, Raster)?
    private let printer = NativePrinter()
    private var metal: (WorkingKey, MetalPreview)?
    private var labPreview: (WorkingKey, Raster, MetalPreview?)?
    private var scanPregamut: (PrintKey, Raster)?
    private let backend: PreviewBackend

    private let gallery: Bool
    init(backend: PreviewBackend = .automatic, gallery: Bool = false) {
        self.backend = backend
        self.gallery = gallery
    }

    func discard() async {
        await trimExpendable()
    }

    private func trimExpendable(keeping: PrintKey? = nil, keepingWorking: WorkingKey? = nil) async {
        if let keeping, let kept = prints[keeping] {
            prints = [keeping: kept]
            order = [keeping]
        } else {
            prints.removeAll()
            order.removeAll()
        }
        metal = nil
        labPreview = nil
        scanPregamut = nil
        small = nil
        if let keepingWorking, let kept = workingCache[keepingWorking] {
            workingCache = [keepingWorking: kept]
            workingOrder = [keepingWorking]
        } else {
            workingCache.removeAll()
            workingOrder.removeAll()
        }
        if negative?.0 != keepingWorking { negative = nil }
        variation = nil
        independent = nil
        films.removeAll()
        await printer.discard()
        malloc_zone_pressure_relief(nil, 0)
    }

    private func prepareForLargeDecode(keeping: PrintKey? = nil, keepingWorking: WorkingKey? = nil) async {
        await trimExpendable(keeping: keeping, keepingWorking: keepingWorking)
        if gallery {
            await Darkroom.shared.trimExpendable(keeping: keeping, keepingWorking: keepingWorking)
        } else {
            await ContactCache.shared.discard()
        }
        malloc_zone_pressure_relief(nil, 0)
    }

    func removeCached(_ frame: Frame) async {
        WorkingStore.remove(frame.id)
        workingCache = workingCache.filter { $0.key.id != frame.id }
        workingOrder.removeAll { $0.id == frame.id }
        if negative?.0.id == frame.id { negative = nil }
        if metal?.0.id == frame.id { metal = nil }
        if small?.0.id == frame.id { small = nil }
        if labPreview?.0.id == frame.id { labPreview = nil }
        if scanPregamut?.0.id == frame.id { scanPregamut = nil }
        prints = prints.filter { $0.key.id != frame.id }
        order.removeAll { $0.id == frame.id }
        decisions = decisions.filter { $0.key.frame != frame.id }
        await printer.remove(frame.id)
    }

    private func film(_ stock: Stock, _ draft: VirtualStock? = nil, oneLight: Bool = false, sceneWB: [Double]? = nil,
                      paper: String? = nil, asymDir: Bool = false, twoPopGrain: Bool = false,
                      acutanceMode: Int32 = 0, lensGlass: Int32 = 0, devProcess: Int32 = 0, sceneLight: Int32 = 0) throws -> Film {
        let ol = oneLight && stock.hasOneLightEnlarger
        let wb: [Double]? = (!oneLight && stock.usesLabTiming) ? sceneWB.flatMap { $0.count == 3 ? $0 : nil } : nil
        let wbKey = wb.map { String(format: "%.6f,%.6f,%.6f", $0[0], $0[1], $0[2]) } ?? ""
        let pcode = stock.overridePaper(paper)
        let pKey = pcode ?? ""
        let ad = asymDir && stock.supportsNegativeFidelity
        let tp = twoPopGrain && stock.supportsNegativeFidelity
        let fidTag = (ad || tp) ? "#f:\(ad ? 1 : 0)\(tp ? 1 : 0)" : ""
        let am: Int32 = !stock.isDigital ? acutanceMode : 0
        let lg: Int32 = !stock.isDigital ? lensGlass : 0
        let dp: Int32 = !stock.isDigital ? devProcess : 0
        let sl: Int32 = !stock.isDigital ? sceneLight : 0
        let optTag = (am != 0 || lg != 0 || dp != 0 || sl != 0) ? "#o:\(am),\(lg),\(dp),\(sl)" : ""
        if let draft {
            if let (last, lastOL, lastWB, lastP, lastAD, lastTP, lastOpt, film) = variation,
               last == draft, lastOL == ol, lastWB == wbKey, lastP == pKey, lastAD == ad, lastTP == tp, lastOpt == optTag { return film }
            // Drop any GPU bindings before a material address can be reused.
            metal = nil
            if let lp = labPreview { labPreview = (lp.0, lp.1, nil) }
            let parent = try film(stock, oneLight: ol, sceneWB: wb, paper: pcode, asymDir: ad, twoPopGrain: tp,
                                  acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            let result = try Film(stock, draft: draft, baseFilm: parent, oneLight: ol, sceneWB: wb, paper: pcode,
                                  asymDir: ad, twoPopGrain: tp,
                                  acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            variation = (draft, ol, wbKey, pKey, ad, tp, optTag, result)
            return result
        }
        let baseKey = (pcode.map { "\(stock.id)@p:\($0)" } ?? stock.id) + fidTag + optTag
        let key = ol ? baseKey + "#ol" : (wb != nil ? baseKey + "#t:" + wbKey : baseKey)
        if let result = films[key] { return result }
        if wb != nil {
            let timedKeys = films.keys.filter { $0.contains("#t:") }
            let maxTimed = gallery ? 1 : 8
            if timedKeys.count >= maxTimed {
                metal = nil
                if let lp = labPreview { labPreview = (lp.0, lp.1, nil) }
                for k in timedKeys { films.removeValue(forKey: k) }
            }
            let parent = try film(stock, oneLight: false, sceneWB: nil, paper: pcode, asymDir: ad, twoPopGrain: tp,
                                  acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            let result = try Film(stock, baseFilm: parent, oneLight: false, sceneWB: wb, paper: pcode,
                                  asymDir: ad, twoPopGrain: tp,
                                  acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            films[key] = result
            return result
        }
        let result = try Film(stock, oneLight: ol, sceneWB: nil, paper: pcode, asymDir: ad, twoPopGrain: tp,
                              acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
        films[key] = result
        return result
    }

    private func printFilm(_ stock: Stock, _ edit: Edit, sceneWB: [Double]?) throws -> Film {
        if let key = try edit.variantKey(stock) {
            // The optical tables are large. Keep just the active version.
            if let (last, result) = independent, key == last { return result }
            independent = nil
            let result = try Film(stock, variantID: edit.independentVariant)
            independent = (key, result)
            return result
        }
        return try film(stock, edit.virtual, oneLight: edit.oneLight == true, sceneWB: sceneWB, paper: edit.paper,
                        asymDir: edit.useAsymmetricDir, twoPopGrain: edit.useTwoPopGrain,
                        acutanceMode: edit.useChemicalAcutance ? 1 : 0,
                        lensGlass: edit.activeLensGlass?.rawInt ?? 0,
                        devProcess: edit.activeDevProcess?.rawInt ?? 0,
                        sceneLight: edit.activeSceneLight?.rawInt ?? 0)
    }
    @discardableResult
    private func cache(_ frame: Frame, _ original: Raster, key: WorkingKey,
                       persist: Bool = true, faces: [Double]? = nil) -> WorkingEntry {
        // Keep one decoded negative on larger iPads. Reusing the full RGB buffer
        // saves another demosaic when going from Develop to inspection or export.
        let budget = min(UInt64(480 << 20), ProcessInfo.processInfo.physicalMemory / 16)
        if !gallery && original.isNative && original.count * 12 <= budget {
            negative = (key, original)
        } else if negative?.0 == key {
            negative = nil
        }
        let working = original.scaled(Int(previewEdge))
        if persist {
            WorkingStore.save(working, frame: frame, key: key)
        }
        let entry = WorkingEntry(working)
        entry.faces = faces
        workingCache[key] = entry
        workingOrder.removeAll { $0 == key }
        workingOrder.append(key)
        let maxWorking = gallery ? 2 : 6
        while workingOrder.count > maxWorking {
            let oldest = workingOrder.removeFirst()
            workingCache.removeValue(forKey: oldest)
            if metal?.0 == oldest { metal = nil }
            if small?.0 == oldest { small = nil }
            if labPreview?.0 == oldest { labPreview = nil }
        }
        return entry
    }
    private func timingWB(_ frame: Frame, _ edit: Edit, _ stock: Stock, _ raster: Raster) -> [Double]? {
        (frame.raw && edit.oneLight != true && stock.usesLabTiming) ? raster.sceneWB : nil
    }
    private func workingKey(_ frame: Frame, _ edit: Edit) -> WorkingKey {
        let isTIFF = ["tif", "tiff"].contains(frame.url.pathExtension.lowercased())
        return WorkingKey(id: frame.id, wideTIFF: isTIFF && edit.wideTIFF == true,
                          oneLight: frame.raw && edit.daylightGate,
                          highlightRecovery: frame.raw && edit.useHighlightRecovery,
                          rawNoiseMode: frame.raw ? edit.rawNoiseMode : 0,
                          rawBradford: frame.raw && edit.useRawBradford,
                          lensShadingMilli: frame.raw ? Int((edit.lensShadingStrength * 1000).rounded()) : 0,
                          anchor: edit.inputAnchor(frame),
                          cameraCurve: edit.cameraExposure(frame).curve,
                          highlightVariant: frame.raw ? edit.highlightVariant : nil)
    }
    func workingMeta(_ frame: Frame, _ edit: Edit) async throws -> (Double, [Double]?) {
        let key = workingKey(frame, edit)
        if !key.oneLight, let anchor = key.anchor { return (anchor, nil) }
        let r = try await entry(frame, edit).1.raster
        return (r.anchor, r.sceneWB)
    }
    private func entry(_ frame: Frame, _ edit: Edit) async throws -> (WorkingKey, WorkingEntry) {
        if edit.oneLight == true && !frame.raw { throw Failure("One-light mode requires a RAW photograph.") }
        if edit.highlightVariant != nil && !frame.raw { throw Failure("15D highlight recovery requires a RAW photograph.") }
        let key = workingKey(frame, edit)
        if let existing = workingCache[key] {
            if workingOrder.last != key {
                workingOrder.removeAll { $0 == key }
                workingOrder.append(key)
            }
            return (key, existing)
        }
        if let (saved, faces) = WorkingStore.load(frame, key: key) {
            return (key, cache(frame, saved, key: key, persist: false, faces: faces))
        }
        if UInt64(frame.width) * UInt64(frame.height) > 20_000_000 {
            await prepareForLargeDecode(keepingWorking: key)
            if let existing = workingCache[key] { return (key, existing) }
            if let (saved, faces) = WorkingStore.load(frame, key: key) {
                return (key, cache(frame, saved, key: key, persist: false, faces: faces))
            }
        }
        let original = try Raster.read(frame.url, anchor: key.anchor, previewEdge: previewEdge,
                                       wideTIFF: key.wideTIFF, daylightGate: key.oneLight, cameraCurve: key.cameraCurve,
                                       highlightPack: key.highlightPackPath,
                                       highlightRecovery: key.highlightRecovery,
                                       rawNoiseMode: key.rawNoiseMode,
                                       rawBradford: key.rawBradford,
                                       lensShading: Double(key.lensShadingMilli) / 1000.0)
        return (key, cache(frame, original, key: key))
    }

    func importPhoto(_ url: URL, name: String? = nil) async throws -> Frame {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: Frame.root, withIntermediateDirectories: true)
        let fm = FileManager.default
        let staging = Frame.root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let file = "source." + url.pathExtension.lowercased()
        let target = staging.appendingPathComponent(file)
        let id = try Raster.copyAndDigest(from: url, to: target)
        if let frame = Frame.localFrame(id) ?? Catalog.shared.examples.first(where: { $0.id == id }) {
            return frame
        }
        let isRaw = Catalog.shared.raw.contains(target.pathExtension.lowercased())
        let fileSize = (try? fm.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
        if isRaw || fileSize > 30_000_000 {
            await prepareForLargeDecode()
        } else {
            await printer.discard()
        }
        let folder = Frame.root.appendingPathComponent(id)
        let profile = isRaw ? CameraExposure.profile(target) : CameraExposure()
        let freshImport = Edit.fresh(raw: isRaw)
        let original = try Raster.read(target, anchor: profile.anchor, previewEdge: previewEdge, cameraCurve: profile.curve,
                                       highlightRecovery: isRaw && freshImport.useHighlightRecovery,
                                       rawNoiseMode: isRaw ? freshImport.rawNoiseMode : 0,
                                       rawBradford: isRaw && freshImport.useRawBradford)
        let crop = isRaw ? Framing.cameraCrop(cameraMetadata(target)) : nil
        let frame = Frame(id: id, name: name ?? url.deletingPathExtension().lastPathComponent, file: file,
                          width: original.nativeWidth, height: original.nativeHeight, anchor: original.anchor,
                          example: false, initialCrop: crop, initialRawNoiseVersion: freshImport.rawNoiseVersion,
                          cameraEV: isRaw ? profile.legacyEV : nil,
                          cameraCurve: profile.curve)
        try JSONEncoder().encode(frame).write(to: staging.appendingPathComponent("frame.json"), options: .atomic)
        try fm.moveItem(at: staging, to: folder)
        cache(frame, original, key: workingKey(frame, freshImport))
        return frame
    }

    func resolve(_ frame: Frame, _ edit: Edit) async throws -> Decision {
        try Task.checkCancellation()
        if !edit.assisted || frame.stocks[edit.index].id == "natural" { return Decision() }
        if let frozen = edit.frozen { return frozen }
        let key = MeterKey(frame, edit)
        if let d = decisions[key] { return d }
        let (wkey, item) = try await entry(frame, edit)
        let rgb = item.raster
        let def = frame.stocks[edit.index]
        // Lab Tech meters the same parent emulsion for every version.
        // Apply the resolved offsets when the selected coating is printed.
        let stock = try film(def, oneLight: edit.oneLight == true, sceneWB: timingWB(frame, edit, def, rgb),
                             paper: edit.paper, asymDir: edit.useAsymmetricDir, twoPopGrain: edit.useTwoPopGrain,
                             devProcess: edit.activeDevProcess?.rawInt ?? 0,
                             sceneLight: edit.activeSceneLight?.rawInt ?? 0)
        if item.faces == nil && edit.subject == nil {
            let detected = rgb.faces()
            item.faces = detected
            WorkingStore.saveFaces(detected, key: wkey)
        }
        let scene: SceneHandle
        if let cachedScene = item.scenes[edit.subject] {
            scene = cachedScene
        } else {
            let boxes = edit.subject.map { $0 + [1] } ?? item.faces ?? []
            let count = edit.subject == nil ? boxes.count / 5 : -1
            let built = try SceneHandle(rgb, boxes: boxes, count: Int32(count))
            if item.scenes.count >= 6 { item.scenes.removeAll() }
            item.scenes[edit.subject] = built
            scene = built
        }
        let mask = Control.allCases.enumerated().reduce(0) {
            $0 | (edit.pins.contains($1.element) ? 1 << $1.offset : 0)
        }
        var result = [Double](repeating: 0, count: 8)
        var message = [CChar](repeating: 0, count: 256)
        try Task.checkCancellation()
        guard pad_meter_scene(stock.pointer, scene.pointer, edit.intent.rawValue,
                              Int32(mask), Control.allCases.map(edit.offset),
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
    func warmContactPrint(_ frame: Frame, _ edit: Edit) async throws -> CGImage? {
        let key = workingKey(frame, edit)
        guard workingCache[key] != nil else { return nil }
        return try await contactPrint(frame, edit)
    }

    // The contact sheet meters the same working negative as Develop. Use
    // smaller surfaces for display and never retain a full RAW in the gallery.
    func contactPrint(_ frame: Frame, _ edit: Edit) async throws -> CGImage {
        try Task.checkCancellation()
        var stock = frame.stocks[edit.index]
        stock.decision = try await resolve(frame, edit)
        let (_, item) = try await entry(frame, edit)
        let rgb = item.contactRaster ?? {
            let scaled = item.raster.scaled(720)
            item.contactRaster = scaled
            return scaled
        }()
        let process = try printFilm(stock, edit, sceneWB: timingWB(frame, edit, stock, item.raster))
        return try render(rgb, stock: stock, process: process, edit: edit,
                          metal: process.variant == nil ? MetalPreview(rgb) : nil, sourceEdge: max(frame.width,frame.height))
    }

    func labFrame(_ frame: Frame, _ edit: Edit) async throws -> (CGImage, StockProfile) {
        try Task.checkCancellation()
        guard edit.stockVariant == nil else { throw Failure("Stock Lab drafts require the released film.") }
        var stock = frame.stocks[edit.index]
        stock.decision = try await resolve(frame, edit)
        let (wkey, item) = try await entry(frame, edit)
        let rgb: Raster
        let gpu: MetalPreview?
        if let cached = labPreview, cached.0 == wkey {
            rgb = cached.1
            gpu = cached.2 ?? (backend != .cpu ? MetalPreview(rgb) : nil)
            if cached.2 == nil && gpu != nil { labPreview = (wkey, rgb, gpu) }
        } else {
            rgb = item.raster.scaled(680)
            gpu = backend != .cpu ? MetalPreview(rgb) : nil
            labPreview = (wkey, rgb, gpu)
        }
        let material = try film(stock, edit.virtual, oneLight: edit.oneLight == true, sceneWB: timingWB(frame, edit, stock, item.raster),
                                paper: edit.paper, asymDir: edit.useAsymmetricDir, twoPopGrain: edit.useTwoPopGrain,
                                acutanceMode: edit.useChemicalAcutance ? 1 : 0,
                                lensGlass: edit.activeLensGlass?.rawInt ?? 0,
                                devProcess: edit.activeDevProcess?.rawInt ?? 0,
                                sceneLight: edit.activeSceneLight?.rawInt ?? 0)
        guard let profile = material.profile else { throw Failure("Missing layer data.") }
        let result = try render(rgb, stock: stock, process: material, edit: edit, metal: gpu, sourceEdge: max(frame.width,frame.height))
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
        full.geometry = nil
        let image = try await develop(frame, full)
        return (image, frame.raw ? Framing.camera(cameraMetadata(frame.url)) : nil)
    }

    func cachedProof(_ frame: Frame, _ edit: Edit, resolution: Resolution = .proof) -> CGImage? {
        cached(PrintKey(frame, edit, resolution))
    }

    func develop(_ frame: Frame, _ edit: Edit, resolution: Resolution = .proof) async throws -> CGImage {
        try Task.checkCancellation()
        let key = PrintKey(frame, edit, resolution)
        if resolution == .interactive, let image = cached(PrintKey(frame, edit, .proof)) { return image }
        if let image = cached(key) { return image }
        var stock = frame.stocks[edit.index]
        stock.decision = try await resolve(frame, edit)
        let wkey = workingKey(frame, edit)
        if resolution == .native {
            if negative?.0 != wkey {
                negative = nil
                let hot = await printer.hasDecoded(wkey)
                if !hot && UInt64(frame.width) * UInt64(frame.height) > 20_000_000 {
                    await prepareForLargeDecode(keeping: nil, keepingWorking: wkey)
                }
            }
            let original = negative?.0 == wkey ? negative?.1 : nil
            return try await printer.develop(frame, stock: stock, key: key, wkey: wkey, cached: original)
        }
        let (_, item) = try await entry(frame, edit)
        let proof = item.raster
        let image: CGImage
        // Metal keeps the full proof sharp during a gesture. Promote the
        // last sample directly on release, without another development.
        if resolution == .proof, let sample = cached(PrintKey(frame, edit, .interactive)),
           CGSize(width: sample.width, height: sample.height) == Framing(edit.crop).pixels(CGSize(width: proof.w, height: proof.h), geometry: edit.geometry).size {
            image = sample
        } else {
            let process = try printFilm(stock, edit, sceneWB: timingWB(frame, edit, stock, proof))
            let gpu: MetalPreview?
            if process.variant == nil && backend != .cpu {
                if let active = metal, active.0 == wkey {
                    gpu = active.1
                } else if let created = MetalPreview(proof) {
                    metal = (wkey, created)
                    gpu = created
                } else {
                    gpu = nil
                }
            } else {
                gpu = nil
            }
            var rgb = proof
            if resolution == .interactive && gpu == nil {
                if let s = small, s.0 == wkey {
                    rgb = s.1
                } else {
                    let scaled = proof.scaled(640)
                    small = (wkey, scaled)
                    rgb = scaled
                }
            }
            image = try render(rgb, stock: stock, process: process, edit: edit,
                               metal: gpu, backend: backend, sourceEdge: max(frame.width,frame.height))
        }
        // Keep the five strip proofs and recent prints warm without bloating RAM.
        let limit = resolution == .interactive ? 2 : 8
        let peers = order.filter { $0.resolution == resolution }
        if peers.count >= limit, let oldest = peers.first {
            prints.removeValue(forKey: oldest)
            order.removeAll { $0 == oldest }
        }
        order.append(key)
        prints[key] = image
        return image
    }

    func trimNativeScratch() async {
        await printer.trimScratch()
    }

    func warmNative(_ frame: Frame, _ edit: Edit) async {
        let wkey = workingKey(frame, edit)
        let original = negative?.0 == wkey ? negative?.1 : nil
        await printer.warm(frame, wkey: wkey, cached: original)
    }

    func developRegion(_ frame: Frame, _ edit: Edit, visible: CGRect, cancelToken: UInt64 = 0) async throws -> (CGRect, CGImage) {
        try Task.checkCancellation()
        if pad_zoom_is_cancelled(cancelToken) != 0 { throw CancellationError() }
        var stock = frame.stocks[edit.index]
        stock.decision = try await resolve(frame, edit)
        try Task.checkCancellation()
        if pad_zoom_is_cancelled(cancelToken) != 0 { throw CancellationError() }
        let wkey = workingKey(frame, edit)
        let key = PrintKey(frame, edit, .native)
        let keep = PrintKey(frame, edit, .proof)
        let large = UInt64(frame.width) * UInt64(frame.height) > 20_000_000
        // Auto meters the entire negative once. Use the proof's result for
        // every tile, including when the editor moves to a different area.
        var zoomAnchor = wkey.anchor
        if frame.raw && zoomAnchor == nil {
            zoomAnchor = try await entry(frame, edit).1.raster.anchor
        }
        // Never hold two different full-size native RAW buffers simultaneously.
        if negative?.0 != wkey {
            negative = nil
            let hot = await printer.hasDecoded(wkey)
            try Task.checkCancellation()
            if !hot && large {
                await prepareForLargeDecode(keeping: keep, keepingWorking: wkey)
                try Task.checkCancellation()
            }
        }
        let original = negative?.0 == wkey ? negative?.1 : nil
        return try await printer.developRegion(frame, stock: stock, key: key, wkey: wkey,
                                               visible: visible, cached: original, backend: backend,
                                               zoomAnchor: zoomAnchor, cancelToken: cancelToken)
    }

    private func obtainScanPregamut(_ frame: Frame, _ edit: Edit) async throws -> Raster {
        try Task.checkCancellation()
        var base = edit
        base.scan = nil
        base.scans = [:]
        let key = PrintKey(frame, base, .interactive)
        if let cached = scanPregamut, cached.0 == key {
            return cached.1
        }
        var stock = frame.stocks[base.index]
        stock.decision = try await resolve(frame, base)
        let (_, item) = try await entry(frame, base)
        let src = item.raster.scaled(480)
        let process = try printFilm(stock, base, sceneWB: timingWB(frame, base, stock, item.raster))
        let (controls, filter) = try renderControls(stock: stock, process: process, edit: base,
                                                    width: src.w, height: src.h,
                                                    sourceEdge: max(frame.width, frame.height))
        let rawPre = Raster(src.w, src.h)
        let ok: Int32
        if let variant = process.variant {
            ok = pad_variant_render_pregamut(variant, src.data, Int32(src.w), Int32(src.h),
                                             controls, base.finish.seed, filter,
                                             base.lightbox ? 1 : 0, rawPre.data)
        } else {
            ok = pad_render_pregamut(process.pointer, src.data, Int32(src.w), Int32(src.h),
                                     controls, base.finish.seed, filter, rawPre.data)
        }
        guard ok == 1 else { throw Failure("Could not analyze the finished image.") }
        try Task.checkCancellation()
        let pregamut: Raster
        if let geom = base.geometry?.canonical {
            let rect = Framing(base.crop).pixels(CGSize(width: rawPre.w, height: rawPre.h), geometry: geom)
            let cw = max(1, Int(rect.width)), ch = max(1, Int(rect.height))
            let transformed = Raster(cw, ch)
            if let crop = base.crop {
                crop.withUnsafeBufferPointer { cp in
                    pad_frame_geometry_f32(rawPre.data, Int32(rawPre.w), Int32(rawPre.h), 0, 0,
                                           Int32(rawPre.w), Int32(rawPre.h), cp.baseAddress,
                                           Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                           0, 0, Int32(cw), Int32(ch), transformed.data)
                }
            } else {
                pad_frame_geometry_f32(rawPre.data, Int32(rawPre.w), Int32(rawPre.h), 0, 0,
                                       Int32(rawPre.w), Int32(rawPre.h), nil,
                                       Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                       0, 0, Int32(cw), Int32(ch), transformed.data)
            }
            pregamut = transformed
        } else if let crop = base.crop {
            let rect = Framing(crop).pixels(CGSize(width: rawPre.w, height: rawPre.h))
            let x0 = max(0, min(rawPre.w - 1, Int(rect.minX)))
            let y0 = max(0, min(rawPre.h - 1, Int(rect.minY)))
            let cw = max(1, min(rawPre.w - x0, Int(rect.width)))
            let ch = max(1, min(rawPre.h - y0, Int(rect.height)))
            let cropped = Raster(cw, ch)
            for row in 0..<ch {
                let srcPtr = rawPre.data.advanced(by: ((y0 + row) * rawPre.w + x0) * 3)
                let dstPtr = cropped.data.advanced(by: row * cw * 3)
                dstPtr.update(from: srcPtr, count: cw * 3)
            }
            pregamut = cropped
        } else {
            pregamut = rawPre
        }
        scanPregamut = (key, pregamut)
        return pregamut
    }

    func scanClippingStats(_ frame: Frame, _ edit: Edit, scan: ScanFinish?) async throws -> ScanClippingStats {
        let pregamut = try await obtainScanPregamut(frame, edit)
        try Task.checkCancellation()
        var out = [Float](repeating: 0, count: 10)
        let active = edit.supportsScan ? scan : nil
        let ok: Int32
        if let active, !active.isIdentity {
            let params = active.params28()
            ok = pad_scan_clipping_stats(pregamut.data, Int32(pregamut.count), params, &out)
        } else {
            ok = pad_scan_clipping_stats(pregamut.data, Int32(pregamut.count), nil, &out)
        }
        guard ok == 1 else { throw Failure("Could not measure clipping.") }
        return ScanClippingStats(
            input_low_pct: Double(out[0]),
            input_high_pct: Double(out[1]),
            output_low_pct: Double(out[2]),
            output_high_pct: Double(out[3]),
            r_low_pct: Double(out[4]),
            g_low_pct: Double(out[5]),
            b_low_pct: Double(out[6]),
            r_high_pct: Double(out[7]),
            g_high_pct: Double(out[8]),
            b_high_pct: Double(out[9])
        )
    }

    /// Computes read-only Histogram, Tone Curve input distribution, Waveform, RGB Parade,
    /// Vectorscope, and Shadow/Midtone/Highlight color casts for the active Scan proof.
    /// Never alters edits, Lab Tech state, or exported pixels.
    func scanScopes(frame: Frame, edit: Edit, decision: Decision? = nil,
                    scan: ScanFinish?, settled: Bool = false) async throws -> ScanScopesData {
        var evalEdit = edit
        if evalEdit.assisted, let decision {
            evalEdit.frozen = decision
        }
        let pregamut = try await obtainScanPregamut(frame, evalEdit)
        try Task.checkCancellation()

        let active = evalEdit.supportsScan ? scan.flatMap({ $0.isIdentity ? nil : $0 }) : nil
        let finalRaster = Raster(pregamut.w, pregamut.h)
        finalRaster.data.update(from: pregamut.data, count: pregamut.count * 3)
        let activeParams = active?.params28()
        if let params = activeParams {
            guard pad_scan_apply_linear(finalRaster.data, Int32(finalRaster.w), Int32(finalRaster.h), params, 1) == 1 else {
                throw Failure("Could not evaluate Finish scopes.")
            }
        } else if !evalEdit.parentStock.isDigital {
            let identParams = ScanFinish.identity.params28()
            guard pad_scan_apply_linear(finalRaster.data, Int32(finalRaster.w), Int32(finalRaster.h), identParams, 1) == 1 else {
                throw Failure("Could not evaluate Finish scopes.")
            }
        }
        try Task.checkCancellation()

        var clipOut = [Float](repeating: 0, count: 10)
        let clipOk: Int32
        if let params = activeParams {
            clipOk = pad_scan_clipping_stats(pregamut.data, Int32(pregamut.count), params, &clipOut)
        } else {
            clipOk = pad_scan_clipping_stats(pregamut.data, Int32(pregamut.count), nil, &clipOut)
        }
        guard clipOk == 1 else { throw Failure("Could not measure scope clipping.") }

        var clipping = ScanClippingStats(
            input_low_pct: Double(clipOut[0]),
            input_high_pct: Double(clipOut[1]),
            output_low_pct: Double(clipOut[2]),
            output_high_pct: Double(clipOut[3]),
            r_low_pct: Double(clipOut[4]),
            g_low_pct: Double(clipOut[5]),
            b_low_pct: Double(clipOut[6]),
            r_high_pct: Double(clipOut[7]),
            g_high_pct: Double(clipOut[8]),
            b_high_pct: Double(clipOut[9])
        )
        if active?.hasDetail == true {
            let epsLo: Float = 0.002
            let epsHi: Float = 0.998
            var outLo = 0, outHi = 0, rLo = 0, gLo = 0, bLo = 0, rHi = 0, gHi = 0, bHi = 0
            let n = finalRaster.count
            let ptr = finalRaster.data
            for i in 0..<n {
                let r = ptr[3 * i], g = ptr[3 * i + 1], b = ptr[3 * i + 2]
                let rl = r <= epsLo, gl = g <= epsLo, bl = b <= epsLo
                let rh = r >= epsHi, gh = g >= epsHi, bh = b >= epsHi
                if rl { rLo += 1 }; if gl { gLo += 1 }; if bl { bLo += 1 }
                if rh { rHi += 1 }; if gh { gHi += 1 }; if bh { bHi += 1 }
                if rl || gl || bl { outLo += 1 }
                if rh || gh || bh { outHi += 1 }
            }
            let inv = 100.0 / Double(max(1, n))
            clipping.output_low_pct = Double(outLo) * inv
            clipping.output_high_pct = Double(outHi) * inv
            clipping.r_low_pct = Double(rLo) * inv
            clipping.g_low_pct = Double(gLo) * inv
            clipping.b_low_pct = Double(bLo) * inv
            clipping.r_high_pct = Double(rHi) * inv
            clipping.g_high_pct = Double(gHi) * inv
            clipping.b_high_pct = Double(bHi) * inv
        }

        var histR = [Float](repeating: 0, count: 64)
        var histG = [Float](repeating: 0, count: 64)
        var histB = [Float](repeating: 0, count: 64)
        var histL = [Float](repeating: 0, count: 64)
        var histIn = [Float](repeating: 0, count: 64)
        var wfLuma = [Float](repeating: 0, count: 64 * 32)
        var wfR = [Float](repeating: 0, count: 64 * 32)
        var wfG = [Float](repeating: 0, count: 64 * 32)
        var wfB = [Float](repeating: 0, count: 64 * 32)
        var vecGrid = [Float](repeating: 0, count: 40 * 40)
        var zoneCasts = [Float](repeating: 0, count: 6)

        let scopesOk: Int32
        if let params = activeParams {
            scopesOk = pad_scan_scopes(finalRaster.data, pregamut.data,
                                       Int32(finalRaster.w), Int32(finalRaster.h), params,
                                       &histR, &histG, &histB, &histL, &histIn,
                                       &wfLuma, &wfR, &wfG, &wfB, &vecGrid, &zoneCasts)
        } else {
            scopesOk = pad_scan_scopes(finalRaster.data, pregamut.data,
                                       Int32(finalRaster.w), Int32(finalRaster.h), nil,
                                       &histR, &histG, &histB, &histL, &histIn,
                                       &wfLuma, &wfR, &wfG, &wfB, &vecGrid, &zoneCasts)
        }
        guard scopesOk == 1 else { throw Failure("Could not compute Finish scopes.") }

        return ScanScopesData(
            inputLabel: "Output · sRGB",
            scopeLabel: evalEdit.crop == nil ? "Frame" : "Crop",
            statusLabel: settled ? "Settled" : "Draft",
            bins: 64,
            histR: histR.map(Double.init),
            histG: histG.map(Double.init),
            histB: histB.map(Double.init),
            histLuma: histL.map(Double.init),
            histInput: histIn.map(Double.init),
            clipping: clipping,
            wfCols: 64,
            wfRows: 32,
            wfLuma: wfLuma.map(Double.init),
            wfR: wfR.map(Double.init),
            wfG: wfG.map(Double.init),
            wfB: wfB.map(Double.init),
            vecSize: 40,
            vecGrid: vecGrid.map(Double.init),
            shadowCast: (Double(zoneCasts[0]), Double(zoneCasts[1])),
            midtoneCast: (Double(zoneCasts[2]), Double(zoneCasts[3])),
            highlightCast: (Double(zoneCasts[4]), Double(zoneCasts[5]))
        )
    }

    /// Sample neutral area on cached pre-gamut developed buffer (cropped to active crop).
    /// Never mutates subject mark, Lab Tech state, or metering.
    func sampleNeutral(_ frame: Frame, _ edit: Edit, x: Double, y: Double, radius: Double = 0.025) async throws -> ScanNeutralSample {
        let pregamut = try await obtainScanPregamut(frame, edit)
        try Task.checkCancellation()
        var out = [Float](repeating: 0, count: 11)
        var status: Int32 = 0
        guard pad_scan_sample_neutral(pregamut.data, Int32(pregamut.w), Int32(pregamut.h),
                                      Float(x), Float(y), Float(radius), &out, &status) == 1 else {
            throw Failure("Could not sample neutral area.")
        }
        let box = CGRect(x: Double(out[7]), y: Double(out[8]), width: Double(out[9]), height: Double(out[10]))
        switch status {
        case 0:
            let limited = out[6] > 0.5
            let reason = limited ? "The color cast exceeds correction limits. Showing the maximum correction." : ""
            return ScanNeutralSample(
                ok: true,
                reason: reason,
                limited: limited,
                box: box,
                fullWarmth: Double(out[2]),
                fullTint: Double(out[3]),
                halfWarmth: Double(out[4]),
                halfTint: Double(out[5]),
                requestedWarmth: Double(out[0]),
                requestedTint: Double(out[1])
            )
        case 1:
            return ScanNeutralSample(ok: false, reason: "Sampled area is too small. Pick a larger neutral surface.", box: box)
        case 2:
            return ScanNeutralSample(ok: false, reason: "Sampled area contains non-finite pixels.", box: box)
        case 3:
            return ScanNeutralSample(ok: false, reason: "Sampled area is too dark for reliable neutral balance.", box: box)
        case 4:
            return ScanNeutralSample(ok: false, reason: "Sampled area is clipped near white. Pick a midtone neutral surface.", box: box)
        default:
            return ScanNeutralSample(ok: false, reason: "Could not sample neutral balance at this point.", box: box)
        }
    }

    /// Estimate conservative Original / Neutral / Warmer / Cooler proofs on explicit request.
    /// Reads the cached pre-gamut developed buffer; never mutates subject mark or Lab Tech.
    func suggestBalance(_ frame: Frame, _ edit: Edit) async throws -> ScanBalanceSuggestion {
        let pregamut = try await obtainScanPregamut(frame, edit)
        try Task.checkCancellation()
        var out = [Float](repeating: 0, count: 6)
        var withheldCode: Int32 = 0
        guard pad_scan_suggest_balance(pregamut.data, Int32(pregamut.w), Int32(pregamut.h),
                                       &out, &withheldCode) == 1 else {
            throw Failure("Could not suggest digital color balance.")
        }
        let withheld = withheldCode != 0
        let reason: String
        switch withheldCode {
        case 1:
            reason = "Insufficient neutral midtones (dominant colored light or sunset). Keeping original."
        case 2:
            reason = "Conflicting mixed illumination across regions. Use manual balance or Color by tone."
        case 3:
            reason = "Strong deliberate color light (sunset/neon). Keeping original selectable."
        default:
            reason = ""
        }
        let neutralW = Double(out[0])
        let neutralT = Double(out[1])
        let warmerW = Double(out[2])
        let coolerW = Double(out[3])
        let baseT = Double(out[4])
        let confidence = Double(out[5])
        let candidates = [
            ScanBalanceCandidate(id: "original", title: "Original", warmth: 0.0, tint: 0.0, available: true),
            ScanBalanceCandidate(id: "neutral", title: "Neutral", warmth: neutralW, tint: neutralT, available: !withheld),
            ScanBalanceCandidate(id: "warmer", title: "Warmer", warmth: warmerW, tint: baseT, available: true),
            ScanBalanceCandidate(id: "cooler", title: "Cooler", warmth: coolerW, tint: baseT, available: true),
        ]
        return ScanBalanceSuggestion(withheld: withheld, reason: reason, confidence: confidence, candidates: candidates)
    }

    /// Measure read-only scene lighting evidence (`Core/Scene.hpp`) + pre-scan neutral balance
    /// (`pad_scan_suggest_balance`) for one frame without mutating active edits or Lab Tech decisions.
    func measureLightEvidence(
        frame: Frame,
        edit: Edit,
        decision: Decision? = nil,
        isProtected: Bool = false,
        isIndividualOverride: Bool = false
    ) async throws -> FrameLightEvidence {
        try Task.checkCancellation()
        let (_, item) = try await entry(frame, edit)
        let rgb = item.raster
        try Task.checkCancellation()

        var sceneOut = [Double](repeating: 0, count: 11)
        let ok: Int32
        if let subject = edit.subject, subject.count == 4 {
            ok = subject.withUnsafeBufferPointer { ptr in
                pad_measure_scene_evidence(rgb.data, Int32(rgb.w), Int32(rgb.h), ptr.baseAddress, &sceneOut)
            }
        } else {
            ok = pad_measure_scene_evidence(rgb.data, Int32(rgb.w), Int32(rgb.h), nil, &sceneOut)
        }
        guard ok == 1 else { throw Failure("Could not measure scene lighting evidence.") }

        var suggestedWarmth = 0.0
        var suggestedTint = 0.0
        var suggestReliable = false
        if edit.supportsScan {
            var evalEdit = edit
            if evalEdit.assisted, let decision {
                evalEdit.frozen = decision
            }
            let suggestion = try await suggestBalance(frame, evalEdit)
            let neutral = suggestion.candidates.first { $0.id == "neutral" }
            suggestedWarmth = neutral?.warmth ?? 0.0
            suggestedTint = neutral?.tint ?? 0.0
            suggestReliable = !suggestion.withheld
        }

        let currentScan = edit.activeScan ?? .identity
        return FrameLightEvidence(
            frame_id: frame.id,
            title: frame.name,
            material: edit.scanMaterial,
            stock_id: edit.parentStock.id,
            stock_name: edit.stockName,
            output_id: edit.scanOutputID,
            output_label: edit.outputCaption,
            scene_warmth: sceneOut[0],
            scene_tint: sceneOut[1],
            confidence: sceneOut[2],
            support: sceneOut[3],
            spread: sceneOut[4],
            regional_disagreement: sceneOut[5],
            edge_disagreement: sceneOut[6],
            mixed: sceneOut[7] > 0.5,
            dark_fraction: sceneOut[8],
            highlight_fraction: sceneOut[9],
            ev_p50: sceneOut[10],
            suggested_warmth: suggestedWarmth,
            suggested_tint: suggestedTint,
            suggest_reliable: suggestReliable,
            current_warmth: currentScan.warmth,
            current_tint: currentScan.tint,
            intent: edit.intent.rawValue,
            locks: edit.pins.map(\.id).sorted(),
            is_protected: isProtected,
            is_virtual: edit.virtual != nil,
            is_individual_override: isIndividualOverride
        )
    }

    /// Renders all four negative outputs (Endura, Crystal Archive, Kodak 2383, Lab Scan M)
    /// from the exact same frozen working negative, exposure anchor, stock version,
    /// developed film, grain seed, crop, Lab Tech decision/totals, and locks without
    /// ever re-metering during preview.
    func renderNegativeOutputGrid(frame: Frame, edit: Edit, decision: Decision,
                                  compareMode: ScanOutputCompareMode,
                                  draftScan: ScanFinish) async throws -> [NegativeOutputTile] {
        try Task.checkCancellation()
        var stock = frame.stocks[edit.index]
        guard stock.paper else {
            throw Failure("Four-output comparison applies to color negatives.")
        }
        stock.decision = decision
        let defaultPaper = stock.defaultPaper ?? "endura"
        let activePaper = stock.effectivePaper(edit.paper) ?? defaultPaper
        let frozenPrintEV = edit.total(.paper, stock)
        let (wkey, item) = try await entry(frame, edit)
        let proof = item.raster
        let wb = timingWB(frame, edit, stock, proof)
        let sourceEdge = max(frame.width, frame.height)
        let normalizedDraft = draftScan.isIdentity ? nil : draftScan

        var tiles: [NegativeOutputTile] = []
        tiles.reserveCapacity(NegativeOutputCode.allCases.count)
        for code in NegativeOutputCode.allCases {
            try Task.checkCancellation()
            let isNative = code.rawValue == defaultPaper
            let isActive = code.rawValue == activePaper
            let outputKey = ScanSupport.outputKey(stockKey: edit.scanStockKey, outputID: code.rawValue)
            let saved = edit.scans[outputKey].flatMap { $0.isIdentity ? nil : $0 }
            let tileScan: ScanFinish?
            switch compareMode {
            case .same:
                tileScan = normalizedDraft
            case .saved:
                tileScan = isActive ? (normalizedDraft ?? saved) : saved
            }

            var candEdit = edit
            candEdit.paper = isNative ? nil : code.rawValue
            candEdit.frozen = edit.assisted ? decision : edit.frozen
            candEdit.scan = tileScan

            let key = PrintKey(frame, candEdit, .proof)
            let image: CGImage
            if let hit = cached(key) {
                image = hit
            } else {
                let process = try printFilm(stock, candEdit, sceneWB: wb)
                let gpu: MetalPreview?
                if process.variant == nil && backend != .cpu {
                    if let active = metal, active.0 == wkey {
                        gpu = active.1
                    } else if let created = MetalPreview(proof) {
                        metal = (wkey, created)
                        gpu = created
                    } else {
                        gpu = nil
                    }
                } else {
                    gpu = nil
                }
                image = try render(proof, stock: stock, process: process, edit: candEdit,
                                   metal: gpu, backend: backend, sourceEdge: sourceEdge)
                let limit = 8
                let peers = order.filter { $0.resolution == .proof }
                if peers.count >= limit, let oldest = peers.first {
                    prints.removeValue(forKey: oldest)
                    order.removeAll { $0 == oldest }
                }
                order.append(key)
                prints[key] = image
            }

            tiles.append(NegativeOutputTile(
                code: code,
                image: image,
                isNative: isNative,
                isActive: isActive,
                hasSavedFinish: saved != nil,
                appliedScan: tileScan,
                printEV: frozenPrintEV
            ))
        }
        return tiles
    }
}

struct NegativeOutputTile: Identifiable {
    let code: NegativeOutputCode
    let image: CGImage
    let isNative: Bool
    let isActive: Bool
    let hasSavedFinish: Bool
    let appliedScan: ScanFinish?
    let printEV: Double
    var id: String { code.rawValue }
}

enum ScanClippingOverlay {
    /// Returns a temporary 16-bit sRGB copy with clipped low (<= 131) painted blue and
    /// clipped high (>= 65404) painted coral-red. Never mutates the source image or exports.
    static func apply(to image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let size = w * h * 8
        guard let bytes = malloc(size) else { return nil }
        var owned = true
        defer { if owned { free(bytes) } }
        guard let ctx = CGContext(data: bytes, width: w, height: h,
                                  bitsPerComponent: 16, bytesPerRow: w * 8,
                                  space: Raster.srgb, bitmapInfo: Raster.info) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        pad_scan_clipping_overlay(bytes.assumingMemoryBound(to: UInt16.self), Int32(w * h))
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: size,
                                            releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) }) else {
            return nil
        }
        owned = false
        return CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64,
                       bytesPerRow: w * 8, space: Raster.srgb,
                       bitmapInfo: .init(rawValue: Raster.info), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

enum ScanTonalMaskOverlay {
    static func zoneCode(_ zone: String) -> Int32 {
        switch zone {
        case "shadows": return 1
        case "midtones": return 2
        case "highlights": return 3
        default: return 0
        }
    }

    /// Returns a temporary 16-bit sRGB display copy showing continuous tonal color weights
    /// (shadows=blue, midtones=green, highlights=amber) over grayscale.
    /// Never mutates cached proofs or exported pixels.
    static func apply(to image: CGImage, finish: ScanFinish, zone: String) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let size = w * h * 8
        guard let bytes = malloc(size) else { return nil }
        var owned = true
        defer { if owned { free(bytes) } }
        guard let ctx = CGContext(data: bytes, width: w, height: h,
                                  bitsPerComponent: 16, bytesPerRow: w * 8,
                                  space: Raster.srgb, bitmapInfo: Raster.info) else {
            return nil
        }
        ctx.interpolationQuality = .none
        ctx.setBlendMode(.copy)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        pad_scan_tonal_mask(bytes.assumingMemoryBound(to: UInt16.self), Int32(w * h),
                            Float(finish.shadow_end), Float(finish.highlight_start),
                            Float(finish.feather), zoneCode(zone))
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: size,
                                            releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) }) else {
            return nil
        }
        owned = false
        return CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64,
                       bytesPerRow: w * 8, space: Raster.srgb,
                       bitmapInfo: .init(rawValue: Raster.info), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
