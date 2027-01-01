import CoreGraphics
import Foundation
import ImageIO
import Vision
import CoreML
import CryptoKit
import Darwin

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct RawMemoryFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// Owned by Darkroom. Work in linear Rec.2020 until the renderer returns linear sRGB.
final class Raster {
    let w, h: Int
    let nativeWidth, nativeHeight: Int
    var isNative: Bool { w == nativeWidth && h == nativeHeight }
    let data: UnsafeMutablePointer<Float>
    let anchor: Double
    let sceneWB: [Double]?
    private let rawAllocation: Bool
    var count: Int { w * h }
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue

    init(_ w: Int, _ h: Int, anchor: Double = 0, raw: UnsafeMutablePointer<Float>? = nil,
         nativeSize: (Int, Int)? = nil, sceneWB: [Double]? = nil) {
        nativeWidth = nativeSize?.0 ?? w
        nativeHeight = nativeSize?.1 ?? h
        self.w = w
        self.h = h
        self.anchor = anchor
        self.sceneWB = sceneWB
        rawAllocation = raw != nil
        data = raw ?? .allocate(capacity: w * h * 3)
    }
    deinit {
        if rawAllocation { pad_release(data) } else { data.deallocate() }
    }

    static func digest(_ url: URL) throws -> String {
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let bytes = try source.read(upToCount: 1 << 20), !bytes.isEmpty else { return false }
            hash.update(data: bytes)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func copyAndDigest(from sourceURL: URL, to destinationURL: URL) throws -> String {
        let source = try FileHandle(forReadingFrom: sourceURL)
        defer { try? source.close() }
        guard FileManager.default.createFile(atPath: destinationURL.path, contents: nil) else {
            throw Failure("Could not stage the imported original.")
        }
        let target = try FileHandle(forWritingTo: destinationURL)
        defer { try? target.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let bytes = try source.read(upToCount: 1 << 20), !bytes.isEmpty else { return false }
            hash.update(data: bytes)
            try target.write(contentsOf: bytes)
            return true
        }) {}
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ url: URL, anchor: Double? = nil, previewEdge: Int32 = 0, wideTIFF: Bool = true,
                     oneLight: Bool = false, daylightGate: Bool? = nil, cameraCurve: [Double]? = nil,
                     highlightPack: String? = nil, highlightRecovery: Bool = false,
                     bayerChromaClean: Bool = false, rawBradford: Bool = false,
                     lensShading: Double = 0.0) throws -> Raster {
        if Catalog.shared.raw.contains(url.pathExtension.lowercased()) {
            var pixels: UnsafeMutablePointer<Float>?
            var w: Int32 = 0, h: Int32 = 0, meter = anchor ?? .nan
            var nw: Int32 = 0, nh: Int32 = 0
            var wb: [Double] = [.nan, .nan, .nan]
            let gate = daylightGate ?? oneLight
            let status = pad_raw_timed_color(url.path, previewEdge, gate ? 1 : 0,
                                             highlightRecovery ? 1 : 0, bayerChromaClean ? 1 : 0,
                                             rawBradford ? 1 : 0, Float(lensShading),
                                             &pixels, &w, &h, &nw, &nh,
                                             &meter, &wb, cameraCurve, Int32(cameraCurve?.count ?? 0), highlightPack)
            guard status == 0, let pixels else {
                if Int(status) == PAD_RAW_CANCELLED { throw CancellationError() }
                let reason = pad_raw_error(status).map { String(cString: $0) } ?? "Unknown decoder error"
                if Int(status) == PAD_RAW_MEMORY { throw RawMemoryFailure(message: "Could not develop the RAW. \(reason)") }
                throw Failure("Could not develop the RAW. \(reason)")
            }
            let ratio = wb.allSatisfy(\.isFinite) ? wb : nil
            return Raster(Int(w), Int(h), anchor: meter, raw: pixels, nativeSize: (Int(nw), Int(nh)), sceneWB: ratio)
        }
        if highlightPack != nil { throw Failure("15D highlight recovery requires a RAW photograph.") }
        if oneLight { throw Failure("One-light mode requires a RAW photograph.") }
        if wideTIFF && ["tif", "tiff"].contains(url.pathExtension.lowercased()) {
            var pixels: UnsafeMutablePointer<Float>?
            var w: Int32 = 0, h: Int32 = 0, nw: Int32 = 0, nh: Int32 = 0
            var peak = 0.0
            let status = fc_tiff(url.path, previewEdge, &pixels, &w, &h, &nw, &nh, &peak)
            guard status == 0, let pixels else {
                switch status {
                case 2: throw Failure("Choose a TIFF up to 200 MP.")
                case 3: throw Failure("There isn’t enough memory to decode this TIFF. Close other apps and try again.")
                default: throw Failure("Could not decode the TIFF at full precision.")
                }
            }
            return Raster(Int(w), Int(h), raw: pixels, nativeSize: (Int(nw), Int(nh)))
        }
        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0 else {
                throw Failure("Could not read this file. Choose a supported photograph or camera RAW.")
            }
            let maxPixels = 200_000_000
            guard width <= maxPixels / height else {
                let mp = Int((Double(width) * Double(height) / 1_000_000).rounded())
                throw Failure("This image is \(mp) MP, exceeding the 200 MP limit.")
            }
            let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
            let sideways = orientation >= 5 && orientation <= 8
            let nativeW = sideways ? height : width
            let nativeH = sideways ? width : height
            let pixels = UInt64(width) * UInt64(height)
            let compact = previewEdge > 0 && pixels > 40_000_000
            if !compact {
                if pixels > 20_000_000 { malloc_zone_pressure_relief(nil, 0) }
                let available = pad_available_memory()
                if available > 0 && pixels * 20 > available {
                    throw Failure("There isn’t enough memory to decode this image at full resolution. Close other apps and try again.")
                }
            }
            let targetMax = compact ? min(Int(previewEdge), max(width, height)) : max(width, height)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: targetMax,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceShouldAllowFloat: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  (compact ? (image.width > 0 && image.height > 0) : (image.width * image.height == width * height)),
                  let ctx = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: 16, bytesPerRow: image.width * 8, space: srgb,
                                      bitmapInfo: info), let bytes = ctx.data else {
                throw Failure(compact ? "Could not prepare a working preview for this image."
                                      : "The original could not be decoded at full resolution.")
            }
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(rect)
            ctx.draw(image, in: rect)
            let raster = Raster(image.width, image.height, nativeSize: compact ? (nativeW, nativeH) : nil)
            pad_sdr(bytes.assumingMemoryBound(to: UInt16.self), Int32(raster.count), raster.data)
            return raster
        }
    }

    // The decoder and its large-image lock must stay on this thread, and
    // must be released even if the tile is cancelled or Metal throws.
    static func withZoomRaw<T>(_ url: URL, width: Int, height: Int, anchor: Double?,
                               daylightGate: Bool, cameraCurve: [Double]? = nil, highlightPack: String? = nil,
                               highlightRecovery: Bool = false, bayerChromaClean: Bool = false,
                               rawBradford: Bool = false, lensShading: Double = 0.0, cancelToken: UInt64,
                               _ body: (OpaquePointer, [Double]?) throws -> T) throws -> T {
        var source: OpaquePointer?
        var w: Int32 = 0, h: Int32 = 0, meter = anchor ?? .nan
        var wb: [Double] = [.nan, .nan, .nan]
        let status = pad_zoom_open_color(url.path, daylightGate ? 1 : 0,
                                         highlightRecovery ? 1 : 0, bayerChromaClean ? 1 : 0,
                                         rawBradford ? 1 : 0, Float(lensShading), cancelToken,
                                         &source, &w, &h, &meter, &wb, cameraCurve, Int32(cameraCurve?.count ?? 0), highlightPack)
        guard status == 0, let source else {
            if Int(status) == PAD_RAW_CANCELLED { throw CancellationError() }
            let reason = pad_raw_error(status).map { String(cString: $0) } ?? "Unknown decoder error"
            if Int(status) == PAD_RAW_MEMORY { throw RawMemoryFailure(message: "Could not develop the RAW. \(reason)") }
            throw Failure("Could not develop the RAW. \(reason)")
        }
        defer { pad_zoom_close(source) }
        guard w == width, h == height else {
            throw Failure("Decoded dimensions differ from the imported photograph.")
        }
        return try body(source, wb.allSatisfy(\.isFinite) ? wb : nil)
    }

    func scaled(_ edge: Int) -> Raster {
        let ratio = Double(edge) / Double(max(w, h))
        if ratio >= 1 { return self }
        let small = Raster(max(1, Int((Double(w)*ratio).rounded(.toNearestOrEven))),
                           max(1, Int((Double(h)*ratio).rounded(.toNearestOrEven))), anchor: anchor,
                           nativeSize: (nativeWidth, nativeHeight), sceneWB: sceneWB)
        pad_scale(data, Int32(w), Int32(h), small.data, Int32(small.w), Int32(small.h))
        return small
    }

    func faces() -> [Double] {
        let proxy = scaled(720)
        guard min(proxy.w, proxy.h) >= 32 else { return [] }
        var bytes = Data(count: proxy.count * 3)
        let success = bytes.withUnsafeMutableBytes { p in
            pad_face_input(proxy.data, Int32(proxy.count), p.bindMemory(to: UInt8.self).baseAddress)
        }
        guard success == 1, let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: proxy.w, height: proxy.h, bitsPerComponent: 8, bitsPerPixel: 24,
                                  bytesPerRow: 3 * proxy.w, space: Self.srgb, bitmapInfo: [],
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        if let cpu = MLComputeDevice.allComputeDevices.first(where: {
            if case .cpu = $0 { return true }
            return false
        }) { request.setComputeDevice(cpu, for: .main) }
        do { try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request]) }
        catch { return [] }
        let boxes = (request.results ?? []).map { observation -> [Double] in
            let b = observation.boundingBox.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            return [b.minX, 1 - b.maxY, b.width, b.height, Double(observation.confidence)]
        }.filter { $0[4] >= 0.65 && $0[2] > 0 && $0[3] > 0 }
        func weight(_ b: [Double]) -> Double { b[4] * sqrt(b[2] * b[3]) }
        return boxes.sorted { weight($0) > weight($1) }.flatMap { $0 }
    }

    func image(outputSpace: Int32 = 0) throws -> CGImage {
        // Give Core Graphics ownership of the 16-bit surface directly.
        // A second Data copy would cost another 816 MB at 102 MP.
        let length = count * 8
        guard let bytes = malloc(length) else { throw Failure("Insufficient memory for this print.") }
        pad_encode_space(data, Int32(count), outputSpace, bytes.assumingMemoryBound(to: UInt16.self))
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: length,
                                            releaseData: { _, p, _ in free(UnsafeMutableRawPointer(mutating: p)) })
        else {
            free(bytes)
            throw Failure("Could not create the print surface.")
        }
        let colorSpace = OutputColorSpace.cgColorSpace(for: outputSpace)
        guard let image = CGImage(width: w, height: h, bitsPerComponent: 16, bitsPerPixel: 64,
                                  bytesPerRow: w * 8, space: colorSpace, bitmapInfo: .init(rawValue: Self.info),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw Failure("Could not prepare the print.") }
        return image
    }
}
