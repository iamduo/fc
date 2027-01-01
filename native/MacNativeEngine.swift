import AppKit
import CoreGraphics
import CoreML
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

// MARK: - Catalog & Stock Metadata

private struct MacLabAxis: Codable {
    let label, unit: String
    let lo, hi, origin, step, gap: Double

    func limit(_ x: Double) -> Double {
        let rounded = ((x / step).rounded() * step * 1000).rounded() / 1000
        return min(hi, max(lo, rounded))
    }
}

private struct MacLabProfile: Codable {
    let sensitivity, dyes, curves: [[Double]]
    let base: [Double]
    let interaction: Double
}

struct MacStock: Decodable {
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
    fileprivate let axes: [String: MacLabAxis]?
    fileprivate let baseline: MacLabProfile?
    let areaModel, areaFast, areaRevision: String?
    let grainModel, grainFast, grainRevision: String?
    let highlightModel, highlightFast, highlightRevision: String?
    let fidelityModel, fidelityFast, fidelityRevision: String?
    let grainScale: Double?

    var parent: String { id == "ektachrome100" ? "reversal" : id }
    var paper: Bool { family == "Negative" }
    var isBW: Bool { family == "B&W" }
    var hasPaper: Bool { paper || isBW }
    var slide: Bool { family == "Reversal" }
    var instant: Bool { family == "Instant" }
    var isDigital: Bool { id == "neutral" || id == "natural" }
    var isCustom: Bool { grainModel == nil && !isDigital }
    var hasOneLightEnlarger: Bool { tungsten == true || id == "cinestill800t" }
    var usesLabTiming: Bool { tungsten == true || id == "cinestill800t" }
    var supportsNegativeFidelity: Bool { paper && (fidelityModel != nil || highlightModel != nil) }
    var supportsHighlightRecovery: Bool { supportsNegativeFidelity }

    func overridePaper(_ selected: String?) -> String? {
        guard paper, let code = selected, code != (defaultPaper ?? "endura"),
              MacCatalog.shared.paperModels[code] != nil else { return nil }
        return code
    }
    func effectivePaper(_ selected: String?) -> String? {
        guard paper else { return nil }
        return overridePaper(selected) ?? defaultPaper ?? "endura"
    }
}

struct MacCatalog: Decodable {
    let stocks: [MacStock]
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

    static let folder: URL = {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["FC_MATERIALS"], !env.isEmpty {
            candidates.append(URL(fileURLWithPath: env, isDirectory: true))
        }
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("Materials", isDirectory: true))
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Materials", isDirectory: true))
        if let exec = Bundle.main.executableURL {
            let dir = exec.deletingLastPathComponent()
            candidates.append(dir.appendingPathComponent("Materials", isDirectory: true))
            candidates.append(dir.appendingPathComponent("ipad/Materials", isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent(".work/ipad/Materials", isDirectory: true))
        candidates.append(root.appendingPathComponent(".work/ipad/Materials", isDirectory: true))
        for dir in candidates {
            if fm.fileExists(atPath: dir.appendingPathComponent("catalog.json").path) {
                return dir
            }
        }
        return candidates.first ?? cwd.appendingPathComponent(".work/ipad/Materials", isDirectory: true)
    }()

    static let shared: MacCatalog = {
        let url = folder.appendingPathComponent("catalog.json")
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(MacCatalog.self, from: data)
        } catch {
            fatalError("Missing or unreadable film catalog at \(url.path): \(error)")
        }
    }()

    private static let byID: [String: MacStock] = {
        Dictionary(uniqueKeysWithValues: shared.stocks.map { ($0.id, $0) })
    }()

    static let allVariants: [StockVariant] = {
        shared.stocks.flatMap { $0.variants ?? [] }
    }()

    func stock(id: String) -> MacStock? { Self.byID[id] }
    func isRaw(_ url: URL) -> Bool { raw.contains(url.pathExtension.lowercased()) }
}

private let replayCompatibility: [String: String] = [
    "2f24cc18a9a41275bcab785c4c9a8dec14b45cebed5b66e697ded0a3775bdeec": "63f67cc2aef5248e8701a516a39d29b3a5df2051f9617d6a968a8c8593a86622",
    "0fe91f2efb522bbcf4bf29621388a33499354909a7bbab2f41b3bb8e9495d5b7": "8ed6107ec9a308ea7dc00d86dda57b49064fe73b9a4a39e031d0226f11bbcef1",
    "b75b3e82b4515c976ad6a569d048b0eeb767bf25ad361d4b11f2b61b4bc80566": "e76ac7a0ecd93fcfe1733b8cf3a766633177babe35652cda63b6255053b9974c",
    "bf8118b415d8cc8cf0be5318514041425679e39a0b0b23883c816763ea5f2592": "39512040b571e846d7cad7e94ad90bed561db547fdcc99b0162ead601e2a4baf",
    "a72323b5c393d323d1f0aedcaa9634fdd92654615b0c060bac2dedd17233ec04": "98a2fd5bed5072c902e82f83b539ef50a0731c231f57a432e7cac8103e2d7640",
    "f8e42a1570c91924e8e8829186261a21a1eb6608ce0f61559b79e5298919a541": "311a7cb5d555a860347f144f14a9f99f2cab9282553d6be8f565e6b6261e742e",
    "ae9efaafb294d85e8afd8fbb6f0dd24154c41ba484421bc1cca0dcae88af4fbe": "83a1c5e35bbc49854505c68e69bc06f8ed9dee298b63b923bd56943e8966d2b",
    "3e8528bcc1e3f83c2daeafd4ebadd93a861e233d9be5bab56123149e4015da7d": "4f5cc8b79d469014f63c566eecefb3f9159d270c82d9d5a225a50226585c2dad",
]

private func sha256Hex(_ string: String) -> String {
    SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
}

private func sha256File(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    while try autoreleasepool(invoking: {
        guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
        hash.update(data: chunk)
        return true
    }) {}
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

private func canonicalWB(_ wb: [Double]?) -> [Double]? {
    guard let wb, wb.count == 3, wb.allSatisfy({ $0.isFinite && $0 >= 0.05 && $0 <= 10.0 }) else { return nil }
    return wb.map { ($0 * 1_000_000).rounded() / 1_000_000 }
}

private struct MacCameraExposure: Equatable {
    var legacyEV: Double = 0
    var curve: [Double]?
    var anchor: Double { curve == nil ? legacyEV : 0 }

    static func profile(_ url: URL, version: Int) -> MacCameraExposure {
        let ext = url.pathExtension.lowercased()
        let cat = MacCatalog.shared
        guard ext == "dng" || cat.cameraProfiles.keys.contains(where: { $0.hasPrefix(ext + "/") }) else {
            return MacCameraExposure()
        }
        var camera = [CChar](repeating: 0, count: 130)
        var dngEV = 0.0
        guard pad_camera_metadata(url.path, &camera, Int32(camera.count), &dngEV) == 1 else {
            return MacCameraExposure()
        }
        let key = ext + "/" + String(cString: camera).lowercased()
        if ext == "dng" {
            let total = (cat.cameraProfiles[key] ?? 0) + dngEV
            return MacCameraExposure(legacyEV: total.isFinite && abs(total) <= 8 ? total : 0, curve: nil)
        }
        let curve = version >= RAWExposure.currentProfileVersion ? cat.cameraCurves[key] : nil
        return MacCameraExposure(legacyEV: cat.cameraProfiles[key] ?? 0, curve: curve)
    }
}

private extension VirtualStock {
    var macControls: [Double] {
        let fields = ["peak", "width", "shift", "contrast", "maximum", "dye", "spread", "strength"]
        var result: [Double] = []
        result.reserveCapacity(25)
        for channel in ["r", "g", "b"] {
            for key in fields { result.append(changes[channel + "." + key, default: 0]) }
        }
        result.append(changes["interaction", default: 0])
        return result
    }

    func macValid(for stock: MacStock) -> Bool {
        let cat = MacCatalog.shared
        guard let axes = stock.axes, parent == stock.parent, renderer == stock.model,
              revision == stock.revision,
              transform == cat.transform || cat.compatible.contains(transform) else { return false }
        return changes.allSatisfy { key, value in
            guard let axis = axes[key], value.isFinite else { return false }
            return (axis.lo...axis.hi).contains(value)
        }
    }
}

// MARK: - Linear Raster & Metal Surface Wrappers

private final class MacRaster {
    let w, h: Int
    let nativeWidth, nativeHeight: Int
    let data: UnsafeMutablePointer<Float>
    let anchor: Double
    let sceneWB: [Double]?
    private let rawAllocation: Bool

    var count: Int { w * h }
    var isNative: Bool { w == nativeWidth && h == nativeHeight }

    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bitmapInfo = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue

    init(_ w: Int, _ h: Int, anchor: Double = 0, raw: UnsafeMutablePointer<Float>? = nil,
         nativeSize: (Int, Int)? = nil, sceneWB: [Double]? = nil) {
        self.w = w
        self.h = h
        self.nativeWidth = nativeSize?.0 ?? w
        self.nativeHeight = nativeSize?.1 ?? h
        self.anchor = anchor
        self.sceneWB = sceneWB
        self.rawAllocation = raw != nil
        self.data = raw ?? .allocate(capacity: max(1, w * h * 3))
    }

    deinit {
        if rawAllocation { pad_release(data) } else { data.deallocate() }
    }

    static func read(_ url: URL, anchor: Double? = nil, previewEdge: Int32 = 0,
                     wideTIFF: Bool = true, daylightGate: Bool = false,
                     cameraCurve: [Double]? = nil, highlightPack: String? = nil,
                     highlightRecovery: Bool = false, rawNoiseMode: Int = 0,
                     rawBradford: Bool = false, lensShading: Double = 0.0) throws -> MacRaster {
        let ext = url.pathExtension.lowercased()
        if MacCatalog.shared.raw.contains(ext) {
            var pixels: UnsafeMutablePointer<Float>?
            var w: Int32 = 0, h: Int32 = 0, nw: Int32 = 0, nh: Int32 = 0
            var meter = anchor ?? .nan
            var wb: [Double] = [.nan, .nan, .nan]
            let status = pad_raw_timed_color(
                url.path, previewEdge, daylightGate ? 1 : 0, highlightRecovery ? 1 : 0, Int32(rawNoiseMode),
                rawBradford ? 1 : 0, Float(lensShading),
                &pixels, &w, &h, &nw, &nh, &meter, &wb,
                cameraCurve, Int32(cameraCurve?.count ?? 0), highlightPack
            )
            guard status == 0, let pixels else {
                let reason = pad_raw_error(status).map { String(cString: $0) } ?? "Unknown decoder error"
                throw Problem("Could not develop the RAW. \(reason)")
            }
            let ratio = wb.allSatisfy(\.isFinite) ? canonicalWB(wb) : nil
            return MacRaster(Int(w), Int(h), anchor: meter, raw: pixels,
                             nativeSize: (Int(nw), Int(nh)), sceneWB: ratio)
        }
        if highlightPack != nil { throw Problem("15D highlight recovery requires a RAW photograph.") }
        if wideTIFF && (ext == "tif" || ext == "tiff") {
            var pixels: UnsafeMutablePointer<Float>?
            var w: Int32 = 0, h: Int32 = 0, nw: Int32 = 0, nh: Int32 = 0
            var peak = 0.0
            let status = fc_tiff(url.path, previewEdge, &pixels, &w, &h, &nw, &nh, &peak)
            guard status == 0, let pixels else {
                switch status {
                case 2: throw Problem("Choose a TIFF up to 200 MP.")
                case 3: throw Problem("There isn’t enough memory to decode this TIFF.")
                default: throw Problem("Could not decode the TIFF at full precision.")
                }
            }
            return MacRaster(Int(w), Int(h), raw: pixels, nativeSize: (Int(nw), Int(nh)))
        }
        return try autoreleasepool {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0 else {
                throw Problem("Could not read this file. Choose a supported photograph or camera RAW.")
            }
            let maxPixels = 200_000_000
            guard width <= maxPixels / height else {
                throw Problem("This image exceeds the 200 MP limit.")
            }
            let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            let sideways = orientation >= 5 && orientation <= 8
            let nativeW = sideways ? height : width
            let nativeH = sideways ? width : height
            let pixels = UInt64(width) * UInt64(height)
            let compact = previewEdge > 0 && pixels > 40_000_000
            let targetMax = compact ? min(Int(previewEdge), max(width, height)) : max(width, height)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: targetMax,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceShouldAllowFloat: true,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
                  image.width > 0, image.height > 0,
                  let ctx = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 16, bytesPerRow: image.width * 8, space: Self.srgb,
                                      bitmapInfo: Self.bitmapInfo),
                  let bytes = ctx.data else {
                throw Problem("Could not decode this photograph.")
            }
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(rect)
            ctx.draw(image, in: rect)
            let raster = MacRaster(image.width, image.height, nativeSize: compact ? (nativeW, nativeH) : nil)
            pad_sdr(bytes.assumingMemoryBound(to: UInt16.self), Int32(raster.count), raster.data)
            return raster
        }
    }

    func scaled(_ edge: Int) -> MacRaster {
        let ratio = Double(edge) / Double(max(w, h))
        if ratio >= 1 { return self }
        let dstW = max(1, Int((Double(w) * ratio).rounded(.toNearestOrEven)))
        let dstH = max(1, Int((Double(h) * ratio).rounded(.toNearestOrEven)))
        let small = MacRaster(dstW, dstH, anchor: anchor, nativeSize: (nativeWidth, nativeHeight), sceneWB: sceneWB)
        pad_scale(data, Int32(w), Int32(h), small.data, Int32(dstW), Int32(dstH))
        return small
    }

    func faces() -> [Double] {
        if ProcessInfo.processInfo.environment["FC_DETECTOR"] == "none" { return [] }
        let proxy = scaled(720)
        guard min(proxy.w, proxy.h) >= 32 else { return [] }
        var bytes = Data(count: proxy.count * 3)
        let ok = bytes.withUnsafeMutableBytes { p in
            pad_face_input(proxy.data, Int32(proxy.count), p.bindMemory(to: UInt8.self).baseAddress)
        }
        guard ok == 1,
              let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: proxy.w, height: proxy.h, bitsPerComponent: 8, bitsPerPixel: 24,
                                  bytesPerRow: 3 * proxy.w, space: Self.srgb, bitmapInfo: [],
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return []
        }
        let request = VNDetectFaceRectanglesRequest()
        if let cpu = MLComputeDevice.allComputeDevices.first(where: {
            if case .cpu = $0 { return true }
            return false
        }) {
            request.setComputeDevice(cpu, for: .main)
        }
        do { try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request]) }
        catch { return [] }
        let boxes = (request.results ?? []).map { obs -> [Double] in
            let b = obs.boundingBox.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return [b.minX, 1 - b.maxY, b.width, b.height, Double(obs.confidence)]
        }.filter { $0[4] >= 0.65 && $0[2] > 0 && $0[3] > 0 }
        return boxes.sorted { ($0[4] * sqrt($0[2] * $0[3])) > ($1[4] * sqrt($1[2] * $1[3])) }.flatMap { $0 }
    }

    func cropped(crop: [Double]?, geometry: CropGeometry?) -> MacRaster {
        if let geom = geometry?.canonical {
            let rect = Framing(crop).pixels(CGSize(width: w, height: h), geometry: geom)
            let rw = max(1, Int(rect.width)), rh = max(1, Int(rect.height))
            let out = MacRaster(rw, rh, anchor: anchor, nativeSize: (rw, rh), sceneWB: sceneWB)
            if let crop {
                crop.withUnsafeBufferPointer { cp in
                    pad_frame_geometry_f32(data, Int32(w), Int32(h), 0, 0, Int32(w), Int32(h),
                                           cp.baseAddress, Int32(geom.rotate),
                                           geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                           0, 0, Int32(rw), Int32(rh), out.data)
                }
            } else {
                pad_frame_geometry_f32(data, Int32(w), Int32(h), 0, 0, Int32(w), Int32(h),
                                       nil, Int32(geom.rotate),
                                       geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                       0, 0, Int32(rw), Int32(rh), out.data)
            }
            return out
        }
        guard let crop else { return self }
        let rect = Framing(crop).pixels(CGSize(width: w, height: h))
        let x0 = max(0, min(w - 1, Int(rect.minX)))
        let y0 = max(0, min(h - 1, Int(rect.minY)))
        let cw = max(1, min(w - x0, Int(rect.width)))
        let ch = max(1, min(h - y0, Int(rect.height)))
        if x0 == 0 && y0 == 0 && cw == w && ch == h { return self }
        let out = MacRaster(cw, ch, anchor: anchor, nativeSize: (cw, ch), sceneWB: sceneWB)
        for row in 0..<ch {
            out.data.advanced(by: row * cw * 3)
                .update(from: data.advanced(by: ((y0 + row) * w + x0) * 3), count: cw * 3)
        }
        return out
    }

    func encodeRGBA16(outputSpace: Int32 = 0) -> Data {
        var out = Data(count: count * 8)
        out.withUnsafeMutableBytes { buf in
            pad_encode_space(data, Int32(count), outputSpace, buf.bindMemory(to: UInt16.self).baseAddress!)
        }
        return out
    }
}

private final class MacSceneHandle {
    let pointer: UnsafeMutableRawPointer
    init(_ rgb: MacRaster, boxes: [Double], count: Int32) throws {
        guard let p = pad_scene_create(rgb.data, Int32(rgb.w), Int32(rgb.h), boxes, count) else {
            throw Problem("Could not analyze the photograph.")
        }
        pointer = p
    }
    deinit { pad_scene_close(pointer) }
}

private final class MacFilm {
    let pointer: UnsafeMutableRawPointer?
    let variant: OpaquePointer?
    let profile: MacLabProfile?

    init(_ stock: MacStock, draft: VirtualStock? = nil, baseFilm: MacFilm? = nil,
         oneLight: Bool = false, sceneWB: [Double]? = nil, paper: String? = nil,
         variantID: String? = nil, asymDir: Bool = false, twoPopGrain: Bool = false,
         acutanceMode: Int32 = 0, lensGlass: Int32 = 0, devProcess: Int32 = 0, sceneLight: Int32 = 0) throws {
        if let variantID {
            guard stock.slide, draft == nil,
                  let ver = stock.variants?.first(where: { $0.id == variantID }) else {
                throw Problem("Incompatible film version.")
            }
            let file = MacCatalog.folder.appendingPathComponent(ver.id + ".fcv")
            guard let p = pad_variant_open(file.path) else {
                throw Problem("Could not load \(ver.name).")
            }
            variant = p
            pointer = nil
            profile = nil
            return
        }
        variant = nil
        let pcode = stock.overridePaper(paper)
        let url = MacCatalog.folder.appendingPathComponent(stock.id + ".fcp")
        let useAsym: Int32 = (asymDir && stock.supportsNegativeFidelity) ? 1 : 0
        let useTwoPop: Int32 = (twoPopGrain && stock.supportsNegativeFidelity) ? 1 : 0
        if let draft {
            guard draft.macValid(for: stock), let base = stock.baseline else {
                throw Problem("Incompatible Stock Lab profile.")
            }
            var data = [Double](repeating: 0, count: 777)
            let parent = try baseFilm ?? MacFilm(stock, oneLight: oneLight, sceneWB: sceneWB, paper: pcode,
                                                 asymDir: asymDir, twoPopGrain: twoPopGrain,
                                                 acutanceMode: acutanceMode, lensGlass: lensGlass,
                                                 devProcess: devProcess, sceneLight: sceneLight)
            guard let ptr = pad_draft_from(parent.pointer, url.path, draft.macControls, &data) else {
                throw Problem("Could not develop the stock variation.")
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
            profile = MacLabProfile(
                sensitivity: rows(0, 81),
                dyes: rows(243, 81),
                curves: rows(486, 97),
                base: base.base,
                interaction: base.interaction + (draft.changes["interaction"] ?? 0)
            )
            return
        }
        profile = stock.baseline
        if !oneLight && stock.usesLabTiming, let wb = sceneWB, wb.count == 3 {
            let loaded = baseFilm.flatMap { pad_stock_timed_from($0.pointer, wb) }
                ?? pad_stock_timed_paper_fidelity(url.path, pcode, wb, useAsym, useTwoPop)
            guard let p = loaded else { throw Problem("Could not load \(stock.name).") }
            if acutanceMode != 0 || lensGlass != 0 || devProcess != 0 || sceneLight != 0 {
                guard pad_stock_set_optical_lab(p, url.path, acutanceMode, lensGlass, devProcess, sceneLight) == 1 else {
                    pad_close(p)
                    throw Problem("Could not configure Optical Lab for \(stock.name).")
                }
            }
            pointer = p
        } else {
            guard let p = pad_stock_paper_fidelity(url.path, pcode, (oneLight && stock.hasOneLightEnlarger) ? 1 : 0,
                                                   useAsym, useTwoPop) else {
                throw Problem("Could not load \(stock.name).")
            }
            if acutanceMode != 0 || lensGlass != 0 || devProcess != 0 || sceneLight != 0 {
                guard pad_stock_set_optical_lab(p, url.path, acutanceMode, lensGlass, devProcess, sceneLight) == 1 else {
                    pad_close(p)
                    throw Problem("Could not configure Optical Lab for \(stock.name).")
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

private final class MacMetalPreview {
    private let pointer: UnsafeMutableRawPointer
    let w, h: Int

    init?(_ raster: MacRaster) {
        if ProcessInfo.processInfo.environment["FC_METAL"] == "0" { return nil }
        guard let ptr = pad_gpu_create(raster.data, Int32(raster.w), Int32(raster.h)) else { return nil }
        pointer = ptr
        w = raster.w
        h = raster.h
    }

    deinit { pad_gpu_close(pointer) }

    func renderRGBA16(_ film: MacFilm, controls: [Double], seed: UInt32, filter: Int32, scan: ScanFinish?) -> Data? {
        guard let stockPtr = film.pointer else { return nil }
        var bytes: UnsafePointer<UInt16>?
        let surface: UnsafeMutableRawPointer?
        if let scan, !scan.isIdentity {
            guard !scan.hasDetail else { return nil }
            let params = scan.params28()
            surface = pad_gpu_render_scan(pointer, stockPtr, controls, seed, filter, params, &bytes)
        } else {
            surface = pad_gpu_render(pointer, stockPtr, controls, seed, filter, &bytes)
        }
        guard let surface, let bytes else { return nil }
        defer { pad_gpu_release(surface) }
        return Data(bytes: bytes, count: w * h * 8)
    }
}

private struct MacRGBA16 {
    var w: Int
    var h: Int
    var data: Data
    var outputSpace: Int32 = 0

    func cgImage(interpolate: Bool = true) throws -> CGImage {
        let cs = OutputColorSpace.cgColorSpace(for: outputSpace)
        guard w > 0, h > 0, data.count == w * h * 8,
              let provider = CGDataProvider(data: data as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64,
                                bytesPerRow: w * 8, space: cs,
                                bitmapInfo: CGBitmapInfo(rawValue: MacRaster.bitmapInfo),
                                provider: provider, decode: nil, shouldInterpolate: interpolate,
                                intent: .relativeColorimetric) else {
            throw Problem("Could not prepare display image.")
        }
        return img
    }

    func pngData() throws -> Data {
        let img = try cgImage()
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            throw Problem("Could not encode PNG preview.")
        }
        CGImageDestinationAddImage(dst, img, nil)
        guard CGImageDestinationFinalize(dst) else {
            throw Problem("Could not finalize PNG preview.")
        }
        return out as Data
    }

    func cropped(crop: [Double]?, geometry: CropGeometry?) -> MacRGBA16 {
        if let geom = geometry?.canonical {
            let rect = Framing(crop).pixels(CGSize(width: w, height: h), geometry: geom)
            let rw = max(1, Int(rect.width)), rh = max(1, Int(rect.height))
            var out = Data(count: rw * rh * 8)
            data.withUnsafeBytes { srcBuf in
                out.withUnsafeMutableBytes { dstBuf in
                    let src = srcBuf.bindMemory(to: UInt16.self).baseAddress!
                    let dst = dstBuf.bindMemory(to: UInt16.self).baseAddress!
                    if let crop {
                        crop.withUnsafeBufferPointer { cp in
                            pad_frame_geometry_u16(src, Int32(w), Int32(h), 0, 0, Int32(w), Int32(h),
                                                   cp.baseAddress, Int32(geom.rotate),
                                                   geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                                   0, 0, Int32(rw), Int32(rh), dst)
                        }
                    } else {
                        pad_frame_geometry_u16(src, Int32(w), Int32(h), 0, 0, Int32(w), Int32(h),
                                               nil, Int32(geom.rotate),
                                               geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                               0, 0, Int32(rw), Int32(rh), dst)
                    }
                }
            }
            return MacRGBA16(w: rw, h: rh, data: out, outputSpace: outputSpace)
        }
        guard let crop else { return self }
        let rect = Framing(crop).pixels(CGSize(width: w, height: h))
        let x0 = max(0, min(w - 1, Int(rect.minX)))
        let y0 = max(0, min(h - 1, Int(rect.minY)))
        let cw = max(1, min(w - x0, Int(rect.width)))
        let ch = max(1, min(h - y0, Int(rect.height)))
        if x0 == 0 && y0 == 0 && cw == w && ch == h { return self }
        var out = Data(count: cw * ch * 8)
        let rowBytes = cw * 8
        data.withUnsafeBytes { srcBuf in
            out.withUnsafeMutableBytes { dstBuf in
                let srcBase = srcBuf.baseAddress!
                let dstBase = dstBuf.baseAddress!
                for row in 0..<ch {
                    memcpy(dstBase.advanced(by: row * rowBytes),
                           srcBase.advanced(by: ((y0 + row) * w + x0) * 8),
                           rowBytes)
                }
            }
        }
        return MacRGBA16(w: cw, h: ch, data: out, outputSpace: outputSpace)
    }

    func resized(maxEdge: Int) -> MacRGBA16 {
        guard maxEdge > 0, max(w, h) > maxEdge else { return self }
        let ratio = Double(maxEdge) / Double(max(w, h))
        let dw = max(1, Int((Double(w) * ratio).rounded(.toNearestOrEven)))
        let dh = max(1, Int((Double(h) * ratio).rounded(.toNearestOrEven)))
        let cs = OutputColorSpace.cgColorSpace(for: outputSpace)
        guard let img = try? cgImage(),
              let ctx = CGContext(data: nil, width: dw, height: dh, bitsPerComponent: 16,
                                  bytesPerRow: dw * 8, space: cs,
                                  bitmapInfo: MacRaster.bitmapInfo),
              let ptr = ctx.data else { return self }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: dw, height: dh))
        return MacRGBA16(w: dw, h: dh, data: Data(bytes: ptr, count: dw * dh * 8), outputSpace: outputSpace)
    }

    func exposureWarnings() -> [String: Double] {
        // Compute linear sRGB luma warning fractions matching strips.py::warning (stride 3x3).
        let lut = MacSRGBLUT.srgbToLinear
        var whiteCount = 0, blackCount = 0, total = 0
        data.withUnsafeBytes { buf in
            let p = buf.bindMemory(to: UInt16.self).baseAddress!
            var y = 0
            while y < h {
                var x = 0
                let row = y * w
                while x < w {
                    let i = (row + x) * 4
                    let r = lut[Int(p[i])]
                    let g = lut[Int(p[i + 1])]
                    let b = lut[Int(p[i + 2])]
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    if luma > 0.965 { whiteCount += 1 }
                    if luma < 0.004 { blackCount += 1 }
                    total += 1
                    x += 3
                }
                y += 3
            }
        }
        let inv = 1.0 / Double(max(1, total))
        return ["near_white": Double(whiteCount) * inv, "near_black": Double(blackCount) * inv]
    }
}

private enum MacSRGBLUT {
    static let srgbToLinear: [Double] = {
        (0..<65536).map { i in
            let v = Double(i) / 65535.0
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
    }()
}

// MARK: - Canonical Settings, Decision & Recipe Model

private func jsonNumber(_ value: Any?) -> Double? {
    guard let v = value,
          CFGetTypeID(v as AnyObject) != CFBooleanGetTypeID(),
          let num = v as? NSNumber,
          num.doubleValue.isFinite else { return nil }
    return num.doubleValue
}

private func parseFlatScan(_ dict: Object) throws -> ScanFinish {
    var out = ScanFinish()
    for (k, v) in dict {
        guard let control = ScanControl(rawValue: k) else {
            throw Problem("Unknown Finish control ‘\(k)’.")
        }
        guard let val = jsonNumber(v) else {
            throw Problem("Invalid Finish value for ‘\(k)’.")
        }
        guard val >= control.low - 1e-9 && val <= control.high + 1e-9 else {
            throw Problem("Finish control ‘\(k)’ is out of range.")
        }
        out.set(val, for: control)
    }
    guard out.white_clip >= out.black_clip + 5.0 - 1e-9,
          out.whites >= out.blacks + 5.0 - 1e-9,
          out.highlight_start >= out.shadow_end + 0.05 - 1e-9 else {
        throw Problem("Finish ranges are inverted or out of bounds.")
    }
    return out
}

private struct MacControls: Equatable, Hashable {
    var film_ev: Double = 0
    var print_ev: Double = 0
    var warmth: Double = 0
    var tint: Double = 0

    static let fields = ["film_ev", "print_ev", "warmth", "tint"]
    var vector: [Double] { [film_ev, print_ev, warmth, tint] }

    subscript(key: String) -> Double {
        get {
            switch key {
            case "film_ev": return film_ev
            case "print_ev": return print_ev
            case "warmth": return warmth
            case "tint": return tint
            default: return 0
            }
        }
        set {
            switch key {
            case "film_ev": film_ev = newValue
            case "print_ev": print_ev = newValue
            case "warmth": warmth = newValue
            case "tint": tint = newValue
            default: break
            }
        }
    }

    var dict: [String: Double] {
        ["film_ev": film_ev, "print_ev": print_ev, "warmth": warmth, "tint": tint]
    }

    static func + (a: MacControls, b: MacControls) -> MacControls {
        MacControls(film_ev: a.film_ev + b.film_ev, print_ev: a.print_ev + b.print_ev,
                    warmth: a.warmth + b.warmth, tint: a.tint + b.tint)
    }

    static func parse(_ raw: Any?) throws -> MacControls {
        guard let raw else { return MacControls() }
        guard let dict = raw as? [String: Any] else { throw Problem("Invalid manual controls.") }
        var out = MacControls()
        for (k, v) in dict {
            guard fields.contains(k), let num = jsonNumber(v) else {
                throw Problem("Invalid control value for \(k).")
            }
            out[k] = num
        }
        return out
    }
}

private struct MacFinish: Equatable, Hashable {
    var grain: Double = 1.0
    var halation: Double = 1.0
    var diffusion: Double = 1.0
    var gate_mm: Double = 36.0
    var seed: UInt32 = 137

    var dict: Object {
        ["grain": grain, "halation": halation, "diffusion": diffusion,
         "gate_mm": gate_mm, "seed": Int(seed)]
    }

    static func parse(_ raw: Any?) throws -> MacFinish {
        guard let raw else { return MacFinish() }
        guard let d = raw as? [String: Any] else { throw Problem("Invalid finish settings.") }
        var f = MacFinish()
        func dbl(_ k: String, _ fallback: Double) throws -> Double {
            guard let v = d[k] else { return fallback }
            guard let n = jsonNumber(v) else {
                throw Problem("Invalid finish field \(k).")
            }
            return n
        }
        f.grain = try dbl("grain", 1.0)
        f.halation = try dbl("halation", 1.0)
        f.diffusion = try dbl("diffusion", 1.0)
        f.gate_mm = try dbl("gate_mm", 36.0)
        if let sv = d["seed"] {
            guard let n = jsonNumber(sv) else { throw Problem("Invalid seed.") }
            let i64 = Int64(n)
            guard i64 >= 0 && i64 < Int64(1) << 32 && Double(i64) == n else {
                throw Problem("Invalid development seed.")
            }
            f.seed = UInt32(i64)
        }
        guard (0...2).contains(f.grain), (0...2).contains(f.halation), (0...2).contains(f.diffusion) else {
            throw Problem("Effects must lie between 0 and 2.")
        }
        guard (8...200).contains(f.gate_mm) else {
            throw Problem("Film long edge must be between 8 and 200 mm.")
        }
        return f
    }
}

private struct MacSettings: Equatable {
    var material: String = "negative"
    var assist: Bool = true
    var intent: String = "auto"
    var subject: [Double]? = nil
    var manual: MacControls = MacControls()
    var locks: [String] = []
    var finish: MacFinish = MacFinish()
    var slide_stock: String = "ektachrome100"
    var negative_stock: String = "portra400"
    var instant_stock: String = "fp100c"
    var bw_stock: String = "acros100"
    var bw_filter: BWContrastFilter? = nil
    var bw_grade: Double? = nil
    var bw_tone: BWPaperTone? = nil
    var bw_split_soft: Double? = nil
    var bw_split_hard: Double? = nil
    var filter_81c: Bool = false
    var virtual: VirtualStock? = nil
    var stock_grain: Bool = false
    var area_grain: Bool = true
    var wide_tiff: Bool = true
    var crop: [Double]? = nil
    var geometry: CropGeometry? = nil
    var lens_filter: LensFilter? = nil
    var one_light: Bool = false
    var paper: String? = nil
    var slide_view: String = "lab_scan"
    var auto_exposure: Bool = false
    var raw_exposure: RAWExposure = .camera
    var raw_profile_version: Int = RAWExposure.currentProfileVersion
    var raw_chroma_clean: Bool = false
    var raw_noise_version: Int = 1
    var raw_bradford: Bool = true
    var lens_shading: Double = 0.0
    var stock_variant: String? = nil
    var highlight_recovery: Bool = false
    var asymmetric_dir: Bool = false
    var two_pop_grain: Bool = false
    var bayer_chroma_clean: Bool = false
    var chemical_acutance: Bool = false
    var lens_glass: LensGlassMode? = nil
    var dev_process: DevProcessMode? = nil
    var scene_light: SceneLightPrior? = nil
    var output_space: OutputColorSpace? = nil
    var enlarger_burn: EnlargerBurn? = nil
    var scan: ScanFinish? = nil

    var isDigital: Bool { material == "neutral" || material == "natural" }
    var acutanceModeInt: Int32 { (!isDigital && chemical_acutance) ? 1 : 0 }
    var lensGlassInt: Int32 { !isDigital ? (lens_glass?.rawInt ?? 0) : 0 }
    var devProcessInt: Int32 { !isDigital ? (dev_process?.rawInt ?? 0) : 0 }
    var sceneLightInt: Int32 { !isDigital ? (scene_light?.rawInt ?? 0) : 0 }
    var outputSpaceInt: Int32 { material != "neutral" ? (output_space?.rawInt ?? 0) : 0 }
    var effectiveBWGrade: Double { bw_grade ?? 2.0 }
    var bwToneInt: Int32 { material == "bw" ? (bw_tone?.rawInt ?? 0) : 0 }
    var isBWSplitGrade: Bool { material == "bw" && (bw_split_soft != nil || bw_split_hard != nil) }
    var activeEnlargerBurn: EnlargerBurn? {
        guard (material == "negative" || material == "bw"), let b = enlarger_burn, b.isActive else { return nil }
        return b
    }
    var useOpticalLab: Bool { acutanceModeInt != 0 || lensGlassInt != 0 || devProcessInt != 0 || sceneLightInt != 0 }

    var stockID: String {
        switch material {
        case "reversal": return slide_stock
        case "negative": return negative_stock == "portra400" ? "negative" : negative_stock
        case "instant": return instant_stock
        case "bw": return bw_stock
        default: return material
        }
    }

    var stock: MacStock {
        MacCatalog.shared.stock(id: stockID) ?? MacCatalog.shared.stock(id: "negative")!
    }

    var lightbox: Bool { material == "reversal" && slide_view == "lightbox" }
    var activeFilter: LensFilter? {
        guard !isDigital else { return nil }
        return filter_81c ? .warm : lens_filter
    }
    var extraFilter: LensFilter? {
        material == "reversal" ? lens_filter : activeFilter
    }
    var filtered: Bool { material == "reversal" && (filter_81c || lens_filter != nil) }
    var activePaper: String? { material == "negative" ? stock.overridePaper(paper) : nil }
    var effectivePaper: String? { material == "negative" ? stock.effectivePaper(paper) : nil }
    var useOneLight: Bool { one_light && stock.hasOneLightEnlarger }
    private var fidelityEligible: Bool { stock_variant == nil && area_grain && !useStockGrain && stock.supportsNegativeFidelity }
    var useHighlightRecovery: Bool { highlight_recovery && fidelityEligible }
    var useAsymmetricDir: Bool { asymmetric_dir && fidelityEligible }
    var useTwoPopGrain: Bool { two_pop_grain && fidelityEligible }
    var useBayerChromaClean: Bool { bayer_chroma_clean && fidelityEligible }
    // Keep legacy negative eligibility and revision hashes separate from RAW input policy.
    var rawNoiseMode: Int {
        RAWNoise.mode(enabled: raw_chroma_clean, version: raw_noise_version, legacy: useBayerChromaClean)
    }
    var useFullFidelity: Bool { useAsymmetricDir && useTwoPopGrain && useHighlightRecovery && useBayerChromaClean }
    var useAnyFidelity: Bool { useAsymmetricDir || useTwoPopGrain || useHighlightRecovery || useBayerChromaClean }
    var useStockGrain: Bool { stock_grain && !stock.isDigital && virtual == nil && !stock.isCustom }
    var useAreaGrain: Bool { (area_grain || useStockGrain || stock.isCustom) && !stock.isDigital }

    var variantRecord: StockVariant? {
        guard let stock_variant else { return nil }
        return stock.variants?.first { $0.id == stock_variant }
    }
    var highlightVariant: String? {
        variantRecord?.isHighlightRecovery == true ? stock_variant : nil
    }
    var independentVariant: String? {
        (stock_variant != nil && variantRecord?.isHighlightRecovery != true) ? stock_variant : nil
    }

    var activeScan: ScanFinish? {
        guard let scan, !scan.isIdentity,
              ScanSupport.supported(material: material, slideView: slide_view) else { return nil }
        return scan
    }

    var scanOutput: String {
        if material == "reversal" { return slide_view }
        if material == "negative" { return effectivePaper ?? "endura" }
        return material
    }

    var activeManual: MacControls {
        var m = manual
        if material != "negative" && material != "bw" { m.print_ev = 0 }
        return m
    }

    var areaScale: Double {
        if useStockGrain { return stock.grainScale ?? 0 }
        return useAreaGrain && stock.areaModel != nil ? 1.0 : 0.0
    }

    func needsDaylightGate(isRaw: Bool) -> Bool {
        guard isRaw else { return false }
        return one_light || stock.usesLabTiming
    }

    private func applyFidelityHash(_ base: String, accelerated: Bool) -> String {
        let cat = MacCatalog.shared
        var out = base
        let nf = (accelerated ? cat.fidelityFastModel : cat.fidelityModel) ?? ""
        if useAsymmetricDir { out = sha256Hex(out + nf + "asym-dir-v1") }
        if useTwoPopGrain { out = sha256Hex(out + nf + "two-pop-grain-v1") }
        if useHighlightRecovery { out = sha256Hex(out + (cat.partialHighlightModel ?? "") + "partial-highlight-v2") }
        if useBayerChromaClean { out = sha256Hex(out + (cat.bayerChromaCleanModel ?? "") + "bayer-chroma-clean-v1") }
        return out
    }

    func baseRenderer() -> String {
        let s = stock
        if let v = variantRecord { return v.model }
        if let virt = virtual {
            guard useAreaGrain, let area = s.areaModel else { return virt.fingerprint }
            let grainID = applyFidelityHash(area, accelerated: false)
            return sha256Hex(virt.fingerprint + grainID)
        }
        let base: String
        if useStockGrain { base = s.grainModel ?? s.model }
        else if useAreaGrain { base = s.areaModel ?? s.model }
        else { base = s.model }
        return applyFidelityHash(base, accelerated: false)
    }

    func outputModel(_ base: String, sceneWB: [Double]?) -> String {
        let cat = MacCatalog.shared
        let s = stock
        var digest = base
        if let f = extraFilter {
            digest = sha256Hex(digest + cat.lensModel + f.rawValue)
        }
        if useOneLight {
            digest = sha256Hex(digest + cat.balanceModel + "one_light")
        } else if !one_light && s.usesLabTiming, let wb = sceneWB, wb.count == 3 {
            let tag = String(format: "timed:%.6f,%.6f,%.6f", wb[0], wb[1], wb[2])
            digest = sha256Hex(digest + cat.balanceModel + tag)
        }
        if let ap = activePaper, let pm = cat.paperModels[ap] {
            digest = sha256Hex(digest + pm + ap)
        }
        if lightbox {
            digest = sha256Hex(digest + cat.slideViewModel + "lightbox")
        }
        if useOpticalLab {
            let optTag = cat.opticalLabModel ?? ""
            if acutanceModeInt != 0 { digest = sha256Hex(digest + optTag + "chemical-acutance-v1") }
            if let g = lens_glass { digest = sha256Hex(digest + optTag + "lens-glass-\(g.rawValue)-v1") }
            if let d = dev_process { digest = sha256Hex(digest + optTag + "dev-process-\(d.rawValue)-v1") }
            if let l = scene_light { digest = sha256Hex(digest + optTag + "scene-light-\(l.rawValue)-v1") }
        }
        if let cs = output_space, material != "neutral" {
            let dispTag = cat.displayOutputModel ?? ""
            digest = sha256Hex(digest + dispTag + "output-space-\(cs.rawValue)-v1")
        }
        if activeEnlargerBurn != nil {
            let burnTag = cat.enlargerBurnModel ?? ""
            digest = sha256Hex(digest + burnTag + "enlarger-burn-v1")
        }
        if material == "bw" {
            let bwTag = cat.bwModel ?? ""
            if let bf = bw_filter { digest = sha256Hex(digest + bwTag + "bw-filter-\(bf.rawValue)-v1") }
            if isBWSplitGrade {
                let sSoft = bw_split_soft ?? 0.0
                let sHard = bw_split_hard ?? 0.0
                digest = sha256Hex(digest + bwTag + String(format: "bw-split-%.3f-%.3f-v1", sSoft, sHard))
            } else if let bg = bw_grade, abs(bg - 2.0) > 1e-6 {
                digest = sha256Hex(digest + bwTag + String(format: "bw-grade-%.2f-v1", bg))
            }
            if let bt = bw_tone, bt != .neutralFB {
                digest = sha256Hex(digest + bwTag + "bw-tone-\(bt.rawValue)-v1")
            }
        }
        return digest
    }

    func rendererFor(sceneWB: [Double]?) -> String {
        outputModel(baseRenderer(), sceneWB: sceneWB)
    }

    func implementationFor(sceneWB: [Double]?, accelerated: Bool) -> String {
        guard accelerated, virtual == nil else { return rendererFor(sceneWB: sceneWB) }
        let s = stock
        let base: String
        if let v = variantRecord { base = v.fastModel ?? v.model }
        else if useStockGrain { base = s.grainFast ?? s.fast }
        else if useAreaGrain { base = applyFidelityHash(s.areaFast ?? s.fast, accelerated: true) }
        else { base = s.fast }
        return outputModel(base, sceneWB: sceneWB)
    }

    func revision(model: String, sceneWB: [Double]?) -> String {
        let s = stock
        if let stock_variant { return stock_variant }
        if let virt = virtual { return virt.revision + "-virtual-" + model.prefix(12) }
        if lightbox, let view = s.lightbox { return view.revision }
        if useFullFidelity, let fr = s.fidelityRevision { return fr }
        if useAnyFidelity { return "\(s.parent)-unregistered-\(baseRenderer().prefix(12))" }
        if useStockGrain { return s.grainRevision ?? s.revision }
        return useAreaGrain ? (s.areaRevision ?? s.revision) : s.revision
    }

    func wireDict(includeScanFlat: Bool = false, isRaw: Bool = true, omitAutoExposure: Bool = false) -> Object {
        var out: Object = [
            "material": material,
            "assist": assist,
            "intent": intent,
            "manual": manual.dict,
            "locks": locks,
            "finish": finish.dict,
            "slide_stock": slide_stock,
            "filter_81c": filter_81c,
            "area_grain": area_grain,
            "wide_tiff": wide_tiff,
        ]
        if let subject { out["subject"] = subject }
        if !omitAutoExposure { out["auto_exposure"] = auto_exposure }
        if isRaw {
            out["raw_exposure"] = raw_exposure.rawValue
            out["raw_profile_version"] = raw_profile_version
            if raw_chroma_clean {
                out["raw_chroma_clean"] = true
                if raw_noise_version > 1 { out["raw_noise_version"] = raw_noise_version }
            }
            if raw_bradford { out["raw_bradford"] = true }
            if lens_shading > 1e-4 { out["lens_shading"] = (lens_shading * 1000).rounded() / 1000 }
        }
        if let stock_variant { out["stock_variant"] = stock_variant }
        if useHighlightRecovery { out["highlight_recovery"] = true }
        if useAsymmetricDir { out["asymmetric_dir"] = true }
        if useTwoPopGrain { out["two_pop_grain"] = true }
        if useBayerChromaClean { out["bayer_chroma_clean"] = true }
        if !isDigital {
            if chemical_acutance { out["chemical_acutance"] = true }
            if let g = lens_glass { out["lens_glass"] = g.rawValue }
            if let d = dev_process { out["dev_process"] = d.rawValue }
            if let l = scene_light { out["scene_light"] = l.rawValue }
            if let cs = output_space { out["output_space"] = cs.rawValue }
            if let b = activeEnlargerBurn { out["enlarger_burn"] = b.canonicalDict() }
            if material == "bw" {
                if bw_stock != "acros100" { out["bw_stock"] = bw_stock }
                if let bf = bw_filter { out["bw_filter"] = bf.rawValue }
                if let bg = bw_grade, abs(bg - 2.0) > 1e-6 { out["bw_grade"] = (bg * 100).rounded() / 100 }
                if let bt = bw_tone, bt != .neutralFB { out["bw_tone"] = bt.rawValue }
                if isBWSplitGrade {
                    out["bw_split_soft"] = ((bw_split_soft ?? 0.0) * 1000).rounded() / 1000
                    out["bw_split_hard"] = ((bw_split_hard ?? 0.0) * 1000).rounded() / 1000
                }
            }
        } else if material == "natural", let cs = output_space {
            out["output_space"] = cs.rawValue
        }
        if lightbox { out["slide_view"] = "lightbox" }
        if let lens_filter { out["lens_filter"] = lens_filter.rawValue }
        if one_light { out["one_light"] = true }
        if let ap = activePaper { out["paper"] = ap }
        if negative_stock != "portra400" { out["negative_stock"] = negative_stock }
        if instant_stock != "fp100c" { out["instant_stock"] = instant_stock }
        if let crop { out["crop"] = crop }
        if let geom = geometry?.canonical { out["geometry"] = geom.json }
        if stock_grain { out["stock_grain"] = true }
        if let virt = virtual,
           let data = try? JSONEncoder().encode(virt),
           let obj = try? JSONSerialization.jsonObject(with: data) as? Object {
            out["virtual"] = obj
        }
        if includeScanFlat, let scan {
            out["scan"] = scan.flatJSON()
        }
        return out
    }

    static func parse(_ dict: Object, defaults: Object = [:]) throws -> MacSettings {
        var merged = defaults
        for (k, v) in dict {
            if v is NSNull { merged.removeValue(forKey: k) }
            else { merged[k] = v }
        }
        var s = MacSettings()
        if let m = merged["material"] as? String { s.material = m }
        guard ["neutral", "natural", "negative", "reversal", "instant", "original", "bw"].contains(s.material) else {
            throw Problem("Unknown film material.")
        }
        if let a = merged["assist"] as? Bool { s.assist = a }
        if let i = merged["intent"] as? String { s.intent = i }
        guard ["auto", "preserve", "portrait", "low-key", "high-key", "silhouette"].contains(s.intent) else {
            throw Problem("Unknown metering intent.")
        }
        if let sl = merged["slide_stock"] as? String { s.slide_stock = sl }
        if let ng = merged["negative_stock"] as? String { s.negative_stock = ng }
        if let ins = merged["instant_stock"] as? String { s.instant_stock = ins }
        if let bw = merged["bw_stock"] as? String { s.bw_stock = bw }
        guard let stock = MacCatalog.shared.stock(id: s.stockID),
              stock.paper == (s.material == "negative"),
              stock.slide == (s.material == "reversal"),
              stock.instant == (s.material == "instant"),
              stock.isBW == (s.material == "bw") else {
            throw Problem("Invalid film stock selection.")
        }
        if let f81 = merged["filter_81c"] as? Bool { s.filter_81c = f81 }
        if let lfStr = merged["lens_filter"] as? String {
            guard let lf = LensFilter(rawValue: lfStr), lf != .warm, !s.filter_81c else {
                throw Problem("Unknown or conflicting lens filter.")
            }
            s.lens_filter = lf
        }
        if let p = merged["paper"] as? String {
            guard MacCatalog.shared.paperModels[p] != nil else { throw Problem("Unknown print paper.") }
            s.paper = p
        }
        if let sv = merged["slide_view"] as? String {
            guard sv == "lightbox" || sv == "lab_scan" else { throw Problem("Unknown slide view.") }
            s.slide_view = sv
        }
        if let ag = merged["area_grain"] as? Bool { s.area_grain = ag }
        if let sg = merged["stock_grain"] as? Bool { s.stock_grain = sg }
        if let wt = merged["wide_tiff"] as? Bool { s.wide_tiff = wt }
        if let ol = merged["one_light"] as? Bool { s.one_light = ol }
        if let ae = merged["auto_exposure"] as? Bool { s.auto_exposure = ae }
        if let reStr = merged["raw_exposure"] as? String {
            guard let re = RAWExposure(rawValue: reStr) else { throw Problem("Unknown RAW exposure mode.") }
            s.raw_exposure = re
        }
        if let rpv = jsonNumber(merged["raw_profile_version"]) {
            let v = Int(rpv)
            guard Double(v) == rpv && (1...RAWExposure.currentProfileVersion).contains(v) else {
                throw Problem("Unsupported RAW profile version.")
            }
            s.raw_profile_version = v
        }
        if let rc = merged["raw_chroma_clean"] as? Bool { s.raw_chroma_clean = rc }
        if let value = merged["raw_noise_version"] {
            guard let v = jsonNumber(value), v == 1 || v == Double(RAWNoise.currentVersion) else {
                throw Problem("Unsupported RAW noise reduction version.")
            }
            s.raw_noise_version = Int(v)
        } else if s.raw_chroma_clean && dict["raw_chroma_clean"] == nil {
            // Only a fresh request inherits the latest version from defaults.
            s.raw_noise_version = RAWNoise.currentVersion
        }
        if let rb = merged["raw_bradford"] as? Bool { s.raw_bradford = rb }
        if let ls = jsonNumber(merged["lens_shading"]) {
            guard ls.isFinite, (0.0...1.0).contains(ls) else {
                throw Problem("Lens shading strength must be between 0 and 1.")
            }
            s.lens_shading = (ls * 1000).rounded() / 1000
        }
        if let sv = merged["stock_variant"] as? String {
            s.stock_variant = sv
        }
        if let vObj = merged["virtual"] as? Object {
            let data = try JSONSerialization.data(withJSONObject: vObj)
            let virt = try JSONDecoder().decode(VirtualStock.self, from: data)
            guard virt.macValid(for: stock) else {
                throw Problem("The virtual stock belongs to a different film or revision.")
            }
            s.virtual = virt
        }
        if let sv = s.stock_variant {
            guard s.virtual == nil, s.area_grain, !s.stock_grain,
                  stock.variants?.contains(where: { $0.id == sv }) == true else {
                throw Problem("Incompatible stock version.")
            }
        }
        let defaultFid = s.area_grain && !s.stock_grain && s.stock_variant == nil && stock.supportsNegativeFidelity
        if let hr = merged["highlight_recovery"] as? Bool {
            s.highlight_recovery = hr && defaultFid
        } else {
            s.highlight_recovery = defaultFid
        }
        if let ad = merged["asymmetric_dir"] as? Bool {
            s.asymmetric_dir = ad && defaultFid
        } else {
            s.asymmetric_dir = defaultFid
        }
        if let tp = merged["two_pop_grain"] as? Bool {
            s.two_pop_grain = tp && defaultFid
        } else {
            s.two_pop_grain = defaultFid
        }
        if let bc = merged["bayer_chroma_clean"] as? Bool {
            s.bayer_chroma_clean = bc && defaultFid
        } else {
            s.bayer_chroma_clean = defaultFid
        }
        if let ca = merged["chemical_acutance"] as? Bool { s.chemical_acutance = ca && !s.isDigital }
        if let gs = merged["lens_glass"] as? String, !gs.isEmpty, gs != "off" {
            guard let g = LensGlassMode(rawValue: gs) else { throw Problem("Unknown lens glass mode.") }
            s.lens_glass = !s.isDigital ? g : nil
        }
        if let ds = merged["dev_process"] as? String, !ds.isEmpty, ds != "normal" {
            guard let d = DevProcessMode(rawValue: ds) else { throw Problem("Unknown development process.") }
            s.dev_process = !s.isDigital ? d : nil
        }
        if let ls = merged["scene_light"] as? String, !ls.isEmpty, ls != "daylight" {
            guard let l = SceneLightPrior(rawValue: ls) else { throw Problem("Unknown scene light prior.") }
            s.scene_light = !s.isDigital ? l : nil
        }
        if let cs = merged["output_space"] as? String, !cs.isEmpty, cs != "srgb" {
            guard let space = OutputColorSpace(rawValue: cs) else { throw Problem("Unknown output color space.") }
            s.output_space = s.material != "neutral" ? space : nil
        }
        if let burnObj = merged["enlarger_burn"] as? Object {
            let data = try JSONSerialization.data(withJSONObject: burnObj)
            let b = try JSONDecoder().decode(EnlargerBurn.self, from: data)
            guard EnlargerBurn.valid(b) else { throw Problem("Enlarger dodge/burn values are out of range.") }
            s.enlarger_burn = ((s.material == "negative" || s.material == "bw") && b.isActive) ? b : nil
        }
        if s.material == "bw" {
            if let bfs = merged["bw_filter"] as? String, !bfs.isEmpty, bfs != "bare" {
                guard let bf = BWContrastFilter(rawValue: bfs) else { throw Problem("Unknown B&W Wratten filter.") }
                s.bw_filter = bf
            }
            if let bg = jsonNumber(merged["bw_grade"]) {
                guard (0.0...5.0).contains(bg) else { throw Problem("B&W paper grade must be between 0.0 and 5.0.") }
                let rounded = (bg * 100).rounded() / 100
                s.bw_grade = abs(rounded - 2.0) > 1e-6 ? rounded : nil
            }
            if let bts = merged["bw_tone"] as? String, !bts.isEmpty, bts != "neutral_fb" {
                guard let bt = BWPaperTone(rawValue: bts) else { throw Problem("Unknown B&W fiber paper tone.") }
                s.bw_tone = bt
            }
            let rawSoft = jsonNumber(merged["bw_split_soft"])
            let rawHard = jsonNumber(merged["bw_split_hard"])
            if rawSoft != nil || rawHard != nil {
                let sv = rawSoft ?? 0.0
                let hv = rawHard ?? 0.0
                guard (-2.0...2.0).contains(sv), (-2.0...2.0).contains(hv) else {
                    throw Problem("B&W split-grade exposure must be between -2.0 and +2.0 EV.")
                }
                s.bw_split_soft = (sv * 1000).rounded() / 1000
                s.bw_split_hard = (hv * 1000).rounded() / 1000
            }
        }
        s.manual = try MacControls.parse(merged["manual"])
        let limits = [6.0, 4.0, 2.0, 2.0]
        for (v, lim) in zip(s.manual.vector, limits) {
            guard abs(v) <= lim else { throw Problem("Control outside adjustment range.") }
        }
        if let locksRaw = merged["locks"] as? [String] {
            guard locksRaw.allSatisfy({ MacControls.fields.contains($0) }) else {
                throw Problem("Unknown control lock.")
            }
            s.locks = locksRaw
        }
        s.finish = try MacFinish.parse(merged["finish"])
        if let cropRaw = merged["crop"] as? [NSNumber] {
            let crop = cropRaw.map(\.doubleValue)
            guard Framing.valid(crop) else { throw Problem("Invalid crop.") }
            s.crop = crop
        }
        if let geomObj = merged["geometry"] as? Object {
            let data = try JSONSerialization.data(withJSONObject: geomObj)
            let geom = try JSONDecoder().decode(CropGeometry.self, from: data)
            guard CropGeometry.valid(geom) else { throw Problem("Invalid crop geometry.") }
            s.geometry = geom.canonical
        }
        if let subjRaw = merged["subject"] as? [NSNumber] {
            let b = subjRaw.map(\.doubleValue)
            guard b.count == 4, b.allSatisfy(\.isFinite),
                  b[0] >= 0, b[1] >= 0, b[2] > 0, b[3] > 0,
                  b[0] + b[2] <= 1.0000001, b[1] + b[3] <= 1.0000001 else {
                throw Problem("Select part of the photograph.")
            }
            s.subject = b
        }
        if let scanRaw = merged["scan"] as? Object {
            s.scan = try parseFlatScan(scanRaw)
        }
        return s
    }
}

private struct MacDecision {
    var delta = MacControls()
    var reason = "Only your settings are active."
    var status = "manual"
    var source = "scene"
    var gain = 0.0
    var risk = 0.0
    var highlightL = -1.0
    var minSubjectL = 100.0
    var subjectEV = 0.0

    var dict: Object {
        var d: Object = [
            "status": status,
            "reason": reason,
            "delta": delta.dict,
            "gain": gain,
            "risk": risk,
            "subject_source": source,
        ]
        if status == "apply" && highlightL >= 0 {
            d["after"] = [
                "highlight": ["L": highlightL],
                "subjects": [["L": minSubjectL]],
            ]
        }
        return d
    }
}

private struct MacRecipe {
    var source: String
    var model: String
    var anchor: Double
    var settings: MacSettings
    var suggested: MacControls
    var decision: MacDecision
    var scene: Object?
    var inputSummary: Object
    var sceneWB: [Double]?

    var final: MacControls { settings.activeManual + suggested }

    func asDict() -> Object {
        let activeScan = settings.activeScan
        var ev: Object = ["decision": decision.dict, "input": inputSummary]
        if let scene { ev["scene"] = scene }
        var out: Object = [
            "schema": activeScan != nil ? ScanFinish.schemaV2 : "filmcomputer.photo.1",
            "source_sha256": source,
            "renderer_sha256": model,
            "stock_revision": settings.revision(model: model, sceneWB: sceneWB),
            "input_version": MacCatalog.shared.inputVersion,
            "anchor_ev": anchor,
            "settings": settings.wireDict(includeScanFlat: false, isRaw: true),
            "suggested": suggested.dict,
            "resolved": final.dict,
            "evidence": ev,
        ]
        if let wb = sceneWB { out["scene_wb"] = wb }
        if let activeScan {
            out["scan"] = activeScan.recipeBlock(
                output: settings.scanOutput,
                implementation: MacCatalog.shared.scanImplementation
            )
        }
        return out
    }

    static func parse(_ dict: Object) throws -> (MacRecipe, Object) {
        guard let schema = dict["schema"] as? String,
              schema == "filmcomputer.photo.1" || schema == ScanFinish.schemaV2,
              dict["input_version"] as? String == MacCatalog.shared.inputVersion else {
            throw Problem("Unsupported recipe version.")
        }
        if schema == "filmcomputer.photo.1" && dict["scan"] != nil {
            throw Problem("Finish adjustments require filmcomputer.photo.2.")
        }
        guard let savedSettings = dict["settings"] as? Object,
              let source = dict["source_sha256"] as? String,
              let renderer = dict["renderer_sha256"] as? String,
              let anchor = jsonNumber(dict["anchor_ev"]),
              let suggestedRaw = dict["suggested"],
              let resolvedRaw = dict["resolved"],
              let evidence = dict["evidence"] as? Object else {
            throw Problem("Incomplete or unreadable recipe.")
        }
        let defaultArea = (savedSettings["stock_grain"] as? Bool == true) && savedSettings["virtual"] == nil
        var cfg = try MacSettings.parse(savedSettings, defaults: [
            "wide_tiff": false,
            "auto_exposure": true,
            "raw_exposure": "linear",
            "raw_profile_version": 1,
            "raw_bradford": false,
            "highlight_recovery": false,
            "asymmetric_dir": false,
            "two_pop_grain": false,
            "bayer_chroma_clean": false,
            "area_grain": defaultArea,
        ])
        if schema == ScanFinish.schemaV2 {
            guard ScanSupport.supported(material: cfg.material, slideView: cfg.slide_view) else {
                throw Problem("Finish adjustments are not supported for this material or viewing mode.")
            }
            guard let block = dict["scan"] as? Object else {
                throw Problem("Missing Finish adjustments in recipe.")
            }
            guard let parsedScan = ScanFinish.parseRecipeBlock(
                block,
                expectedOutput: cfg.scanOutput,
                expectedImplementation: MacCatalog.shared.scanImplementation
            ) else {
                throw Problem("The Finish adjustments in this recipe are invalid or require a different version.")
            }
            cfg.scan = parsedScan
        }
        let camera = cfg.raw_exposure == .camera && !cfg.auto_exposure
        let inputEv = (evidence["input"] as? Object)?["anchor_ev"] as? NSNumber
        let recorded = inputEv?.doubleValue ?? anchor
        guard anchor.isFinite, (-8.0...8.0).contains(anchor),
              cfg.auto_exposure || (camera && recorded == anchor) || (!camera && anchor == 0) else {
            throw Problem("Invalid input anchor.")
        }
        var sceneWB: [Double]? = nil
        if let rawWB = dict["scene_wb"] as? [NSNumber] {
            guard let wb = canonicalWB(rawWB.map(\.doubleValue)) else {
                throw Problem("Invalid scene white balance in recipe.")
            }
            sceneWB = wb
        }
        let suggested = try MacControls.parse(suggestedRaw)
        for lock in cfg.locks {
            guard suggested[lock] == 0 else { throw Problem("The recipe changes a locked control.") }
        }
        if !cfg.assist && suggested != MacControls() {
            throw Problem("A manual recipe cannot contain automated adjustments.")
        }
        if cfg.material != "negative" && cfg.material != "bw" && suggested.print_ev != 0 {
            throw Problem("Positive media have no paper.")
        }
        for (v, m) in zip(suggested.vector, [1.01, 0.5, 0.13, 0.10]) {
            guard abs(v) <= m else { throw Problem("Unsafe recommendation in recipe.") }
        }
        let resolved = try MacControls.parse(resolvedRaw)
        let expectedFinal = cfg.activeManual + suggested
        for (a, b) in zip(resolved.vector, expectedFinal.vector) {
            guard abs(a - b) < 1e-10 else { throw Problem("Inconsistent recipe controls.") }
        }
        let currentModel = cfg.rendererFor(sceneWB: sceneWB)
        let matching = (renderer == currentModel) ||
            (!cfg.filtered && ["negative", "reversal", "original", "neutral"].contains(cfg.stockID)
                && replayCompatibility[renderer] == currentModel)
        guard matching else {
            let rev = (dict["stock_revision"] as? String) ?? String(renderer.prefix(12))
            throw Problem("This recipe requires a different material version (\(rev)).")
        }
        if let reqRev = dict["stock_revision"] as? String {
            guard reqRev == cfg.revision(model: currentModel, sceneWB: sceneWB) else {
                throw Problem("Stock revision does not match this material.")
            }
        }
        let decObj = evidence["decision"] as? Object ?? [:]
        var dec = MacDecision()
        dec.delta = suggested
        dec.status = (decObj["status"] as? String) ?? (cfg.assist ? "apply" : "manual")
        dec.reason = (decObj["reason"] as? String) ?? "Restored from saved recipe."
        dec.source = (decObj["subject_source"] as? String) ?? "scene"
        dec.gain = (decObj["gain"] as? NSNumber)?.doubleValue ?? 0
        dec.risk = (decObj["risk"] as? NSNumber)?.doubleValue ?? 0
        if let after = decObj["after"] as? Object {
            if let hi = (after["highlight"] as? Object)?["L"] as? NSNumber {
                dec.highlightL = hi.doubleValue
            }
            if let subjs = after["subjects"] as? [Object],
               let minL = subjs.compactMap({ ($0["L"] as? NSNumber)?.doubleValue }).min() {
                dec.minSubjectL = minL
            }
        }
        let recipe = MacRecipe(
            source: source,
            model: currentModel,
            anchor: anchor,
            settings: cfg,
            suggested: suggested,
            decision: dec,
            scene: evidence["scene"] as? Object,
            inputSummary: (evidence["input"] as? Object) ?? [:],
            sceneWB: sceneWB
        )
        return (recipe, savedSettings)
    }
}

// MARK: - Native In-Process Mac Engine

private struct PhotoCacheKey: Hashable {
    let path: String
    let mtimeNS: Int64
    let size: Int64
    let wideTIFF: Bool
    let daylightGate: Bool
    let highlightRecovery: Bool
    let rawNoiseMode: Int
    let autoExposure: Bool
    let rawExposure: RAWExposure?
    let rawProfileVersion: Int?
    let rawBradford: Bool
    let lensShadingMilli: Int
    let highlightVariant: String?
}

private struct MeterCacheKey: Hashable {
    let photoKey: PhotoCacheKey
    let subject: [Double]?
    let stockID: String
    let intent: String
    let locksMask: Int32
    let lockedValues: [Double]
    let oneLight: Bool
    let sceneWB: [Double]?
    let paper: String?
    let asymmetricDir: Bool
    let devProcess: Int32
    let sceneLight: Int32
}

private final class OpenedMacPhoto {
    let key: PhotoCacheKey
    let url: URL
    let digest: String
    let isRaw: Bool
    let cameraCurveActive: Bool
    let working: MacRaster
    private let lock = NSLock()
    private var native: MacRaster?
    private var nativeToken: UInt64 = 0
    private var faces: [Double]?
    private var scenes: [[Double]?: MacSceneHandle] = [:]
    private var scaled: [Int: MacRaster] = [:]
    private var scaledOrder: [Int] = []
    private var scanPregamut: (String, MacRaster)?

    init(key: PhotoCacheKey, url: URL, digest: String, isRaw: Bool,
         cameraCurveActive: Bool, working: MacRaster, native: MacRaster? = nil, nativeToken: UInt64 = 0) {
        self.key = key
        self.url = url
        self.digest = digest
        self.isRaw = isRaw
        self.cameraCurveActive = cameraCurveActive
        self.working = working
        self.native = native
        self.nativeToken = nativeToken
    }

    func getNative() -> (MacRaster, UInt64)? {
        lock.lock()
        defer { lock.unlock() }
        guard let native else { return nil }
        return (native, nativeToken)
    }

    func setNative(_ raster: MacRaster?, token: UInt64) {
        lock.lock()
        native = raster
        nativeToken = raster != nil ? token : 0
        lock.unlock()
    }

    func nativeTokenIfMatching(_ raster: MacRaster) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return native === raster ? nativeToken : 0
    }

    func dropNativeIfNotWorking() {
        lock.lock()
        if let nat = native, nat !== working {
            native = nil
            nativeToken = 0
        }
        lock.unlock()
    }

    func nativeNonWorkingBytes() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        guard let nat = native, nat !== working else { return nil }
        return UInt64(nat.count) * 12
    }

    func getFaces() -> [Double]? {
        lock.lock()
        defer { lock.unlock() }
        return faces
    }

    func setFaces(_ value: [Double]) {
        lock.lock()
        faces = value
        lock.unlock()
    }

    func getScene(for subject: [Double]?) -> MacSceneHandle? {
        lock.lock()
        defer { lock.unlock() }
        return scenes[subject]
    }

    func setScene(_ handle: MacSceneHandle, for subject: [Double]?) {
        lock.lock()
        if scenes.count >= 6 { scenes.removeAll() }
        scenes[subject] = handle
        lock.unlock()
    }

    func getScanPregamut(key: String) -> MacRaster? {
        lock.lock()
        defer { lock.unlock() }
        guard let cached = scanPregamut, cached.0 == key else { return nil }
        return cached.1
    }

    func setScanPregamut(key: String, raster: MacRaster) {
        lock.lock()
        scanPregamut = (key, raster)
        lock.unlock()
    }

    func clearScanPregamut() {
        lock.lock()
        scanPregamut = nil
        lock.unlock()
    }

    func summary() -> Object {
        var info: Object = [
            "width": working.w,
            "height": working.h,
            "native_width": working.nativeWidth,
            "native_height": working.nativeHeight,
            "latitude": isRaw ? "raw" : "display-limited",
            "anchor_ev": working.anchor,
            "sha256": digest,
        ]
        if isRaw {
            info["auto_exposure"] = key.autoExposure
            info["raw_exposure"] = (key.rawExposure ?? .camera).rawValue
            info["raw_profile_version"] = key.rawProfileVersion ?? RAWExposure.currentProfileVersion
            info["camera_curve"] = cameraCurveActive
            info["daylight_gate"] = key.daylightGate
            info["highlight_recovery"] = key.highlightRecovery
            info["bayer_chroma_clean"] = key.rawNoiseMode != 0
            if key.rawNoiseMode > 1 { info["raw_noise_version"] = key.rawNoiseMode }
            if key.rawBradford { info["raw_bradford"] = true }
            if key.lensShadingMilli > 0 { info["lens_shading"] = Double(key.lensShadingMilli) / 1000.0 }
            if let hv = key.highlightVariant { info["highlight_variant"] = hv }
            if let wb = working.sceneWB { info["scene_wb"] = wb }
        }
        return info
    }

    func displayRaster(edge: Int) -> MacRaster {
        if edge >= max(working.w, working.h) { return working }
        lock.lock()
        if let hit = scaled[edge] {
            if scaledOrder.last != edge {
                scaledOrder.removeAll { $0 == edge }
                scaledOrder.append(edge)
            }
            lock.unlock()
            return hit
        }
        lock.unlock()
        let computed = working.scaled(edge)
        lock.lock()
        defer { lock.unlock() }
        if let hit = scaled[edge] { return hit }
        scaled[edge] = computed
        scaledOrder.removeAll { $0 == edge }
        scaledOrder.append(edge)
        while scaledOrder.count > 4 {
            let old = scaledOrder.removeFirst()
            scaled.removeValue(forKey: old)
        }
        return computed
    }
}

enum MacEngineLane: Int {
    case interactive
    case refinement
    case auxiliary
}

private struct MetalPreviewKey: Hashable {
    let photoKey: PhotoCacheKey
    let edge: Int
    let width: Int
    let height: Int
}

private final class MacLaneResources {
    let lock = NSLock()
    let filmCapacity: Int
    let metalCapacity: Int
    var films: [String: (UInt64, MacFilm)] = [:]
    var filmOrder: [String] = []
    var variationFilm: (String, UInt64, MacFilm)?
    var independentFilm: (String, MacFilm)?
    var metal: [MetalPreviewKey: MacMetalPreview] = [:]
    var metalOrder: [MetalPreviewKey] = []

    init(filmCapacity: Int, metalCapacity: Int) {
        self.filmCapacity = filmCapacity
        self.metalCapacity = metalCapacity
    }

    func dropMetalPreviews() {
        metal.removeAll()
        metalOrder.removeAll()
    }

    func metalPreview(photoKey: PhotoCacheKey, edge: Int, raster: MacRaster) -> MacMetalPreview? {
        let key = MetalPreviewKey(photoKey: photoKey, edge: edge, width: raster.w, height: raster.h)
        if let hit = metal[key] {
            if metalOrder.last != key {
                metalOrder.removeAll { $0 == key }
                metalOrder.append(key)
            }
            return hit
        }
        guard let created = MacMetalPreview(raster) else { return nil }
        metal[key] = created
        metalOrder.append(key)
        while metalOrder.count > metalCapacity {
            let old = metalOrder.removeFirst()
            metal.removeValue(forKey: old)
        }
        return created
    }
}

final class NativeMacEngine: @unchecked Sendable {
    // Lock ordering (strict): interactiveLane < refinementLane < auxiliaryLane < decodeLock < stateLock < photo.lock.
    private let stateLock = NSLock()
    private let decodeLock = NSLock()
    private let interactiveLane = MacLaneResources(filmCapacity: 16, metalCapacity: 6)
    private let refinementLane = MacLaneResources(filmCapacity: 8, metalCapacity: 2)
    private let auxiliaryLane = MacLaneResources(filmCapacity: 64, metalCapacity: 6)
    private var photos: [PhotoCacheKey: OpenedMacPhoto] = [:]
    private var photoOrder: [PhotoCacheKey] = []
    private var currentKey: PhotoCacheKey?
    private var lastRecipe: MacRecipe?
    private var meterCache: [MeterCacheKey: (MacDecision, Object)] = [:]
    private var tokenCounter: UInt64 = 1
    private let nativeBudget: UInt64 = min(UInt64(1536) << 20, ProcessInfo.processInfo.physicalMemory / 16)

    static func lane(for request: Object) -> MacEngineLane {
        let mode = (request["mode"] as? String) ?? "current"
        switch mode {
        case "export", "proof", "detail":
            return .refinement
        case "current", "unassisted":
            if request["settled"] as? Bool == true { return .refinement }
            if let role = request["scan_role"] as? String, role == "pinned" || role == "baseline" {
                return .auxiliary
            }
            return .interactive
        case "scale", "scan_scale", "films", "lab", "scan_outputs",
             "scan_sample_neutral", "scan_suggest_balance", "lighting_groups":
            return .auxiliary
        default:
            return .interactive
        }
    }

    private func resources(for lane: MacEngineLane) -> MacLaneResources {
        switch lane {
        case .interactive: return interactiveLane
        case .refinement: return refinementLane
        case .auxiliary: return auxiliaryLane
        }
    }

    private func checkCancelled(_ cancelToken: UInt64, _ isCancelled: (() -> Bool)?) throws {
        if isCancelled?() == true || (cancelToken != 0 && pad_zoom_is_cancelled(cancelToken) != 0) {
            throw CancellationError()
        }
    }

    private func nextToken() -> UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        tokenCounter &+= 1
        if tokenCounter == 0 { tokenCounter = 1 }
        return tokenCounter
    }

    private func trimNatives(keeping keepKey: PhotoCacheKey? = nil, trimGPU: Bool = false) {
        let snapshot: [(PhotoCacheKey, OpenedMacPhoto)]
        let shouldTrimGPU: Bool
        stateLock.lock()
        snapshot = photoOrder.reversed().compactMap { key in
            photos[key].map { (key, $0) }
        }
        shouldTrimGPU = trimGPU && (keepKey == nil || currentKey != keepKey)
        stateLock.unlock()

        var total: UInt64 = 0
        for (key, item) in snapshot {
            if let keepKey, key != keepKey {
                item.dropNativeIfNotWorking()
                continue
            }
            if let bytes = item.nativeNonWorkingBytes() {
                if total + bytes > nativeBudget {
                    item.dropNativeIfNotWorking()
                } else {
                    total += bytes
                }
            }
        }
        if shouldTrimGPU {
            pad_gpu_trim()
        }
    }

    private func obtainFilm(_ stock: MacStock, in lane: MacLaneResources,
                            virtual: VirtualStock? = nil, oneLight: Bool = false,
                            sceneWB: [Double]? = nil, paper: String? = nil,
                            variantID: String? = nil, asymDir: Bool = false, twoPopGrain: Bool = false,
                            acutanceMode: Int32 = 0, lensGlass: Int32 = 0, devProcess: Int32 = 0, sceneLight: Int32 = 0) throws -> (UInt64, MacFilm) {
        if let variantID {
            let key = "\(stock.id)@variant:\(variantID)"
            if let (lastKey, f) = lane.independentFilm, lastKey == key { return (0, f) }
            lane.independentFilm = nil
            let f = try MacFilm(stock, variantID: variantID)
            lane.independentFilm = (key, f)
            return (0, f)
        }
        let ol = oneLight && stock.hasOneLightEnlarger
        let wb: [Double]? = (!oneLight && stock.usesLabTiming) ? canonicalWB(sceneWB) : nil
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
        if let virtual {
            let vKey = "\(stock.id)#\(virtual.fingerprint)#\(ol)#\(wbKey)#\(pKey)\(fidTag)\(optTag)"
            if let (lastKey, tok, f) = lane.variationFilm, lastKey == vKey { return (tok, f) }
            lane.dropMetalPreviews()
            let (_, parent) = try obtainFilm(stock, in: lane, oneLight: ol, sceneWB: wb, paper: pcode, asymDir: ad, twoPopGrain: tp,
                                             acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            let f = try MacFilm(stock, draft: virtual, baseFilm: parent, oneLight: ol, sceneWB: wb, paper: pcode,
                                asymDir: ad, twoPopGrain: tp,
                                acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            let tok = nextToken()
            lane.variationFilm = (vKey, tok, f)
            return (tok, f)
        }
        let baseKey = (pcode.map { "\(stock.id)@p:\($0)" } ?? stock.id) + fidTag + optTag
        let key = ol ? baseKey + "#ol" : (wb != nil ? baseKey + "#t:" + wbKey : baseKey)
        if let hit = lane.films[key] {
            if lane.filmOrder.last != key {
                lane.filmOrder.removeAll { $0 == key }
                lane.filmOrder.append(key)
            }
            return hit
        }
        if lane.films.count >= lane.filmCapacity {
            lane.dropMetalPreviews()
            lane.films.removeAll()
            lane.filmOrder.removeAll()
        }
        let f: MacFilm
        if wb != nil {
            let (_, parent) = try obtainFilm(stock, in: lane, oneLight: false, sceneWB: nil, paper: pcode, asymDir: ad, twoPopGrain: tp,
                                             acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
            f = try MacFilm(stock, baseFilm: parent, oneLight: false, sceneWB: wb, paper: pcode, asymDir: ad, twoPopGrain: tp,
                            acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
        } else {
            f = try MacFilm(stock, oneLight: ol, sceneWB: nil, paper: pcode, asymDir: ad, twoPopGrain: tp,
                            acutanceMode: am, lensGlass: lg, devProcess: dp, sceneLight: sl)
        }
        let tok = nextToken()
        lane.films[key] = (tok, f)
        lane.filmOrder.append(key)
        return (tok, f)
    }

    private func openPhoto(path: String, settings: MacSettings, daylightGate: Bool,
                           anchorOverride: Double? = nil, updateCurrent: Bool = true,
                           cancelToken: UInt64 = 0, isCancelled: (() -> Bool)? = nil) throws -> OpenedMacPhoto {
        try checkCancelled(cancelToken, isCancelled)
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        var st = stat()
        guard stat(url.path, &st) == 0 else {
            throw Problem("Could not open \(url.lastPathComponent).")
        }
        let mtimeNS = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        let fsize = Int64(st.st_size)
        let isRaw = MacCatalog.shared.isRaw(url)
        let ext = url.pathExtension.lowercased()
        let tiffFlag = settings.wide_tiff && (ext == "tif" || ext == "tiff")
        let dgFlag = daylightGate && isRaw
        let hlVariant = isRaw ? settings.highlightVariant : nil
        let hrFlag = settings.useHighlightRecovery && isRaw && hlVariant == nil
        let noiseMode = isRaw ? settings.rawNoiseMode : 0
        let rbFlag = settings.raw_bradford && isRaw
        let lsMilli = isRaw ? max(0, min(1000, Int((settings.lens_shading * 1000).rounded()))) : 0
        let autoFlag = settings.auto_exposure && isRaw
        let key = PhotoCacheKey(
            path: url.path,
            mtimeNS: mtimeNS,
            size: fsize,
            wideTIFF: tiffFlag,
            daylightGate: dgFlag,
            highlightRecovery: hrFlag,
            rawNoiseMode: noiseMode,
            autoExposure: autoFlag,
            rawExposure: isRaw ? settings.raw_exposure : nil,
            rawProfileVersion: isRaw ? settings.raw_profile_version : nil,
            rawBradford: rbFlag,
            lensShadingMilli: lsMilli,
            highlightVariant: hlVariant
        )
        // Fast path: cache hit never contends on decodeLock.
        stateLock.lock()
        if let hit = photos[key] {
            if photoOrder.last != key {
                photoOrder.removeAll { $0 == key }
                photoOrder.append(key)
            }
            if updateCurrent && currentKey != key {
                currentKey = key
                lastRecipe = nil
            }
            stateLock.unlock()
            return hit
        }
        stateLock.unlock()

        decodeLock.lock()
        defer { decodeLock.unlock() }
        try checkCancelled(cancelToken, isCancelled)
        stateLock.lock()
        if let hit = photos[key] {
            if photoOrder.last != key {
                photoOrder.removeAll { $0 == key }
                photoOrder.append(key)
            }
            if updateCurrent && currentKey != key {
                currentKey = key
                lastRecipe = nil
            }
            stateLock.unlock()
            return hit
        }
        stateLock.unlock()

        if isRaw && fsize > (30 << 20) { trimNatives(keeping: nil, trimGPU: false) }
        let digest = try sha256File(url)
        try checkCancelled(cancelToken, isCancelled)
        let camProfile = (isRaw && !autoFlag && settings.raw_exposure == .camera)
            ? MacCameraExposure.profile(url, version: settings.raw_profile_version)
            : MacCameraExposure()
        let reqAnchor: Double?
        if !isRaw { reqAnchor = 0 }
        else if let anchorOverride { reqAnchor = anchorOverride }
        else if autoFlag { reqAnchor = nil }
        else if settings.raw_exposure == .linear { reqAnchor = 0 }
        else { reqAnchor = camProfile.anchor }
        let hlPack = hlVariant.map { MacCatalog.folder.appendingPathComponent($0 + ".fcv").path }
        let decoded = try MacRaster.read(
            url,
            anchor: reqAnchor,
            previewEdge: 1440,
            wideTIFF: tiffFlag,
            daylightGate: dgFlag,
            cameraCurve: camProfile.curve,
            highlightPack: hlPack,
            highlightRecovery: hrFlag,
            rawNoiseMode: noiseMode,
            rawBradford: rbFlag,
            lensShading: Double(lsMilli) / 1000.0
        )
        let working = decoded.scaled(1440)
        let native: MacRaster? = decoded.isNative ? decoded : nil
        let natTok: UInt64 = native != nil ? nextToken() : 0
        let entry = OpenedMacPhoto(
            key: key,
            url: url,
            digest: digest,
            isRaw: isRaw,
            cameraCurveActive: camProfile.curve != nil,
            working: working,
            native: native,
            nativeToken: natTok
        )
        stateLock.lock()
        photos[key] = entry
        photoOrder.removeAll { $0 == key }
        photoOrder.append(key)
        if updateCurrent {
            currentKey = key
            lastRecipe = nil
        }
        let protectedKey = currentKey
        while photoOrder.count > 8 {
            if let idx = photoOrder.firstIndex(where: { $0 != protectedKey && $0 != key }) {
                let old = photoOrder.remove(at: idx)
                photos.removeValue(forKey: old)
            } else {
                break
            }
        }
        stateLock.unlock()
        if updateCurrent {
            trimNatives(keeping: key, trimGPU: false)
        }
        return entry
    }

    private func ensureNative(_ photo: OpenedMacPhoto, settings: MacSettings, anchor: Double,
                              cancelToken: UInt64 = 0, isCancelled: (() -> Bool)? = nil) throws -> MacRaster {
        if let (nat, _) = photo.getNative() { return nat }
        if photo.working.isNative {
            let tok = nextToken()
            photo.setNative(photo.working, token: tok)
            return photo.working
        }
        try checkCancelled(cancelToken, isCancelled)
        trimNatives(keeping: photo.key, trimGPU: true)
        let camProfile = (photo.isRaw && !photo.key.autoExposure && settings.raw_exposure == .camera)
            ? MacCameraExposure.profile(photo.url, version: settings.raw_profile_version)
            : MacCameraExposure()
        let hlPack = photo.key.highlightVariant.map { MacCatalog.folder.appendingPathComponent($0 + ".fcv").path }
        let full = try MacRaster.read(
            photo.url,
            anchor: photo.isRaw ? anchor : 0,
            previewEdge: 0,
            wideTIFF: photo.key.wideTIFF,
            daylightGate: photo.key.daylightGate,
            cameraCurve: camProfile.curve,
            highlightPack: hlPack,
            highlightRecovery: photo.key.highlightRecovery,
            rawNoiseMode: photo.key.rawNoiseMode,
            rawBradford: photo.key.rawBradford,
            lensShading: Double(photo.key.lensShadingMilli) / 1000.0
        )
        let bytes = UInt64(full.count) * 12
        if bytes <= nativeBudget {
            photo.setNative(full, token: nextToken())
        }
        try checkCancelled(cancelToken, isCancelled)
        return full
    }

    private func resolve(_ photo: OpenedMacPhoto, settings inputSettings: MacSettings,
                         in lane: MacLaneResources) throws -> MacRecipe {
        var cfg = inputSettings
        if photo.isRaw {
            cfg.auto_exposure = photo.key.autoExposure
            cfg.raw_exposure = photo.key.rawExposure ?? cfg.raw_exposure
            cfg.raw_profile_version = photo.key.rawProfileVersion ?? cfg.raw_profile_version
            cfg.raw_bradford = photo.key.rawBradford
            cfg.lens_shading = Double(photo.key.lensShadingMilli) / 1000.0
            // The cache records effective cleanup. Copying it into the legacy
            // stock flag would change the revision for older negative releases.
            if cfg.stock.supportsNegativeFidelity {
                cfg.highlight_recovery = photo.key.highlightRecovery
            }
        }
        if cfg.one_light && !photo.isRaw { throw Problem("One-light mode requires a RAW photograph.") }
        if cfg.highlightVariant != nil && !photo.isRaw { throw Problem("15D highlight recovery requires a RAW photograph.") }
        let stock = cfg.stock
        let wb: [Double]? = (!cfg.one_light && stock.usesLabTiming && photo.isRaw && photo.key.daylightGate)
            ? canonicalWB(photo.working.sceneWB) : nil
        let model = cfg.rendererFor(sceneWB: wb)
        if !cfg.assist || cfg.material == "natural" {
            let dec = MacDecision()
            return MacRecipe(
                source: photo.digest,
                model: model,
                anchor: photo.working.anchor,
                settings: cfg,
                suggested: MacControls(),
                decision: dec,
                scene: nil,
                inputSummary: photo.summary(),
                sceneWB: wb
            )
        }
        var lockMask: Int32 = 0
        var manualVec = [0.0, 0.0, 0.0, 0.0]
        let activeManual = cfg.activeManual
        for (i, field) in MacControls.fields.enumerated() {
            if cfg.locks.contains(field) {
                lockMask |= Int32(1 << i)
                manualVec[i] = activeManual[field]
            }
        }
        let mKey = MeterCacheKey(
            photoKey: photo.key,
            subject: cfg.subject,
            stockID: stock.id,
            intent: cfg.intent,
            locksMask: lockMask,
            lockedValues: manualVec,
            oneLight: cfg.one_light,
            sceneWB: wb,
            paper: cfg.activePaper,
            asymmetricDir: cfg.useAsymmetricDir,
            devProcess: cfg.devProcessInt,
            sceneLight: cfg.sceneLightInt
        )
        stateLock.lock()
        let cachedMeter = meterCache[mKey]
        stateLock.unlock()
        if let (dec, sceneDict) = cachedMeter {
            return MacRecipe(
                source: photo.digest,
                model: model,
                anchor: photo.working.anchor,
                settings: cfg,
                suggested: dec.delta,
                decision: dec,
                scene: sceneDict,
                inputSummary: photo.summary(),
                sceneWB: wb
            )
        }
        let (_, film) = try obtainFilm(stock, in: lane, oneLight: cfg.one_light, sceneWB: wb, paper: cfg.activePaper,
                                       asymDir: cfg.useAsymmetricDir, twoPopGrain: cfg.useTwoPopGrain,
                                       acutanceMode: cfg.acutanceModeInt, lensGlass: cfg.lensGlassInt,
                                       devProcess: cfg.devProcessInt, sceneLight: cfg.sceneLightInt)
        var detectedFaces = photo.getFaces()
        if detectedFaces == nil && cfg.subject == nil {
            let computed = photo.working.faces()
            photo.setFaces(computed)
            detectedFaces = computed
        }
        let sceneHandle: MacSceneHandle
        if let hit = photo.getScene(for: cfg.subject) {
            sceneHandle = hit
        } else {
            let boxes = cfg.subject.map { $0 + [1.0] } ?? (detectedFaces ?? [])
            let count: Int32 = cfg.subject == nil ? Int32(boxes.count / 5) : -1
            let built = try MacSceneHandle(photo.working, boxes: boxes, count: count)
            photo.setScene(built, for: cfg.subject)
            sceneHandle = built
        }
        var out = [Double](repeating: 0, count: 11)
        var msg = [CChar](repeating: 0, count: 256)
        guard pad_meter_scene_ext(
            film.pointer, sceneHandle.pointer, cfg.intent, lockMask, manualVec,
            photo.isRaw ? 0 : 1, &out, &msg, 256
        ) == 1 else {
            throw Problem("Could not meter the photograph.")
        }
        let statusNames = ["hold", "apply", "abstain"]
        let sourceNames = ["scene", "user", "face"]
        let statusIdx = max(0, min(2, Int(out[7])))
        let sourceIdx = max(0, min(2, Int(out[6])))
        var dec = MacDecision()
        dec.delta = MacControls(film_ev: out[0], print_ev: out[1], warmth: out[2], tint: out[3])
        dec.gain = out[4]
        dec.risk = out[5]
        dec.source = sourceNames[sourceIdx]
        dec.status = statusNames[statusIdx]
        dec.reason = String(cString: msg)
        dec.highlightL = out[8]
        dec.minSubjectL = out[9]
        dec.subjectEV = out[10]
        var faceRects: [[Double]] = []
        if let rawFaces = detectedFaces {
            var i = 0
            while i + 4 < rawFaces.count {
                faceRects.append(Array(rawFaces[i..<(i + 4)]))
                i += 5
            }
        }
        let sceneDict: Object = [
            "subject_source": dec.source,
            "faces": faceRects,
        ]
        stateLock.lock()
        if meterCache.count >= 64 { meterCache.removeAll() }
        meterCache[mKey] = (dec, sceneDict)
        stateLock.unlock()
        return MacRecipe(
            source: photo.digest,
            model: model,
            anchor: photo.working.anchor,
            settings: cfg,
            suggested: dec.delta,
            decision: dec,
            scene: sceneDict,
            inputSummary: photo.summary(),
            sceneWB: wb
        )
    }

    private func renderControls(recipe: MacRecipe, film: MacFilm, width: Int, height: Int,
                                nativeMaxEdge: Int) throws -> ([Double], Int32) {
        let cfg = recipe.settings
        let stock = cfg.stock
        if let ptr = film.pointer {
            var lbMat: [Float]? = nil
            if stock.slide && cfg.lightbox {
                guard let mat = stock.lightbox?.matrix, mat.count == 9 else {
                    throw Problem("Missing lightbox calibration.")
                }
                lbMat = mat
            }
            if let lbMat {
                _ = pad_stock_set_output_space(ptr, cfg.outputSpaceInt, lbMat)
            } else {
                _ = pad_stock_set_output_space(ptr, cfg.outputSpaceInt, nil)
            }
            if let burn = cfg.activeEnlargerBurn {
                let b10 = burn.params10
                _ = pad_stock_set_enlarger_burn(ptr, b10)
            } else {
                _ = pad_stock_set_enlarger_burn(ptr, nil)
            }
            if stock.isBW {
                _ = pad_stock_set_bw_paper_split(
                    ptr, cfg.effectiveBWGrade, cfg.bwToneInt,
                    cfg.isBWSplitGrade ? 1 : 0, cfg.bw_split_soft ?? 0.0, cfg.bw_split_hard ?? 0.0
                )
            }
        }
        let fin = cfg.finish
        let totals = recipe.final
        var grain = fin.grain
        let areaScale = cfg.areaScale
        if let ptr = film.pointer, areaScale > 0, grain > 0, nativeMaxEdge > max(width, height) {
            let gain = pad_preview_gain(ptr, fin.gate_mm, Int32(nativeMaxEdge), Int32(max(width, height)))
            grain = min(2.0, grain * gain)
        }
        let controls = [
            totals.film_ev,
            stock.hasPaper ? totals.print_ev : 0.0,
            stock.isBW ? 0.0 : totals.warmth,
            stock.isBW ? 0.0 : totals.tint,
            grain,
            fin.halation,
            fin.diffusion,
            fin.gate_mm,
            areaScale,
        ]
        var filter: Int32 = 0
        if stock.isBW, let bf = cfg.bw_filter {
            filter = bf.filterSlot
        } else if !stock.isDigital, let lens = cfg.activeFilter {
            guard let idx = MacCatalog.shared.lenses.firstIndex(of: lens) else {
                throw Problem("Missing lens filter.")
            }
            filter = Int32(idx + 1)
        }
        return (controls, filter)
    }

    private func renderRaster(_ raster: MacRaster, recipe: MacRecipe, photo: OpenedMacPhoto,
                              in lane: MacLaneResources, edgeKey: Int?, uncropped: Bool,
                              cancelToken: UInt64 = 0, isCancelled: (() -> Bool)? = nil,
                              backends: inout Set<String>) throws -> MacRGBA16 {
        try checkCancelled(cancelToken, isCancelled)
        let cfg = recipe.settings
        let stock = cfg.stock
        let (_, film) = try obtainFilm(
            stock,
            in: lane,
            virtual: cfg.virtual,
            oneLight: cfg.one_light,
            sceneWB: recipe.sceneWB,
            paper: cfg.activePaper,
            variantID: cfg.independentVariant,
            asymDir: cfg.useAsymmetricDir,
            twoPopGrain: cfg.useTwoPopGrain,
            acutanceMode: cfg.acutanceModeInt,
            lensGlass: cfg.lensGlassInt,
            devProcess: cfg.devProcessInt,
            sceneLight: cfg.sceneLightInt
        )
        let nativeMax = max(photo.working.nativeWidth, photo.working.nativeHeight)
        let (controls, filter) = try renderControls(
            recipe: recipe, film: film, width: raster.w, height: raster.h, nativeMaxEdge: nativeMax
        )
        let activeScan = cfg.activeScan
        var surface: MacRGBA16
        if let variant = film.variant {
            var data = Data(count: raster.count * 8)
            let ok: Int32 = data.withUnsafeMutableBytes { buf in
                let dst = buf.bindMemory(to: UInt16.self).baseAddress!
                if let activeScan {
                    let params = activeScan.params28()
                    return pad_variant_render_scan(
                        variant, raster.data, nil, Int32(raster.w), Int32(raster.h),
                        0, 0, Int32(raster.w), Int32(raster.h), Int32(raster.w), Int32(raster.h),
                        controls, cfg.finish.seed, filter, cfg.lightbox ? 1 : 0, params, cancelToken, dst
                    )
                }
                return pad_variant_render(
                    variant, raster.data, nil, Int32(raster.w), Int32(raster.h),
                    0, 0, Int32(raster.w), Int32(raster.h), Int32(raster.w), Int32(raster.h),
                    controls, cfg.finish.seed, filter, cfg.lightbox ? 1 : 0, cancelToken, dst
                )
            }
            if ok == 2 { throw CancellationError() }
            guard ok == 1 else { throw Problem("Could not develop this film version.") }
            backends.insert("cpu")
            surface = MacRGBA16(w: raster.w, h: raster.h, data: data)
        } else if let edgeKey,
                  activeScan?.hasDetail != true,
                  let gpu = lane.metalPreview(photoKey: photo.key, edge: edgeKey, raster: raster),
                  let bytes = gpu.renderRGBA16(film, controls: controls, seed: cfg.finish.seed, filter: filter, scan: activeScan) {
            backends.insert("metal")
            surface = MacRGBA16(w: raster.w, h: raster.h, data: bytes, outputSpace: cfg.outputSpaceInt)
        } else {
            let out = MacRaster(raster.w, raster.h)
            let ok: Int32
            if let activeScan {
                let params = activeScan.params28()
                ok = pad_render_scan(film.pointer, raster.data, Int32(raster.w), Int32(raster.h),
                                     controls, cfg.finish.seed, filter, params, out.data)
            } else {
                ok = pad_render(film.pointer, raster.data, Int32(raster.w), Int32(raster.h),
                                controls, cfg.finish.seed, filter, out.data)
            }
            guard ok == 1 else { throw Problem("The print could not be developed.") }
            backends.insert("cpu")
            let finalLinear = uncropped ? out : out.cropped(crop: cfg.crop, geometry: cfg.geometry)
            return MacRGBA16(w: finalLinear.w, h: finalLinear.h,
                             data: finalLinear.encodeRGBA16(outputSpace: cfg.outputSpaceInt),
                             outputSpace: cfg.outputSpaceInt)
        }
        if !uncropped {
            surface = surface.cropped(crop: cfg.crop, geometry: cfg.geometry)
        }
        return surface
    }

    private func renderSubregion(native: MacRaster, srcTok: UInt64,
                                 rx: Int, ry: Int, rw: Int, rh: Int, dstW: Int, dstH: Int,
                                 film: MacFilm, stockTok: UInt64, cfg: MacSettings,
                                 controls: [Double], filter: Int32,
                                 cancelToken: UInt64, isCancelled: (() -> Bool)?,
                                 backends: inout Set<String>) throws -> Data {
        try checkCancelled(cancelToken, isCancelled)
        let activeScan = cfg.activeScan
        var out = Data(count: dstW * dstH * 8)
        var status: Int32 = 0
        if let variant = film.variant {
            status = out.withUnsafeMutableBytes { buf in
                let dst = buf.bindMemory(to: UInt16.self).baseAddress!
                if let activeScan {
                    let params = activeScan.params28()
                    return pad_variant_render_scan(
                        variant, native.data, nil, Int32(native.w), Int32(native.h),
                        Int32(rx), Int32(ry), Int32(rw), Int32(rh), Int32(dstW), Int32(dstH),
                        controls, cfg.finish.seed, filter, cfg.lightbox ? 1 : 0, params, cancelToken, dst
                    )
                }
                return pad_variant_render(
                    variant, native.data, nil, Int32(native.w), Int32(native.h),
                    Int32(rx), Int32(ry), Int32(rw), Int32(rh), Int32(dstW), Int32(dstH),
                    controls, cfg.finish.seed, filter, cfg.lightbox ? 1 : 0, cancelToken, dst
                )
            }
            if status == 2 { throw CancellationError() }
            if status == 1 {
                backends.insert("cpu")
                return out
            }
            throw Problem("Could not develop this film version.")
        }
        let useMetal = ProcessInfo.processInfo.environment["FC_METAL"] != "0" && activeScan?.hasDetail != true
        if useMetal {
            status = out.withUnsafeMutableBytes { buf in
                let dst = buf.bindMemory(to: UInt16.self).baseAddress!
                if let activeScan {
                    let params = activeScan.params28()
                    return pad_gpu_render_subregion_scan(
                        native.data, nil, Int32(native.w), Int32(native.h), srcTok,
                        Int32(rx), Int32(ry), Int32(rw), Int32(rh), Int32(dstW), Int32(dstH),
                        film.pointer, stockTok, controls, cfg.finish.seed, filter, params, cancelToken, dst
                    )
                }
                return pad_gpu_render_subregion(
                    native.data, nil, Int32(native.w), Int32(native.h), srcTok,
                    Int32(rx), Int32(ry), Int32(rw), Int32(rh), Int32(dstW), Int32(dstH),
                    film.pointer, stockTok, controls, cfg.finish.seed, filter, cancelToken, dst
                )
            }
            if status == 2 { throw CancellationError() }
            if status == 1 {
                backends.insert("metal")
                return out
            }
        }
        try checkCancelled(cancelToken, isCancelled)
        let params = activeScan?.params28()
        status = out.withUnsafeMutableBytes { buf in
            let dst = buf.bindMemory(to: UInt16.self).baseAddress!
            return pad_cpu_render_subregion_scan(
                native.data, nil, Int32(native.w), Int32(native.h),
                Int32(rx), Int32(ry), Int32(rw), Int32(rh), Int32(dstW), Int32(dstH),
                film.pointer, controls, cfg.finish.seed, filter, params, cancelToken, dst
            )
        }
        if status == 2 { throw CancellationError() }
        guard status == 1 else { throw Problem("The print could not be developed.") }
        backends.insert("cpu")
        return out
    }

    private func renderPreview(_ photo: OpenedMacPhoto, recipe: MacRecipe, in lane: MacLaneResources,
                               edge: Int, settled: Bool, uncropped: Bool,
                               cancelToken: UInt64 = 0, isCancelled: (() -> Bool)? = nil,
                               backends: inout Set<String>) throws -> MacRGBA16 {
        try checkCancelled(cancelToken, isCancelled)
        if !settled {
            let disp = photo.displayRaster(edge: edge)
            return try renderRaster(disp, recipe: recipe, photo: photo, in: lane, edgeKey: edge,
                                    uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                    backends: &backends)
        }
        let native = try ensureNative(photo, settings: recipe.settings, anchor: recipe.anchor,
                                      cancelToken: cancelToken, isCancelled: isCancelled)
        let cfg = recipe.settings
        let stock = cfg.stock
        let (stockTok, film) = try obtainFilm(
            stock,
            in: lane,
            virtual: cfg.virtual,
            oneLight: cfg.one_light,
            sceneWB: recipe.sceneWB,
            paper: cfg.activePaper,
            variantID: cfg.independentVariant,
            asymDir: cfg.useAsymmetricDir,
            twoPopGrain: cfg.useTwoPopGrain,
            acutanceMode: cfg.acutanceModeInt,
            lensGlass: cfg.lensGlassInt,
            devProcess: cfg.devProcessInt,
            sceneLight: cfg.sceneLightInt
        )
        let (controls, filter) = try renderControls(
            recipe: recipe, film: film, width: native.w, height: native.h,
            nativeMaxEdge: max(native.w, native.h)
        )
        let srcTok = photo.nativeTokenIfMatching(native)
        if !uncropped, let geom = cfg.geometry?.canonical {
            let framedRect = Framing(cfg.crop).pixels(CGSize(width: native.w, height: native.h), geometry: geom)
            let fw = max(1, Int(framedRect.width)), fh = max(1, Int(framedRect.height))
            var ox: Int32 = 0, oy: Int32 = 0, ow: Int32 = 0, oh: Int32 = 0
            if let crop = cfg.crop {
                crop.withUnsafeBufferPointer { cp in
                    pad_frame_source_bounds(Int32(native.w), Int32(native.h), cp.baseAddress,
                                            Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                            0, 0, Int32(fw), Int32(fh),
                                            &ox, &oy, &ow, &oh)
                }
            } else {
                pad_frame_source_bounds(Int32(native.w), Int32(native.h), nil,
                                        Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                        0, 0, Int32(fw), Int32(fh),
                                        &ox, &oy, &ow, &oh)
            }
            let sx = Int(ox), sy = Int(oy), sw = Int(ow), sh = Int(oh)
            let ratio = Double(edge) / Double(max(fw, fh))
            let sFullW: Int, sFullH: Int, sOriginX: Int, sOriginY: Int, dstW: Int, dstH: Int, outW: Int, outH: Int
            if ratio >= 1 {
                sFullW = native.w; sFullH = native.h
                sOriginX = sx; sOriginY = sy
                dstW = sw; dstH = sh
                outW = fw; outH = fh
            } else {
                sFullW = max(1, Int((Double(native.w) * ratio).rounded(.toNearestOrEven)))
                sFullH = max(1, Int((Double(native.h) * ratio).rounded(.toNearestOrEven)))
                sOriginX = min(sFullW - 1, max(0, Int((Double(sx) * ratio).rounded(.toNearestOrEven))))
                sOriginY = min(sFullH - 1, max(0, Int((Double(sy) * ratio).rounded(.toNearestOrEven))))
                dstW = max(1, min(sFullW - sOriginX, Int((Double(sw) * ratio).rounded(.toNearestOrEven))))
                dstH = max(1, min(sFullH - sOriginY, Int((Double(sh) * ratio).rounded(.toNearestOrEven))))
                let scaledFramed = Framing(cfg.crop).pixels(CGSize(width: sFullW, height: sFullH), geometry: geom)
                outW = max(1, Int(scaledFramed.width))
                outH = max(1, Int(scaledFramed.height))
            }
            let rawTile = try renderSubregion(
                native: native, srcTok: srcTok,
                rx: sx, ry: sy, rw: sw, rh: sh, dstW: dstW, dstH: dstH,
                film: film, stockTok: stockTok, cfg: cfg, controls: controls, filter: filter,
                cancelToken: cancelToken, isCancelled: isCancelled, backends: &backends
            )
            try checkCancelled(cancelToken, isCancelled)
            var transformed = Data(count: outW * outH * 8)
            rawTile.withUnsafeBytes { srcBuf in
                transformed.withUnsafeMutableBytes { dstBuf in
                    let src = srcBuf.bindMemory(to: UInt16.self).baseAddress!
                    let dst = dstBuf.bindMemory(to: UInt16.self).baseAddress!
                    if let crop = cfg.crop {
                        crop.withUnsafeBufferPointer { cp in
                            pad_frame_geometry_u16(src, Int32(dstW), Int32(dstH), Int32(sOriginX), Int32(sOriginY),
                                                   Int32(sFullW), Int32(sFullH), cp.baseAddress,
                                                   Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                                   0, 0, Int32(outW), Int32(outH), dst)
                        }
                    } else {
                        pad_frame_geometry_u16(src, Int32(dstW), Int32(dstH), Int32(sOriginX), Int32(sOriginY),
                                               Int32(sFullW), Int32(sFullH), nil,
                                               Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                               0, 0, Int32(outW), Int32(outH), dst)
                    }
                }
            }
            return MacRGBA16(w: outW, h: outH, data: transformed, outputSpace: cfg.outputSpaceInt)
        }
        let cropRect = uncropped
            ? CGRect(x: 0, y: 0, width: native.w, height: native.h)
            : Framing(cfg.crop).pixels(CGSize(width: native.w, height: native.h))
        let rx = max(0, Int(cropRect.minX))
        let ry = max(0, Int(cropRect.minY))
        let rw = max(1, min(native.w - rx, Int(cropRect.width)))
        let rh = max(1, min(native.h - ry, Int(cropRect.height)))
        let ratio = Double(edge) / Double(max(rw, rh))
        let dstW = ratio >= 1 ? rw : max(1, Int((Double(rw) * ratio).rounded(.toNearestOrEven)))
        let dstH = ratio >= 1 ? rh : max(1, Int((Double(rh) * ratio).rounded(.toNearestOrEven)))
        let out = try renderSubregion(
            native: native, srcTok: srcTok,
            rx: rx, ry: ry, rw: rw, rh: rh, dstW: dstW, dstH: dstH,
            film: film, stockTok: stockTok, cfg: cfg, controls: controls, filter: filter,
            cancelToken: cancelToken, isCancelled: isCancelled, backends: &backends
        )
        return MacRGBA16(w: dstW, h: dstH, data: out, outputSpace: cfg.outputSpaceInt)
    }

    private func renderDetailTile(_ photo: OpenedMacPhoto, recipe: MacRecipe, in lane: MacLaneResources,
                                  point: [Double], viewport: [Int],
                                  cancelToken: UInt64 = 0, isCancelled: (() -> Bool)? = nil,
                                  backends: inout Set<String>) throws -> (MacRGBA16, [Int]) {
        guard viewport.count == 2,
              (1...4096).contains(viewport[0]), (1...4096).contains(viewport[1]) else {
            throw Problem("Invalid inspection size.")
        }
        let native = try ensureNative(photo, settings: recipe.settings, anchor: recipe.anchor,
                                      cancelToken: cancelToken, isCancelled: isCancelled)
        let cfg = recipe.settings
        let geom = cfg.geometry?.canonical
        let framedRect = Framing(cfg.crop).pixels(CGSize(width: native.w, height: native.h), geometry: geom)
        let left = Int(framedRect.minX), top = Int(framedRect.minY)
        let fw = max(1, Int(framedRect.width)), fh = max(1, Int(framedRect.height))
        let px = point.count >= 2 ? point[0] : 0.5
        let py = point.count >= 2 ? point[1] : 0.5
        let cw = min(fw, viewport[0]), ch = min(fh, viewport[1])
        let x0 = max(0, min(fw - cw, Int((Double(fw) * px - Double(cw) * 0.5).rounded())))
        let y0 = max(0, min(fh - ch, Int((Double(fh) * py - Double(ch) * 0.5).rounded())))
        let region = [x0, y0, cw, ch]

        var sx = left + x0, sy = top + y0, sw = cw, sh = ch
        if let geom {
            var ox: Int32 = 0, oy: Int32 = 0, ow: Int32 = 0, oh: Int32 = 0
            if let crop = cfg.crop {
                crop.withUnsafeBufferPointer { cp in
                    pad_frame_source_bounds(Int32(native.w), Int32(native.h), cp.baseAddress,
                                            Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                            Int32(x0), Int32(y0), Int32(cw), Int32(ch),
                                            &ox, &oy, &ow, &oh)
                }
            } else {
                pad_frame_source_bounds(Int32(native.w), Int32(native.h), nil,
                                        Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                        Int32(x0), Int32(y0), Int32(cw), Int32(ch),
                                        &ox, &oy, &ow, &oh)
            }
            sx = Int(ox); sy = Int(oy); sw = Int(ow); sh = Int(oh)
        }

        let stock = cfg.stock
        let (stockTok, film) = try obtainFilm(
            stock,
            in: lane,
            virtual: cfg.virtual,
            oneLight: cfg.one_light,
            sceneWB: recipe.sceneWB,
            paper: cfg.activePaper,
            variantID: cfg.independentVariant,
            asymDir: cfg.useAsymmetricDir,
            twoPopGrain: cfg.useTwoPopGrain,
            acutanceMode: cfg.acutanceModeInt,
            lensGlass: cfg.lensGlassInt,
            devProcess: cfg.devProcessInt,
            sceneLight: cfg.sceneLightInt
        )
        let (controls, filter) = try renderControls(
            recipe: recipe, film: film, width: native.w, height: native.h,
            nativeMaxEdge: max(native.w, native.h)
        )
        let srcTok = photo.nativeTokenIfMatching(native)
        let rawTile = try renderSubregion(
            native: native, srcTok: srcTok,
            rx: sx, ry: sy, rw: sw, rh: sh, dstW: sw, dstH: sh,
            film: film, stockTok: stockTok, cfg: cfg, controls: controls, filter: filter,
            cancelToken: cancelToken, isCancelled: isCancelled, backends: &backends
        )
        try checkCancelled(cancelToken, isCancelled)
        if let geom {
            var transformed = Data(count: cw * ch * 8)
            rawTile.withUnsafeBytes { srcBuf in
                transformed.withUnsafeMutableBytes { dstBuf in
                    let src = srcBuf.bindMemory(to: UInt16.self).baseAddress!
                    let dst = dstBuf.bindMemory(to: UInt16.self).baseAddress!
                    if let crop = cfg.crop {
                        crop.withUnsafeBufferPointer { cp in
                            pad_frame_geometry_u16(src, Int32(sw), Int32(sh), Int32(sx), Int32(sy),
                                                   Int32(native.w), Int32(native.h), cp.baseAddress,
                                                   Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                                   Int32(x0), Int32(y0), Int32(cw), Int32(ch), dst)
                        }
                    } else {
                        pad_frame_geometry_u16(src, Int32(sw), Int32(sh), Int32(sx), Int32(sy),
                                               Int32(native.w), Int32(native.h), nil,
                                               Int32(geom.rotate), geom.flip_h ? 1 : 0, geom.flip_v ? 1 : 0, geom.angle,
                                               Int32(x0), Int32(y0), Int32(cw), Int32(ch), dst)
                    }
                }
            }
            return (MacRGBA16(w: cw, h: ch, data: transformed, outputSpace: cfg.outputSpaceInt), region)
        }
        return (MacRGBA16(w: cw, h: ch, data: rawTile, outputSpace: cfg.outputSpaceInt), region)
    }

    private func obtainPregamut(_ photo: OpenedMacPhoto, recipe: MacRecipe, in lane: MacLaneResources,
                                edge: Int, uncropped: Bool) throws -> MacRaster {
        let cfg = recipe.settings
        let burnTag = cfg.activeEnlargerBurn?.params10.map { String(format: "%.4f", $0) }.joined(separator: ",") ?? ""
        let key = "\(edge)#\(recipe.model)#\(recipe.final.vector)#\(cfg.finish.grain)#\(cfg.finish.halation)#\(cfg.finish.diffusion)#\(cfg.finish.gate_mm)#\(cfg.finish.seed)#\(uncropped)#\(cfg.crop ?? [])#\(cfg.geometry?.rotate ?? 0)#\(cfg.geometry?.angle ?? 0)#\(cfg.geometry?.flip_h ?? false)#\(cfg.geometry?.flip_v ?? false)#\(burnTag)"
        if let cached = photo.getScanPregamut(key: key) { return cached }
        let disp = photo.displayRaster(edge: edge)
        let stock = cfg.stock
        let (_, film) = try obtainFilm(
            stock,
            in: lane,
            virtual: cfg.virtual,
            oneLight: cfg.one_light,
            sceneWB: recipe.sceneWB,
            paper: cfg.activePaper,
            variantID: cfg.independentVariant,
            asymDir: cfg.useAsymmetricDir,
            twoPopGrain: cfg.useTwoPopGrain,
            acutanceMode: cfg.acutanceModeInt,
            lensGlass: cfg.lensGlassInt,
            devProcess: cfg.devProcessInt,
            sceneLight: cfg.sceneLightInt
        )
        let (controls, filter) = try renderControls(
            recipe: recipe, film: film, width: disp.w, height: disp.h,
            nativeMaxEdge: max(photo.working.nativeWidth, photo.working.nativeHeight)
        )
        let rawPre = MacRaster(disp.w, disp.h)
        let ok: Int32
        if let variant = film.variant {
            ok = pad_variant_render_pregamut(
                variant, disp.data, Int32(disp.w), Int32(disp.h),
                controls, cfg.finish.seed, filter, cfg.lightbox ? 1 : 0, rawPre.data
            )
        } else {
            ok = pad_render_pregamut(
                film.pointer, disp.data, Int32(disp.w), Int32(disp.h),
                controls, cfg.finish.seed, filter, rawPre.data
            )
        }
        guard ok == 1 else { throw Problem("Could not analyze the finished image.") }
        let pregamut: MacRaster
        if !uncropped, let geom = cfg.geometry?.canonical {
            let rect = Framing(cfg.crop).pixels(CGSize(width: rawPre.w, height: rawPre.h), geometry: geom)
            let cw = max(1, Int(rect.width)), ch = max(1, Int(rect.height))
            let transformed = MacRaster(cw, ch)
            if let crop = cfg.crop {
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
        } else if !uncropped, let crop = cfg.crop {
            let rect = Framing(crop).pixels(CGSize(width: rawPre.w, height: rawPre.h))
            let x0 = max(0, min(rawPre.w - 1, Int(rect.minX)))
            let y0 = max(0, min(rawPre.h - 1, Int(rect.minY)))
            let cw = max(1, min(rawPre.w - x0, Int(rect.width)))
            let ch = max(1, min(rawPre.h - y0, Int(rect.height)))
            let cropped = MacRaster(cw, ch)
            for row in 0..<ch {
                cropped.data.advanced(by: row * cw * 3)
                    .update(from: rawPre.data.advanced(by: ((y0 + row) * rawPre.w + x0) * 3), count: cw * 3)
            }
            pregamut = cropped
        } else {
            pregamut = rawPre
        }
        photo.setScanPregamut(key: key, raster: pregamut)
        return pregamut
    }

    private func computeScanClippingAndScopes(pregamut: MacRaster, activeScan: ScanFinish?,
                                              isNeutral: Bool, includeScopes: Bool,
                                              cropped: Bool, settled: Bool) throws -> (Object, Object?) {
        var clipOut = [Float](repeating: 0, count: 10)
        let activeParams = activeScan?.params28()
        let clipOk: Int32 = activeParams != nil
            ? pad_scan_clipping_stats(pregamut.data, Int32(pregamut.count), activeParams, &clipOut)
            : pad_scan_clipping_stats(pregamut.data, Int32(pregamut.count), nil, &clipOut)
        guard clipOk == 1 else { throw Problem("Could not measure clipping.") }

        var finalRaster: MacRaster? = nil
        if includeScopes || activeScan?.hasDetail == true {
            let copy = MacRaster(pregamut.w, pregamut.h)
            copy.data.update(from: pregamut.data, count: pregamut.count * 3)
            if let params = activeParams {
                guard pad_scan_apply_linear(copy.data, Int32(copy.w), Int32(copy.h), params, 1) == 1 else {
                    throw Problem("Could not evaluate Finish scopes.")
                }
            } else if !isNeutral {
                let ident = ScanFinish.identity.params28()
                guard pad_scan_apply_linear(copy.data, Int32(copy.w), Int32(copy.h), ident, 1) == 1 else {
                    throw Problem("Could not evaluate Finish scopes.")
                }
            }
            finalRaster = copy
        }

        var clipDict: Object = [
            "input_low_pct": Double(clipOut[0]),
            "input_high_pct": Double(clipOut[1]),
            "output_low_pct": Double(clipOut[2]),
            "output_high_pct": Double(clipOut[3]),
            "r_low_pct": Double(clipOut[4]),
            "g_low_pct": Double(clipOut[5]),
            "b_low_pct": Double(clipOut[6]),
            "r_high_pct": Double(clipOut[7]),
            "g_high_pct": Double(clipOut[8]),
            "b_high_pct": Double(clipOut[9]),
        ]
        if activeScan?.hasDetail == true, let fin = finalRaster {
            let epsLo: Float = 0.002, epsHi: Float = 0.998
            var outLo = 0, outHi = 0, rLo = 0, gLo = 0, bLo = 0, rHi = 0, gHi = 0, bHi = 0
            let n = fin.count, p = fin.data
            for i in 0..<n {
                let r = p[3 * i], g = p[3 * i + 1], b = p[3 * i + 2]
                let rl = r <= epsLo, gl = g <= epsLo, bl = b <= epsLo
                let rh = r >= epsHi, gh = g >= epsHi, bh = b >= epsHi
                if rl { rLo += 1 }; if gl { gLo += 1 }; if bl { bLo += 1 }
                if rh { rHi += 1 }; if gh { gHi += 1 }; if bh { bHi += 1 }
                if rl || gl || bl { outLo += 1 }
                if rh || gh || bh { outHi += 1 }
            }
            let inv = 100.0 / Double(max(1, n))
            clipDict["output_low_pct"] = Double(outLo) * inv
            clipDict["output_high_pct"] = Double(outHi) * inv
            clipDict["r_low_pct"] = Double(rLo) * inv
            clipDict["g_low_pct"] = Double(gLo) * inv
            clipDict["b_low_pct"] = Double(bLo) * inv
            clipDict["r_high_pct"] = Double(rHi) * inv
            clipDict["g_high_pct"] = Double(gHi) * inv
            clipDict["b_high_pct"] = Double(bHi) * inv
        }

        guard includeScopes, let fin = finalRaster else { return (clipDict, nil) }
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
        let ok = pad_scan_scopes(
            fin.data, pregamut.data, Int32(fin.w), Int32(fin.h), activeParams,
            &histR, &histG, &histB, &histL, &histIn,
            &wfLuma, &wfR, &wfG, &wfB, &vecGrid, &zoneCasts
        )
        guard ok == 1 else { throw Problem("Could not compute Finish scopes.") }
        let scopesDict: Object = [
            "input_label": "Output · sRGB",
            "scope_label": cropped ? "Crop" : "Frame",
            "status_label": settled ? "Settled" : "Draft",
            "bins": 64,
            "hist_r": histR.map(Double.init),
            "hist_g": histG.map(Double.init),
            "hist_b": histB.map(Double.init),
            "hist_luma": histL.map(Double.init),
            "hist_input": histIn.map(Double.init),
            "clipping": clipDict,
            "wf_cols": 64,
            "wf_rows": 32,
            "wf_luma": wfLuma.map(Double.init),
            "wf_r": wfR.map(Double.init),
            "wf_g": wfG.map(Double.init),
            "wf_b": wfB.map(Double.init),
            "vec_size": 40,
            "vec_grid": vecGrid.map(Double.init),
            "color_by_brightness": [
                "shadows": ["cb": Double(zoneCasts[0]), "cr": Double(zoneCasts[1])],
                "midtones": ["cb": Double(zoneCasts[2]), "cr": Double(zoneCasts[3])],
                "highlights": ["cb": Double(zoneCasts[4]), "cr": Double(zoneCasts[5])],
            ],
        ]
        return (clipDict, scopesDict)
    }

    private func runExport(photo: OpenedMacPhoto, recipe: MacRecipe, in lane: MacLaneResources,
                           request: Object) throws -> Object {
        guard let targetStr = request["target"] as? String, !targetStr.isEmpty else {
            throw Problem("Missing export destination.")
        }
        let dest = URL(fileURLWithPath: (targetStr as NSString).expandingTildeInPath).standardizedFileURL
        let ext = dest.pathExtension.lowercased()
        let formatType: UTType
        switch ext {
        case "png": formatType = .png
        case "jpg", "jpeg": formatType = .jpeg
        case "tif", "tiff": formatType = .tiff
        default: throw Problem("Select PNG, JPEG or TIFF.")
        }
        let sidecar = (request["sidecar"] as? Bool) ?? true
        let outputEdge = (request["output_edge"] as? NSNumber)?.intValue ?? 0
        let jpegQuality = (request["jpeg_quality"] as? NSNumber)?.intValue ?? 96
        let preserveMetadata = (request["preserve_metadata"] as? Bool) ?? true
        let accelerated = ((request["accelerated"] as? Bool) ?? false) && recipe.settings.virtual == nil
        guard (0...20000).contains(outputEdge) else { throw Problem("Invalid output long edge.") }
        guard (60...100).contains(jpegQuality) else { throw Problem("JPEG quality must be between 60 and 100.") }

        let sideURL = dest.deletingLastPathComponent().appendingPathComponent(dest.lastPathComponent + ".film.json")
        let fm = FileManager.default
        let sourceReal = photo.url.resolvingSymlinksInPath().path
        for candidate in (sidecar ? [dest, sideURL] : [dest]) {
            if candidate.resolvingSymlinksInPath().path == sourceReal {
                throw Problem("Choose a destination separate from the original.")
            }
            if fm.fileExists(atPath: candidate.path) {
                throw Problem("\(candidate.lastPathComponent) already exists.")
            }
        }
        let liveDigest = try sha256File(photo.url)
        if let expectedSHA = request["expected_sha256"] as? String, !expectedSHA.isEmpty, liveDigest != expectedSHA {
            throw Problem("SOURCE_IDENTITY_CHANGED: Original ‘\(photo.url.lastPathComponent)’ changed since queuing.")
        }
        guard liveDigest == recipe.source else {
            throw Problem("SOURCE_IDENTITY_CHANGED: Original changed since editing.")
        }

        var exportRecipe = recipe
        if formatType == .jpeg && exportRecipe.settings.output_space?.isHDR == true {
            exportRecipe.settings.output_space = .displayP3
        }
        let native = try ensureNative(photo, settings: exportRecipe.settings, anchor: exportRecipe.anchor)
        var backends = Set<String>()
        let surface = try renderRaster(native, recipe: exportRecipe, photo: photo, in: lane, edgeKey: nil,
                                       uncropped: false, backends: &backends)
        var cg = try surface.cgImage()
        if outputEdge > 0 && max(cg.width, cg.height) > outputEdge {
            cg = ExportMetadata.resizeCGImage(cg, maxEdge: outputEdge)
        }
        let outW = cg.width, outH = cg.height
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stagingDir = dest.deletingLastPathComponent().appendingPathComponent(".fc-export-\(UUID().uuidString)")
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let stagedImage = stagingDir.appendingPathComponent(dest.lastPathComponent)
        let stagedSidecar = stagingDir.appendingPathComponent(sideURL.lastPathComponent)
        let isWide = recipe.settings.outputSpaceInt > 0
        let exportSpaceName: String = {
            if let cs = recipe.settings.output_space, recipe.settings.material != "neutral" {
                if cs.isHDR && formatType == .jpeg { return "Display P3" }
                return cs.exportSpaceName
            }
            return "sRGB"
        }()
        try autoreleasepool {
            guard let dst = CGImageDestinationCreateWithURL(stagedImage as CFURL, formatType.identifier as CFString, 1, nil) else {
                throw Problem("Could not create export file.")
            }
            let props = ExportMetadata.destinationProperties(
                from: photo.url,
                outputWidth: outW,
                outputHeight: outH,
                isJPEG: formatType == .jpeg,
                jpegQuality: jpegQuality,
                preserveMetadata: preserveMetadata,
                colorSpaceTag: isWide ? 65535 : 1
            )
            CGImageDestinationAddImage(dst, cg, props as CFDictionary)
            guard CGImageDestinationFinalize(dst) else {
                throw Problem("Could not save the print. Check available space.")
            }
        }
        let exportedSHA = try sha256File(stagedImage)
        var exportMeta: Object = [
            "width": outW,
            "height": outH,
            "space": exportSpaceName,
            "sha256": exportedSHA,
            "edge": 0,
            "accelerated": accelerated,
            "implementation_sha256": recipe.settings.implementationFor(sceneWB: recipe.sceneWB, accelerated: accelerated),
        ]
        if outputEdge > 0 { exportMeta["output_edge"] = outputEdge }
        if formatType == .jpeg && jpegQuality != 96 { exportMeta["jpeg_quality"] = jpegQuality }
        if !preserveMetadata { exportMeta["preserve_metadata"] = false }

        if sidecar {
            var recipeDict = recipe.asDict()
            recipeDict["export"] = exportMeta
            var jsonData = try JSONSerialization.data(withJSONObject: recipeDict, options: [.prettyPrinted, .sortedKeys])
            jsonData.append(0x0A)
            try jsonData.write(to: stagedSidecar, options: .atomic)
        }

        var installed: [URL] = []
        do {
            if sidecar {
                guard link(stagedSidecar.path, sideURL.path) == 0 else {
                    throw Problem("Could not publish recipe file \(sideURL.lastPathComponent).")
                }
                installed.append(sideURL)
            }
            guard link(stagedImage.path, dest.path) == 0 else {
                throw Problem("Could not publish export file \(dest.lastPathComponent).")
            }
            installed.append(dest)
        } catch {
            for u in installed { try? fm.removeItem(at: u) }
            throw error
        }
        if request["atomic"] as? Bool == true {
            return ["image": dest.path, "sidecar": sidecar ? sideURL.path : NSNull()]
        }
        return exportMeta
    }

    private func measureLightingGroups(_ request: Object, in lane: MacLaneResources,
                                       cancelToken: UInt64, isCancelled: (() -> Bool)?) throws -> [Object] {
        let items = request["frames"] as? [Object] ?? []
        let edge = max(160, min(640, (request["edge"] as? NSNumber)?.intValue ?? 320))
        var rows: [Object] = []
        for item in items {
            try checkCancelled(cancelToken, isCancelled)
            guard let fid = item["id"] as? String, let srcPath = item["source"] as? String else { continue }
            let title = (item["title"] as? String) ?? URL(fileURLWithPath: srcPath).lastPathComponent
            let isRaw = MacCatalog.shared.isRaw(URL(fileURLWithPath: srcPath))
            let settingsDict = item["settings"] as? Object ?? [:]
            var cfg = try MacSettings.parse(settingsDict, defaults: ["assist": !isRaw, "raw_chroma_clean": isRaw, "raw_bradford": isRaw])
            var frozenWB: [Double]? = nil
            var frozenRecipe: MacRecipe? = nil
            if let frozen = item["frozen"] as? Object {
                let (rec, _) = try MacRecipe.parse(frozen)
                frozenRecipe = rec
                frozenWB = rec.sceneWB
                if settingsDict["raw_chroma_clean"] == nil { cfg.raw_chroma_clean = rec.settings.raw_chroma_clean }
                if settingsDict["raw_noise_version"] == nil { cfg.raw_noise_version = rec.settings.raw_noise_version }
                if settingsDict["raw_bradford"] == nil { cfg.raw_bradford = rec.settings.raw_bradford }
            }
            if !isRaw {
                cfg.raw_chroma_clean = false
                cfg.raw_noise_version = 1
                cfg.raw_bradford = false
            }
            let dg = cfg.needsDaylightGate(isRaw: isRaw) || frozenWB != nil
            let photo = try openPhoto(path: srcPath, settings: cfg, daylightGate: dg,
                                      updateCurrent: false, cancelToken: cancelToken, isCancelled: isCancelled)
            let recipe: MacRecipe
            if let fr = frozenRecipe, fr.source == photo.digest {
                recipe = fr
                cfg = fr.settings
            } else {
                recipe = try resolve(photo, settings: cfg, in: lane)
                cfg = recipe.settings
            }
            var sceneOut = [Double](repeating: 0, count: 11)
            let ok: Int32
            if let subj = cfg.subject, subj.count == 4 {
                ok = subj.withUnsafeBufferPointer { p in
                    pad_measure_scene_evidence(photo.working.data, Int32(photo.working.w), Int32(photo.working.h),
                                               p.baseAddress, &sceneOut)
                }
            } else {
                ok = pad_measure_scene_evidence(photo.working.data, Int32(photo.working.w), Int32(photo.working.h),
                                                nil, &sceneOut)
            }
            guard ok == 1 else { throw Problem("Could not measure scene lighting evidence.") }
            var suggestedW = 0.0, suggestedT = 0.0
            var suggestReliable = false
            if ScanSupport.supported(material: cfg.material, slideView: cfg.slide_view) {
                var baseCfg = cfg; baseCfg.scan = nil
                var baseRec = recipe; baseRec.settings = baseCfg
                let pre = try obtainPregamut(photo, recipe: baseRec, in: lane, edge: edge, uncropped: false)
                var out6 = [Float](repeating: 0, count: 6)
                var withheld: Int32 = 0
                if pad_scan_suggest_balance(pre.data, Int32(pre.w), Int32(pre.h), &out6, &withheld) == 1 {
                    suggestedW = Double(out6[0])
                    suggestedT = Double(out6[1])
                    suggestReliable = withheld == 0
                }
            }
            let curScan = cfg.activeScan ?? .identity
            let outLabel: String = {
                if cfg.material == "reversal" { return cfg.lightbox ? "D50 Lightbox" : "Lab Scan" }
                if cfg.material == "negative" {
                    return NegativeOutputCode(rawValue: cfg.scanOutput)?.title ?? cfg.scanOutput
                }
                return cfg.stock.name
            }()
            rows.append([
                "frame_id": fid,
                "title": title,
                "material": cfg.material,
                "stock_id": cfg.stockID,
                "stock_name": cfg.virtual?.name ?? cfg.stock.name,
                "output_id": cfg.scanOutput,
                "output_label": outLabel,
                "scene_warmth": sceneOut[0],
                "scene_tint": sceneOut[1],
                "confidence": sceneOut[2],
                "support": sceneOut[3],
                "spread": sceneOut[4],
                "regional_disagreement": sceneOut[5],
                "edge_disagreement": sceneOut[6],
                "mixed": sceneOut[7] > 0.5,
                "dark_fraction": sceneOut[8],
                "highlight_fraction": sceneOut[9],
                "ev_p50": sceneOut[10],
                "suggested_warmth": suggestedW,
                "suggested_tint": suggestedT,
                "suggest_reliable": suggestReliable,
                "current_warmth": curScan.warmth,
                "current_tint": curScan.tint,
                "intent": cfg.intent,
                "locks": cfg.locks.sorted(),
                "is_protected": (item["protected"] as? Bool) ?? false,
                "is_virtual": cfg.virtual != nil,
                "is_individual_override": (item["individual"] as? Bool) ?? false,
            ])
        }
        return rows
    }

    func call(_ request: Object) throws -> (Object, [Data]) {
        try call(request, cancelToken: 0, isCancelled: nil)
    }

    func call(_ request: Object, cancelToken: UInt64, isCancelled: (() -> Bool)?) throws -> (Object, [Data]) {
        let start = CFAbsoluteTimeGetCurrent()
        let mode = (request["mode"] as? String) ?? "current"

        switch mode {
        case "poll", "cancel":
            return (["ok": true, "mode": mode, "seconds": CFAbsoluteTimeGetCurrent() - start], [])
        case "trim":
            interactiveLane.lock.lock(); defer { interactiveLane.lock.unlock() }
            refinementLane.lock.lock(); defer { refinementLane.lock.unlock() }
            auxiliaryLane.lock.lock(); defer { auxiliaryLane.lock.unlock() }
            interactiveLane.dropMetalPreviews()
            refinementLane.dropMetalPreviews()
            auxiliaryLane.dropMetalPreviews()
            let allPhotos: [OpenedMacPhoto] = {
                stateLock.lock()
                defer { stateLock.unlock() }
                lastRecipe = nil
                return Array(photos.values)
            }()
            for p in allPhotos { p.clearScanPregamut() }
            trimNatives(keeping: nil, trimGPU: true)
            return (["ok": true, "mode": "trim", "seconds": CFAbsoluteTimeGetCurrent() - start], [])
        case "framing":
            let sources = request["sources"] as? [String] ?? []
            var crops: [String: [Int]] = [:]
            for name in sources {
                try checkCancelled(cancelToken, isCancelled)
                let url = URL(fileURLWithPath: name)
                if MacCatalog.shared.isRaw(url) {
                    var data = [Int32](repeating: 0, count: 14)
                    pad_framing(url.path, &data)
                    if data[0] > 0 && data[1] > 0 {
                        crops[name] = data.map(Int.init)
                    }
                }
            }
            return (["ok": true, "framing": crops, "seconds": CFAbsoluteTimeGetCurrent() - start], [])
        default:
            break
        }

        try checkCancelled(cancelToken, isCancelled)
        let laneKind = Self.lane(for: request)
        let lane = resources(for: laneKind)
        lane.lock.lock()
        defer { lane.lock.unlock() }
        try checkCancelled(cancelToken, isCancelled)

        switch mode {
        case "warmup":
            _ = MacCatalog.shared
            if let neg = MacCatalog.shared.stock(id: "negative") {
                _ = try? obtainFilm(neg, in: lane)
            }
            return (["ok": true, "mode": "warmup", "seconds": CFAbsoluteTimeGetCurrent() - start], [])
        case "lighting_groups":
            let evidence = try measureLightingGroups(request, in: lane, cancelToken: cancelToken, isCancelled: isCancelled)
            return ([
                "ok": true,
                "mode": "lighting_groups",
                "evidence": evidence,
                "seconds": CFAbsoluteTimeGetCurrent() - start,
            ], [])
        default:
            break
        }

        let validModes: Set<String> = [
            "current", "unassisted", "compare", "proof", "export", "detail", "load",
            "strips", "scale", "lab", "films", "scan_scale", "scan_sample_neutral",
            "scan_suggest_balance", "scan_outputs", "scan_scopes",
        ]
        guard validModes.contains(mode) else { throw Problem("Unknown workbench command.") }
        guard let sourcePath = request["source"] as? String, !sourcePath.isEmpty else {
            throw Problem("Missing photograph path.")
        }
        let sourceURL = URL(fileURLWithPath: sourcePath)
        let isRaw = MacCatalog.shared.isRaw(sourceURL)
        let settingsDict = request["settings"] as? Object ?? [:]
        var cfg = try MacSettings.parse(settingsDict, defaults: ["assist": !isRaw, "raw_chroma_clean": isRaw, "raw_bradford": isRaw])

        var loadedSaved: Object? = nil
        var loadedSavedSettings: Object? = nil
        var parsedFrozen: MacRecipe? = nil
        if mode == "load" || request["frozen"] != nil {
            let saved: Object
            if mode == "load" {
                guard let recipePath = request["recipe"] as? String else {
                    throw Problem("Missing recipe path.")
                }
                let data = try Data(contentsOf: URL(fileURLWithPath: recipePath))
                guard let obj = try JSONSerialization.jsonObject(with: data) as? Object else {
                    throw Problem("Unreadable recipe JSON.")
                }
                saved = obj
            } else {
                guard let obj = request["frozen"] as? Object else {
                    throw Problem("Invalid frozen decision.")
                }
                saved = obj
            }
            loadedSaved = saved
            let (rec, rawSavedSettings) = try MacRecipe.parse(saved)
            parsedFrozen = rec
            loadedSavedSettings = rawSavedSettings
            if mode == "load" {
                cfg = rec.settings
            } else {
                if settingsDict["wide_tiff"] == nil { cfg.wide_tiff = rec.settings.wide_tiff }
                if settingsDict["one_light"] == nil { cfg.one_light = rec.settings.one_light }
                if settingsDict["auto_exposure"] == nil { cfg.auto_exposure = rec.settings.auto_exposure }
                if settingsDict["raw_exposure"] == nil { cfg.raw_exposure = rec.settings.raw_exposure }
                if settingsDict["raw_profile_version"] == nil { cfg.raw_profile_version = rec.settings.raw_profile_version }
                if settingsDict["raw_chroma_clean"] == nil { cfg.raw_chroma_clean = rec.settings.raw_chroma_clean }
                if settingsDict["raw_noise_version"] == nil { cfg.raw_noise_version = rec.settings.raw_noise_version }
                if settingsDict["raw_bradford"] == nil { cfg.raw_bradford = rec.settings.raw_bradford }
                if settingsDict["lens_shading"] == nil { cfg.lens_shading = rec.settings.lens_shading }
                if settingsDict["assist"] == nil { cfg.assist = rec.settings.assist }
                if settingsDict["highlight_recovery"] == nil { cfg.highlight_recovery = rec.settings.highlight_recovery }
                if settingsDict["asymmetric_dir"] == nil { cfg.asymmetric_dir = rec.settings.asymmetric_dir }
                if settingsDict["two_pop_grain"] == nil { cfg.two_pop_grain = rec.settings.two_pop_grain }
                if settingsDict["bayer_chroma_clean"] == nil { cfg.bayer_chroma_clean = rec.settings.bayer_chroma_clean }
                if rawSavedSettings["area_grain"] == nil && settingsDict["area_grain"] == nil {
                    cfg.area_grain = rec.settings.area_grain
                }
            }
        }
        if cfg.one_light && !isRaw { throw Problem("One-light mode requires a RAW photograph.") }
        if cfg.highlightVariant != nil && !isRaw { throw Problem("15D highlight recovery requires a RAW photograph.") }
        if !isRaw {
            // An older frozen decision may carry inactive RAW flags on a JPEG.
            // Preserve those values for comparison without enabling RAW decoding.
            cfg.raw_chroma_clean = parsedFrozen?.settings.raw_chroma_clean ?? false
            cfg.raw_noise_version = parsedFrozen?.settings.raw_noise_version ?? 1
            cfg.raw_bradford = parsedFrozen?.settings.raw_bradford ?? false
        }
        var daylightGate = cfg.needsDaylightGate(isRaw: isRaw)
        if let pf = parsedFrozen, pf.sceneWB != nil { daylightGate = true }

        let anchorOverride: Double? = (parsedFrozen != nil && isRaw && cfg.auto_exposure) ? nil : nil
        let photo = try openPhoto(path: sourcePath, settings: cfg, daylightGate: daylightGate,
                                  anchorOverride: anchorOverride,
                                  updateCurrent: laneKind == .interactive,
                                  cancelToken: cancelToken, isCancelled: isCancelled)

        let prevRecipe: MacRecipe? = {
            stateLock.lock()
            defer { stateLock.unlock() }
            return lastRecipe
        }()

        var recipe: MacRecipe
        if var pf = parsedFrozen, let saved = loadedSaved {
            // Allow sub-microstop cross-platform float32 tolerance on auto-metered RAWs & iPad recipes.
            let allowTol = isRaw && ((saved["platform"] as? String == "ipad") || cfg.auto_exposure)
            if allowTol && pf.source == photo.digest && abs(pf.anchor - photo.working.anchor) <= 1e-7 {
                pf.anchor = photo.working.anchor
            }
            let profileMatches: Bool = {
                if photo.key.highlightVariant != pf.settings.highlightVariant { return false }
                guard photo.isRaw else { return true }
                if photo.key.highlightRecovery != pf.settings.useHighlightRecovery ||
                    photo.key.rawNoiseMode != pf.settings.rawNoiseMode { return false }
                if photo.key.rawBradford != pf.settings.raw_bradford { return false }
                if photo.key.lensShadingMilli != max(0, min(1000, Int((pf.settings.lens_shading * 1000).rounded()))) { return false }
                let wantCam = pf.settings.raw_exposure == .camera && !pf.settings.auto_exposure
                let gotCam = photo.key.rawExposure == .camera && !photo.key.autoExposure
                return wantCam == gotCam && (!wantCam || pf.settings.raw_profile_version == photo.key.rawProfileVersion)
            }()
            guard pf.source == photo.digest, pf.anchor == photo.working.anchor, profileMatches else {
                throw Problem("Open the photo that belongs to this recipe first.")
            }
            if mode != "load" && pf.settings != cfg {
                var expected = pf.settings
                if let expVar = expected.stock_variant, cfg.stock_variant != expVar,
                   let matched = cfg.stock.variants?.first(where: { $0.id == cfg.stock_variant && $0.supersedes == expVar }) {
                    expected.stock_variant = matched.id
                }
                expected.filter_81c = cfg.filter_81c
                expected.lens_filter = cfg.lens_filter
                expected.slide_view = cfg.slide_view
                expected.scan = cfg.scan
                guard expected == cfg else {
                    throw Problem("Settings differ from the saved decision.")
                }
                pf.settings = cfg
                pf.model = cfg.rendererFor(sceneWB: pf.sceneWB)
            }
            recipe = pf
            cfg = recipe.settings
        } else if let prev = prevRecipe, (request["resolve"] as? Bool != true),
                  prev.source == photo.digest, prev.anchor == photo.working.anchor {
            var cmp = prev.settings
            cmp.slide_view = cfg.slide_view
            cmp.scan = cfg.scan
            if cmp == cfg {
                recipe = prev
                if recipe.settings != cfg {
                    recipe.settings = cfg
                    recipe.model = cfg.rendererFor(sceneWB: recipe.sceneWB)
                }
            } else {
                recipe = try resolve(photo, settings: cfg, in: lane)
            }
        } else {
            recipe = try resolve(photo, settings: cfg, in: lane)
        }

        if let scanPaper = request["scan_paper"] as? String {
            guard cfg.material == "negative",
                  MacCatalog.shared.paperModels[scanPaper] != nil,
                  ["current", "detail", "scan_scale", "scan_sample_neutral", "scan_suggest_balance"].contains(mode) else {
                throw Problem("Invalid Finish preview.")
            }
            cfg.paper = cfg.stock.overridePaper(scanPaper)
            recipe.settings = cfg
            recipe.model = cfg.rendererFor(sceneWB: recipe.sceneWB)
        }
        let ephemeralModes: Set<String> = [
            "scale", "lab", "films", "scan_scale", "scan_sample_neutral",
            "scan_suggest_balance", "scan_outputs", "scan_scopes",
        ]
        if laneKind == .interactive && !ephemeralModes.contains(mode) && request["scan_paper"] == nil {
            stateLock.lock()
            lastRecipe = recipe
            stateLock.unlock()
        }

        let omitAuto = (mode == "load") && (loadedSavedSettings?["auto_exposure"] == nil)
        var reply: Object = [
            "ok": true,
            "mode": mode,
            "photo": photo.summary(),
            "settings": recipe.settings.wireDict(includeScanFlat: true, isRaw: isRaw, omitAutoExposure: omitAuto),
            "decision": recipe.decision.dict,
            "resolved": recipe.final.dict,
            "scan_active": cfg.activeScan != nil,
            "scan_supported": ScanSupport.supported(material: cfg.material, slideView: cfg.slide_view),
            "scan_output": cfg.scanOutput,
        ]
        if let scene = recipe.scene { reply["scene"] = scene }
        if request["uncropped"] as? Bool == true && isRaw {
            var meta = [Int32](repeating: 0, count: 14)
            pad_framing(photo.url.path, &meta)
            if meta[0] > 0 && meta[1] > 0 {
                reply["camera_metadata"] = meta.map(Int.init)
            }
        }
        if mode == "load" || (request["freeze_decision"] as? Bool == true) ||
           (cfg.material == "reversal" && ["current", "unassisted", "proof", "strips", "compare", "scan_scale"].contains(mode)) {
            reply["frozen"] = recipe.asDict()
        }
        if request["freeze_scan_outputs"] as? Bool == true && cfg.material == "negative" {
            var decisions: [String: Object] = [:]
            for code in NegativeOutputCode.allCases {
                var target = cfg
                target.paper = cfg.stock.overridePaper(code.rawValue)
                target.scan = nil
                var r = recipe
                r.settings = target
                r.model = target.rendererFor(sceneWB: recipe.sceneWB)
                decisions[code.rawValue] = r.asDict()
            }
            reply["scan_decisions"] = decisions
        }

        var backends = Set<String>()
        var outputFrames: [Data] = []
        let useSurface = (request["linear_surface"] as? Bool == true) && mode != "proof"

        func emit(_ surfaces: [MacRGBA16]) throws {
            if useSurface {
                reply["surface_sizes"] = surfaces.map { [$0.w, $0.h] }
                reply["surface_srgb"] = true
                if let sp = surfaces.first?.outputSpace, sp > 0 {
                    reply["surface_color_space"] = Int(sp)
                }
                outputFrames = surfaces.map(\.data)
            } else {
                outputFrames = try surfaces.map { try $0.pngData() }
            }
        }

        let uncropped = request["uncropped"] as? Bool == true

        switch mode {
        case "export":
            reply["export"] = try runExport(photo: photo, recipe: recipe, in: lane, request: request)

        case "films":
            let stocksReq = request["stocks"] as? [Object] ?? []
            var surfaces: [MacRGBA16] = []
            for row in stocksReq {
                try checkCancelled(cancelToken, isCancelled)
                var merged = cfg.wireDict(includeScanFlat: true, isRaw: isRaw)
                merged.removeValue(forKey: "paper")
                merged.removeValue(forKey: "stock_variant")
                merged.removeValue(forKey: "virtual")
                merged["highlight_recovery"] = true
                merged["asymmetric_dir"] = true
                merged["two_pop_grain"] = true
                merged["bayer_chroma_clean"] = true
                for (k, v) in row {
                    if v is NSNull { merged.removeValue(forKey: k) }
                    else { merged[k] = v }
                }
                let cand = try MacSettings.parse(merged)
                let needDG = cand.needsDaylightGate(isRaw: isRaw)
                let needHR = cand.useHighlightRecovery && isRaw
                let needNoise = isRaw ? cand.rawNoiseMode : 0
                let candPhoto: OpenedMacPhoto
                if needDG == daylightGate && cand.highlightVariant == cfg.highlightVariant &&
                   needHR == photo.key.highlightRecovery && needNoise == photo.key.rawNoiseMode {
                    candPhoto = photo
                } else {
                    candPhoto = try openPhoto(path: sourcePath, settings: cand, daylightGate: needDG,
                                              updateCurrent: false, cancelToken: cancelToken, isCancelled: isCancelled)
                }
                let candRec = (cand == cfg && candPhoto === photo) ? recipe : try resolve(candPhoto, settings: cand, in: lane)
                let img = try renderPreview(candPhoto, recipe: candRec, in: lane, edge: 560, settled: false,
                                            uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                            backends: &backends)
                surfaces.append(img)
            }
            try emit(surfaces)

        case "lab":
            guard cfg.stock_variant == nil else {
                throw Problem("Choose a released version to use Stock Lab.")
            }
            let stock = cfg.stock
            guard let axes = stock.axes, let baseProfile = stock.baseline else {
                throw Problem("Choose a film first.")
            }
            guard let axisKey = request["axis"] as? String, let axis = axes[axisKey] else {
                throw Problem("Unknown Stock Lab axis.")
            }
            var changes: [String: Double] = [:]
            if let rawChanges = request["changes"] as? [String: NSNumber] {
                for (k, v) in rawChanges where v.doubleValue != 0 {
                    changes[k] = v.doubleValue
                }
            }
            let baseVirt = cfg.virtual ?? VirtualStock(
                name: "Draft", parent: stock.parent, revision: stock.revision,
                renderer: stock.model, transform: MacCatalog.shared.transform, changes: [:]
            )
            let draftVirt = VirtualStock(
                name: "Draft", parent: baseVirt.parent, revision: baseVirt.revision,
                renderer: baseVirt.renderer, transform: baseVirt.transform, changes: changes
            )
            func recipeFor(_ virt: VirtualStock) -> MacRecipe {
                var c = cfg; c.virtual = virt
                var r = recipe; r.settings = c; r.model = c.rendererFor(sceneWB: recipe.sceneWB)
                return r
            }
            let x = changes[axisKey] ?? 0
            let gap = min(axis.gap, floor((axis.hi - axis.lo) / (5.0 * axis.step) + 1e-8) * axis.step)
            let center = max(4 - Int((axis.hi - x) / gap + 1e-8), min(2, Int((x - axis.lo) / gap + 1e-8)))

            var values: [Double] = []
            var profileObjs: [Object] = []
            var surfaces: [MacRGBA16] = []
            let enc = JSONEncoder()
            func encodeJSONObj<T: Encodable>(_ val: T) throws -> Any {
                let d = try enc.encode(val)
                return try JSONSerialization.jsonObject(with: d)
            }

            let disp = photo.displayRaster(edge: 680)
            for i in 0..<5 {
                try checkCancelled(cancelToken, isCancelled)
                let val = i == center ? x : axis.limit(x + Double(i - center) * gap)
                var ch = changes
                if val == 0 { ch.removeValue(forKey: axisKey) } else { ch[axisKey] = val }
                let candVirt = VirtualStock(
                    name: "Draft", parent: baseVirt.parent, revision: baseVirt.revision,
                    renderer: baseVirt.renderer, transform: baseVirt.transform, changes: ch
                )
                let candRec = recipeFor(candVirt)
                let (_, film) = try obtainFilm(stock, in: lane, virtual: candVirt, oneLight: cfg.one_light,
                                               sceneWB: recipe.sceneWB, paper: cfg.activePaper,
                                               asymDir: cfg.useAsymmetricDir, twoPopGrain: cfg.useTwoPopGrain)
                let prof = film.profile ?? baseProfile
                values.append(val)
                profileObjs.append((try encodeJSONObj(prof)) as? Object ?? [:])
                surfaces.append(try renderRaster(disp, recipe: candRec, photo: photo, in: lane, edgeKey: 680,
                                                 uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                 backends: &backends))
            }
            let baselineProf: MacLabProfile
            if baseVirt.changes.isEmpty {
                baselineProf = baseProfile
            } else {
                let (_, bFilm) = try obtainFilm(stock, in: lane, virtual: baseVirt, oneLight: cfg.one_light,
                                                sceneWB: recipe.sceneWB, paper: cfg.activePaper,
                                                asymDir: cfg.useAsymmetricDir, twoPopGrain: cfg.useTwoPopGrain)
                baselineProf = bFilm.profile ?? baseProfile
            }
            if request["include_source"] as? Bool == true {
                let baseRec = baseVirt.changes.isEmpty ? {
                    var c = cfg; c.virtual = nil
                    var r = recipe; r.settings = c; r.model = c.rendererFor(sceneWB: recipe.sceneWB)
                    return r
                }() : recipeFor(baseVirt)
                surfaces.append(try renderRaster(disp, recipe: baseRec, photo: photo, in: lane, edgeKey: 680,
                                                 uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                 backends: &backends))
            }
            reply["frozen"] = recipeFor(draftVirt).asDict()
            reply["axes"] = try encodeJSONObj(axes)
            reply["baseline"] = try encodeJSONObj(baselineProf)
            reply["profiles"] = profileObjs
            reply["values"] = values
            try emit(surfaces)

        case "scan_outputs":
            guard cfg.material == "negative" else {
                throw Problem("Four-output comparison applies to color negatives.")
            }
            let edge = max(240, min(960, (request["edge"] as? NSNumber)?.intValue ?? 640))
            let compareMode = (request["compare_mode"] as? String) ?? "same"
            let savedMap = request["saved_scans"] as? [String: Object] ?? [:]
            let nativePaper = cfg.stock.defaultPaper ?? "endura"
            let activePaper = cfg.effectivePaper ?? nativePaper
            var outputsMeta: [Object] = []
            var surfaces: [MacRGBA16] = []
            for code in NegativeOutputCode.allCases {
                try checkCancelled(cancelToken, isCancelled)
                var candCfg = cfg
                candCfg.paper = (code.rawValue == nativePaper) ? nil : code.rawValue
                if compareMode == "saved" {
                    if let raw = savedMap[code.rawValue] {
                        candCfg.scan = try parseFlatScan(raw)
                    } else {
                        candCfg.scan = nil
                    }
                }
                var candRec = recipe
                candRec.settings = candCfg
                candRec.model = candCfg.rendererFor(sceneWB: recipe.sceneWB)
                surfaces.append(try renderPreview(photo, recipe: candRec, in: lane, edge: edge, settled: false,
                                                  uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                  backends: &backends))
                outputsMeta.append([
                    "code": code.rawValue,
                    "title": code.title,
                    "is_native": code.rawValue == nativePaper,
                    "is_active": code.rawValue == activePaper,
                    "has_saved": savedMap[code.rawValue] != nil,
                    "print_ev": recipe.final.print_ev,
                ])
            }
            reply["outputs"] = outputsMeta
            reply["compare_mode"] = compareMode
            try emit(surfaces)

        case "scan_sample_neutral":
            let edge = max(240, min(960, (request["edge"] as? NSNumber)?.intValue ?? 640))
            var baseCfg = cfg; baseCfg.scan = nil
            var baseRec = recipe; baseRec.settings = baseCfg
            let pre = try obtainPregamut(photo, recipe: baseRec, in: lane, edge: edge, uncropped: uncropped)
            let pt = (request["point"] as? [NSNumber])?.map(\.doubleValue) ?? [0.5, 0.5]
            let rad = (request["radius"] as? NSNumber)?.doubleValue ?? 0.025
            var out = [Float](repeating: 0, count: 11)
            var status: Int32 = 0
            guard pad_scan_sample_neutral(pre.data, Int32(pre.w), Int32(pre.h),
                                          Float(pt[0]), Float(pt[1]), Float(rad), &out, &status) == 1 else {
                throw Problem("Could not sample neutral area.")
            }
            let box = [Double(out[7]), Double(out[8]), Double(out[9]), Double(out[10])]
            let sampleDict: Object
            switch status {
            case 0:
                let limited = out[6] > 0.5
                sampleDict = [
                    "ok": true,
                    "limited": limited,
                    "reason": limited ? "The color cast exceeds correction limits. Showing the maximum correction." : "",
                    "box": box,
                    "requested": ["warmth": Double(out[0]), "tint": Double(out[1])],
                    "full": ["warmth": Double(out[2]), "tint": Double(out[3])],
                    "half": ["warmth": Double(out[4]), "tint": Double(out[5])],
                ]
            case 1:
                sampleDict = ["ok": false, "reason": "Sampled area is too small. Pick a larger neutral surface.", "box": box]
            case 2:
                sampleDict = ["ok": false, "reason": "Sampled area contains non-finite pixels.", "box": box]
            case 3:
                sampleDict = ["ok": false, "reason": "Sampled area is too dark for reliable neutral balance.", "box": box]
            case 4:
                sampleDict = ["ok": false, "reason": "Sampled area is clipped near white. Pick a midtone neutral surface.", "box": box]
            default:
                sampleDict = ["ok": false, "reason": "Could not sample neutral balance at this point.", "box": box]
            }
            reply["sample"] = sampleDict

        case "scan_suggest_balance":
            let edge = max(240, min(800, (request["edge"] as? NSNumber)?.intValue ?? 560))
            var baseCfg = cfg; baseCfg.scan = nil
            var baseRec = recipe; baseRec.settings = baseCfg
            let pre = try obtainPregamut(photo, recipe: baseRec, in: lane, edge: edge, uncropped: uncropped)
            var out = [Float](repeating: 0, count: 6)
            var withheldCode: Int32 = 0
            guard pad_scan_suggest_balance(pre.data, Int32(pre.w), Int32(pre.h), &out, &withheldCode) == 1 else {
                throw Problem("Could not suggest digital color balance.")
            }
            let withheld = withheldCode != 0
            let reason: String
            switch withheldCode {
            case 1: reason = "Insufficient neutral midtones (dominant colored light or sunset). Keeping original."
            case 2: reason = "Conflicting mixed illumination across regions. Use manual balance or Color by tone."
            case 3: reason = "Strong deliberate color light (sunset/neon). Keeping original selectable."
            default: reason = ""
            }
            let cands: [Object] = [
                ["id": "original", "title": "Original", "warmth": 0.0, "tint": 0.0, "available": true],
                ["id": "neutral", "title": "Neutral", "warmth": Double(out[0]), "tint": Double(out[1]), "available": !withheld],
                ["id": "warmer", "title": "Warmer", "warmth": Double(out[2]), "tint": Double(out[4]), "available": true],
                ["id": "cooler", "title": "Cooler", "warmth": Double(out[3]), "tint": Double(out[4]), "available": true],
            ]
            reply["suggestion"] = [
                "withheld": withheld,
                "reason": reason,
                "confidence": Double(out[5]),
                "candidates": cands,
            ]
            let baseScan = cfg.scan ?? .identity
            var surfaces: [MacRGBA16] = []
            for cand in cands {
                try checkCancelled(cancelToken, isCancelled)
                var s = baseScan
                s.warmth = (cand["warmth"] as? Double) ?? 0
                s.tint = (cand["tint"] as? Double) ?? 0
                let buf = MacRaster(pre.w, pre.h)
                buf.data.update(from: pre.data, count: pre.count * 3)
                let params = s.params28()
                guard pad_scan_apply_linear(buf.data, Int32(buf.w), Int32(buf.h), params, 1) == 1 else {
                    throw Problem("Could not render balance suggestion.")
                }
                surfaces.append(MacRGBA16(w: buf.w, h: buf.h, data: buf.encodeRGBA16()))
            }
            backends.insert("cpu")
            try emit(surfaces)

        case "scan_scale":
            guard let axisName = request["axis"] as? String,
                  let control = ScanControl(rawValue: axisName) else {
                throw Problem("Unknown Finish control.")
            }
            guard let stopsRaw = request["stops"] as? [NSNumber], !stopsRaw.isEmpty else {
                throw Problem("Missing Finish scale stops.")
            }
            let stops = stopsRaw.map(\.doubleValue)
            let baseScan = cfg.scan ?? .identity
            let baseVal = baseScan.value(for: control)
            let edge = max(240, min(1160, (request["edge"] as? NSNumber)?.intValue ?? 960))
            var surfaces: [MacRGBA16] = []
            var scaleRows: [[String: Double]] = []
            for val in stops {
                try checkCancelled(cancelToken, isCancelled)
                var candScan = baseScan
                candScan.set(val, for: control)
                var candCfg = cfg
                candCfg.scan = candScan
                var candRec = recipe
                candRec.settings = candCfg
                surfaces.append(try renderPreview(photo, recipe: candRec, in: lane, edge: edge, settled: false,
                                                  uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                  backends: &backends))
                scaleRows.append(["delta": val - baseVal, "value": val])
            }
            reply["scale"] = scaleRows
            try emit(surfaces)

        case "scale":
            guard let axis = request["axis"] as? String else {
                throw Problem("Select an available scale control.")
            }
            let scales: [String: (Double, Double)] = [
                "film_ev": (3.0, 0.5), "print_ev": (2.0, 0.5),
                "warmth": (0.6, 0.1), "tint": (0.45, 0.05),
            ]
            guard let (bound, step) = scales[axis], !(axis == "print_ev" && cfg.material != "negative" && cfg.material != "bw") else {
                throw Problem("Select an available scale control.")
            }
            let base = cfg.manual[axis]
            let lo = min(-bound, base), hi = max(bound, base)
            let stops: [Double]
            if let explicit = request["stops"] as? [NSNumber] {
                let vals = explicit.map(\.doubleValue)
                guard vals.count == 5,
                      vals.allSatisfy({ $0 >= lo - 1e-9 && $0 <= hi + 1e-9 }),
                      zip(vals, vals.dropFirst()).allSatisfy({ $1 > $0 }) else {
                    throw Problem("Select five ascending stops within the adjustment limits.")
                }
                stops = vals
            } else {
                let lowerSteps = Int((base - lo) / step + 1e-8)
                let upperSteps = Int((hi - base) / step + 1e-8)
                let center = max(4 - upperSteps, min(2, lowerSteps))
                stops = (0..<5).map { i in i == center ? base : base + Double(i - center) * step }
            }
            var surfaces: [MacRGBA16] = []
            var rows: [[String: Double]] = []
            for val in stops {
                try checkCancelled(cancelToken, isCancelled)
                let candRec: MacRecipe
                if val == base {
                    candRec = recipe
                } else {
                    var candCfg = cfg
                    candCfg.manual[axis] = val
                    candRec = try resolve(photo, settings: candCfg, in: lane)
                }
                surfaces.append(try renderPreview(photo, recipe: candRec, in: lane, edge: 1160, settled: false,
                                                  uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                  backends: &backends))
                rows.append(["delta": val - base, "value": val])
            }
            reply["scale"] = rows
            try emit(surfaces)

        case "strips":
            guard !cfg.locks.contains("film_ev") else {
                throw Problem("Unlock film exposure to compare test strips.")
            }
            let base = cfg.manual.film_ev
            guard (-3.0...3.0).contains(base) else {
                throw Problem("Return film exposure to ±3 EV before bracketing.")
            }
            let spanMap: [String: Double] = ["negative": 2.0, "bw": 2.0, "reversal": 1.0, "original": 1.5, "instant": 1.5, "neutral": 2.0, "natural": 2.0]
            var span = spanMap[cfg.material] ?? 2.0
            if !photo.isRaw { span = min(span, 0.5) }
            let srcKind = recipe.decision.source
            let level = recipe.decision.subjectEV
            var limit: Double
            var steps: [Double]
            if (srcKind == "face" || srcKind == "user") && level < -1.9 {
                limit = min(span, max(0.5, ((-level - 1.0) * 0.75 * 4.0).rounded() / 4.0))
                steps = [0.0, limit / 2.0, limit]
            } else if (srcKind == "face" || srcKind == "user") && level > 1.3 {
                limit = min(span, max(0.5, ((level - 0.3) * 0.75 * 4.0).rounded() / 4.0))
                steps = [-limit, -limit / 2.0, 0.0]
            } else {
                limit = min(span, 0.75)
                steps = [-limit, 0.0, limit]
            }
            if let ivNum = request["interval"] as? NSNumber {
                let iv = ivNum.doubleValue
                guard abs(iv - 1.0 / 3.0) < 1e-6 || abs(iv - 0.5) < 1e-6 || abs(iv - 1.0) < 1e-6 else {
                    throw Problem("Select a test strip interval.")
                }
                limit = 2.0 * iv
                steps = [-iv, 0.0, iv]
            }
            if base + (steps.max() ?? 0) > 3.0 { steps = [-limit, -limit / 2.0, 0.0] }
            if base + (steps.min() ?? 0) < -3.0 { steps = [0.0, limit / 2.0, limit] }
            var surfaces: [MacRGBA16] = []
            var stripRows: [[String: Double]] = []
            for delta in steps {
                try checkCancelled(cancelToken, isCancelled)
                var candCfg = cfg
                candCfg.manual.film_ev = base + delta
                var candRec = recipe
                candRec.settings = candCfg
                let frame = try renderPreview(photo, recipe: candRec, in: lane, edge: 880, settled: false,
                                              uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                              backends: &backends)
                surfaces.append(frame)
                var row = frame.exposureWarnings()
                row["delta"] = delta
                row["value"] = base + delta
                stripRows.append(row)
            }
            reply["strips"] = stripRows
            try emit(surfaces)

        case "compare":
            let specs: [(String, Bool)] = [("natural", false), (cfg.material, false), ("natural", true), (cfg.material, true)]
            let needsPlain = cfg.highlightVariant != nil || photo.key.highlightRecovery ||
                (photo.key.rawNoiseMode != 0 && !cfg.raw_chroma_clean)
            let plainPhoto = needsPlain
                ? try openPhoto(path: sourcePath, settings: {
                    var c = cfg; c.material = "natural"; c.stock_variant = nil
                    c.highlight_recovery = false; c.asymmetric_dir = false
                    c.two_pop_grain = false; c.bayer_chroma_clean = false
                    return c
                }(), daylightGate: daylightGate, updateCurrent: false, cancelToken: cancelToken, isCancelled: isCancelled)
                : photo
            var surfaces: [MacRGBA16] = []
            for (mat, assist) in specs {
                try checkCancelled(cancelToken, isCancelled)
                if mat == "natural" {
                    var c = cfg
                    c.material = "natural"
                    c.assist = assist
                    c.stock_variant = nil
                    c.virtual = nil
                    c.highlight_recovery = false
                    c.asymmetric_dir = false
                    c.two_pop_grain = false
                    c.bayer_chroma_clean = false
                    let r = try resolve(plainPhoto, settings: c, in: lane)
                    surfaces.append(try renderPreview(plainPhoto, recipe: r, in: lane, edge: 760, settled: false,
                                                      uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                      backends: &backends))
                } else {
                    let r: MacRecipe
                    if assist && cfg.assist {
                        r = recipe
                    } else {
                        var c = cfg; c.assist = assist
                        r = try resolve(photo, settings: c, in: lane)
                    }
                    surfaces.append(try renderPreview(photo, recipe: r, in: lane, edge: 760, settled: false,
                                                      uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                                      backends: &backends))
                }
            }
            try emit(surfaces)

        case "detail":
            let pt = (request["point"] as? [NSNumber])?.map(\.doubleValue) ?? [0.5, 0.5]
            let vp = (request["viewport"] as? [NSNumber])?.map(\.intValue) ?? [1024, 768]
            var inspected = recipe
            if request["unassisted"] as? Bool == true {
                var c = cfg; c.assist = false
                inspected = try resolve(photo, settings: c, in: lane)
            }
            if request["bypass_scan"] as? Bool == true {
                inspected.settings.scan = nil
            }
            let (tile, region) = try renderDetailTile(photo, recipe: inspected, in: lane, point: pt, viewport: vp,
                                                      cancelToken: cancelToken, isCancelled: isCancelled, backends: &backends)
            reply["region"] = region
            try emit([tile])

        case "proof":
            let img = try renderPreview(photo, recipe: recipe, in: lane, edge: 2000, settled: true,
                                        uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                        backends: &backends)
            try emit([img])

        default: // "current", "unassisted", "load"
            let edge = max(160, min(1440, (request["edge"] as? NSNumber)?.intValue ?? 1160))
            var shown = recipe
            if mode == "unassisted" {
                var c = cfg; c.assist = false
                shown = try resolve(photo, settings: c, in: lane)
            }
            let bypass = request["bypass_scan"] as? Bool == true
            if bypass { shown.settings.scan = nil }
            let settled = request["settled"] as? Bool == true
            reply["settled"] = settled
            var img = try renderPreview(photo, recipe: shown, in: lane, edge: edge, settled: settled,
                                        uncropped: uncropped, cancelToken: cancelToken, isCancelled: isCancelled,
                                        backends: &backends)
            let wantClip = request["scan_clipping"] as? Bool == true
            let wantOverlay = request["clipping_overlay"] as? Bool == true
            let wantScopes = request["scan_scopes"] as? Bool == true
            if wantClip || wantOverlay || wantScopes {
                try checkCancelled(cancelToken, isCancelled)
                var baseRec = shown
                baseRec.settings.scan = nil
                let pre = try obtainPregamut(photo, recipe: baseRec, in: lane, edge: min(edge, 480), uncropped: uncropped)
                let activeF = bypass ? nil : cfg.activeScan
                let (clipDict, scopesDict) = try computeScanClippingAndScopes(
                    pregamut: pre,
                    activeScan: activeF,
                    isNeutral: cfg.isDigital,
                    includeScopes: wantScopes,
                    cropped: !uncropped && (cfg.crop != nil || cfg.geometry != nil),
                    settled: settled
                )
                reply["clipping"] = clipDict
                if let scopesDict { reply["scopes"] = scopesDict }
                if wantOverlay {
                    img.data.withUnsafeMutableBytes { buf in
                        pad_scan_clipping_overlay(buf.bindMemory(to: UInt16.self).baseAddress!, Int32(img.w * img.h))
                    }
                }
            }
            if !bypass, let maskZone = request["tonal_mask"] as? String {
                let f = cfg.scan ?? .identity
                let zCode: Int32 = maskZone == "shadows" ? 1 : (maskZone == "midtones" ? 2 : (maskZone == "highlights" ? 3 : 0))
                img.data.withUnsafeMutableBytes { buf in
                    pad_scan_tonal_mask(buf.bindMemory(to: UInt16.self).baseAddress!, Int32(img.w * img.h),
                                        Float(f.shadow_end), Float(f.highlight_start), Float(f.feather), zCode)
                }
            }
            try emit([img])
        }

        reply["preview_accelerated"] = true
        if !backends.isEmpty { reply["preview_backends"] = backends.sorted() }
        reply["seconds"] = CFAbsoluteTimeGetCurrent() - start
        return (reply, outputFrames)
    }
}
