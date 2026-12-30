import CoreGraphics
import Foundation
import ImageIO

/// Shared Mac + iPad export options for single and batch delivery.
struct ExportOptions: Codable, Equatable {
    var outputEdge: Int = 0         // 0 = Original native size; otherwise max long edge in pixels
    var jpegQuality: Int = 96       // 60...100 (default 96)
    var preserveMetadata: Bool = true

    static let edgePresets: [Int] = [0, 4096, 3000, 2048, 1600, 1080]
    static let qualityPresets: [Int] = [80, 90, 96, 100]

    var clampedEdge: Int {
        outputEdge <= 0 ? 0 : max(64, min(20000, outputEdge))
    }

    var clampedQuality: Int {
        max(60, min(100, jpegQuality))
    }

    func resolvedDimensions(for size: CGSize) -> CGSize {
        let edge = clampedEdge
        let longEdge = max(size.width, size.height)
        guard edge > 0, longEdge > CGFloat(edge), longEdge > 0 else { return size }
        let scale = CGFloat(edge) / longEdge
        return CGSize(width: max(1, (size.width * scale).rounded()),
                      height: max(1, (size.height * scale).rounded()))
    }

    static func edgeLabel(_ edge: Int) -> String {
        edge <= 0 ? "Original" : "\(edge) px"
    }
}

/// Read-only camera/capture summary for display in Info/EXIF panels.
struct PhotoMetadataSummary: Equatable {
    let camera: String?
    let lens: String?
    let captureDate: String?
    let exposureLine: String?
    let hasGPS: Bool
}

enum ExportMetadata {
    private static let allowedTIFFKeys: [CFString] = [
        kCGImagePropertyTIFFMake,
        kCGImagePropertyTIFFModel,
        kCGImagePropertyTIFFDateTime,
        kCGImagePropertyTIFFArtist,
        kCGImagePropertyTIFFCopyright,
        kCGImagePropertyTIFFImageDescription,
    ]

    private static let allowedExifAuxKeys: [CFString] = [
        kCGImagePropertyExifAuxLensModel,
        kCGImagePropertyExifAuxLensInfo,
        kCGImagePropertyExifAuxLensID,
        kCGImagePropertyExifAuxSerialNumber,
    ]

    private static let droppedExifKeys: Set<CFString> = [
        kCGImagePropertyExifMakerNote,
        kCGImagePropertyExifPixelXDimension,
        kCGImagePropertyExifPixelYDimension,
        kCGImagePropertyExifColorSpace,
    ]

    /// Build sanitized ImageIO destination properties from `sourceURL` for an already-oriented sRGB export.
    /// Deterministic: never inserts current wall-clock time so identical exports hash identically.
    static func destinationProperties(
        from sourceURL: URL?,
        outputWidth: Int,
        outputHeight: Int,
        isJPEG: Bool,
        jpegQuality: Int = 96,
        preserveMetadata: Bool = true,
        colorSpaceTag: Int = 1
    ) -> [CFString: Any] {
        var out: [CFString: Any] = [:]
        if isJPEG {
            let q = Double(max(60, min(100, jpegQuality))) / 100.0
            out[kCGImageDestinationLossyCompressionQuality] = q
        }
        guard preserveMetadata, let sourceURL else { return out }
        let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, srcOpts as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, srcOpts as CFDictionary) as? [CFString: Any]
        else { return out }

        var copiedAny = false

        if let rawExif = props[kCGImagePropertyExifDictionary] as? [CFString: Any], !rawExif.isEmpty {
            var exif: [CFString: Any] = [:]
            for (k, v) in rawExif where !droppedExifKeys.contains(k) {
                exif[k] = v
            }
            if !exif.isEmpty {
                exif[kCGImagePropertyExifPixelXDimension] = outputWidth
                exif[kCGImagePropertyExifPixelYDimension] = outputHeight
                exif[kCGImagePropertyExifColorSpace] = colorSpaceTag // 1 = sRGB, 65535 = Uncalibrated (P3 / Rec.2100 PQ)
                out[kCGImagePropertyExifDictionary] = exif
                copiedAny = true
            }
        }

        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty {
            out[kCGImagePropertyGPSDictionary] = gps
            copiedAny = true
        }

        if let iptc = props[kCGImagePropertyIPTCDictionary] as? [CFString: Any], !iptc.isEmpty {
            out[kCGImagePropertyIPTCDictionary] = iptc
            copiedAny = true
        }

        if let rawAux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any], !rawAux.isEmpty {
            var aux: [CFString: Any] = [:]
            for k in allowedExifAuxKeys {
                if let v = rawAux[k] { aux[k] = v }
            }
            if !aux.isEmpty {
                out[kCGImagePropertyExifAuxDictionary] = aux
                copiedAny = true
            }
        }

        var tiff: [CFString: Any] = [:]
        if let rawTiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            for k in allowedTIFFKeys {
                if let v = rawTiff[k] { tiff[k] = v }
            }
        }
        if !tiff.isEmpty || copiedAny {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            tiff[kCGImagePropertyTIFFSoftware] = "Film Computer"
            out[kCGImagePropertyTIFFDictionary] = tiff
            out[kCGImagePropertyOrientation] = 1
        }
        return out
    }

    /// Resize a 16-bit sRGB CGImage in linear light if its long edge exceeds `maxEdge`.
    static func resizeCGImage(_ image: CGImage, maxEdge: Int) -> CGImage {
        let edge = maxEdge <= 0 ? 0 : max(64, min(20000, maxEdge))
        let w = image.width, h = image.height
        let longEdge = max(w, h)
        guard edge > 0, longEdge > edge, longEdge > 0 else { return image }
        let scale = Double(edge) / Double(longEdge)
        let dstW = max(1, Int((Double(w) * scale).rounded()))
        let dstH = max(1, Int((Double(h) * scale).rounded()))
        let cs = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: dstW, height: dstH,
                                  bitsPerComponent: 16, bytesPerRow: dstW * 8,
                                  space: cs, bitmapInfo: info) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        return ctx.makeImage() ?? image
    }

    static func summary(for url: URL) -> PhotoMetadataSummary? {
        let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, srcOpts as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, srcOpts as CFDictionary) as? [CFString: Any]
        else { return nil }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let aux = props[kCGImagePropertyExifAuxDictionary] as? [CFString: Any]
        let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any]

        let make = (tiff?[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let camera: String?
        if let m = model, !m.isEmpty {
            if let mk = make, !mk.isEmpty, !m.localizedCaseInsensitiveContains(mk) {
                camera = "\(mk) \(m)"
            } else {
                camera = m
            }
        } else if let mk = make, !mk.isEmpty {
            camera = mk
        } else {
            camera = nil
        }

        let lens = ((exif?[kCGImagePropertyExifLensModel] as? String)
                    ?? (aux?[kCGImagePropertyExifAuxLensModel] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let captureDate = ((exif?[kCGImagePropertyExifDateTimeOriginal] as? String)
                           ?? (tiff?[kCGImagePropertyTIFFDateTime] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var parts: [String] = []
        if let focal = (exif?[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue, focal > 0 {
            parts.append(String(format: "%.0f mm", focal))
        }
        if let fnum = (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue, fnum > 0 {
            parts.append(String(format: "f/%.1f", fnum))
        }
        if let exp = (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue, exp > 0 {
            if exp < 0.5 {
                parts.append("1/\(Int((1.0 / exp).rounded())) s")
            } else {
                parts.append(String(format: "%.1f s", exp))
            }
        }
        if let isos = exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber], let iso = isos.first {
            parts.append("ISO \(iso.intValue)")
        }
        let hasGPS = (gps?.isEmpty == false)
        if camera == nil && lens == nil && captureDate == nil && parts.isEmpty && !hasGPS { return nil }
        return PhotoMetadataSummary(
            camera: camera,
            lens: (lens?.isEmpty == false) ? lens : nil,
            captureDate: (captureDate?.isEmpty == false) ? captureDate : nil,
            exposureLine: parts.isEmpty ? nil : parts.joined(separator: "  ·  "),
            hasGPS: hasGPS
        )
    }
}
