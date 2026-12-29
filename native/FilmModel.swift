import Foundation
import CryptoKit
import ImageIO

enum UnderReviewCategory: String, CaseIterable, Identifiable {
    case colorNegative = "Color Negative"
    case cinema = "Cinema"
    case reversal = "Reversal"

    var id: String { rawValue }
    var title: String { rawValue }

    static let cinemaIDs: Set<String> = [
        "vision3_50d", "vision3_200t", "vision3_500t",
        "eterna500", "eterna_vivid500", "exr_100t", "eastman_5247",
    ]

    static func category(for stockID: String, isSlide: Bool, defaultPaper: String? = nil) -> UnderReviewCategory {
        if isSlide { return .reversal }
        if defaultPaper == "kodak_2383" || cinemaIDs.contains(stockID) { return .cinema }
        return .colorNegative
    }
}

enum RAWExposure: String, Codable, CaseIterable {
    case camera, linear
    static let currentProfileVersion = 2
    var title: String { self == .camera ? "Camera Exposure" : "Linear RAW" }

    func caption(auto: Bool, cameraEV: Double?, toneCurve: Bool = false) -> String {
        if auto { return "Auto meters the scene before your manual adjustment." }
        if self == .linear { return "0 EV uses the linear RAW levels." }
        if !toneCurve && cameraEV == 0 { return "No profile gain for this file. 0 EV matches Linear RAW." }
        return "0 EV uses the camera profile. The film determines the final look."
    }

    // Metadata is for display only. The exposure bias is already reflected in
    // the capture. Read just the header when the user opens the details.
    static func compensation(at url: URL) async -> Double? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let bias = exif[kCGImagePropertyExifExposureBiasValue] as? NSNumber,
              bias.doubleValue.isFinite else { return nil }
        return bias.doubleValue
    }

    func details(auto: Bool, cameraEV: Double?, compensation: Double?, toneCurve: Bool = false) -> String {
        func ev(_ value: Double) -> String { value == 0 ? "0 EV" : String(format: "%+.2f EV", value) }
        var lines = [String]()
        if let compensation {
            lines.append("In-camera compensation \(ev(compensation)) is already in the capture.")
        }
        if auto { lines.append("Auto replaces the selected RAW setting.") }
        else if self == .linear { lines.append("RAW profile gain 0 EV.") }
        else if toneCurve { lines.append("The X2D 100C tone curve applies before film exposure.") }
        else if let cameraEV { lines.append("RAW profile gain \(ev(cameraEV)) before film.") }
        else { lines.append("Reading the camera profile…") }
        return lines.joined(separator: "\n")
    }
}

struct VirtualStock: Codable, Hashable {
    var name: String
    let parent, revision, renderer, transform: String
    let changes: [String:Double]

    // The worker hashes compact sorted JSON with float values, including
    // the decimal point on integral doubles. Axis keys are fixed ASCII.
    var fingerprint: String {
        let body = changes.keys.sorted().map { "\"\($0)\":\(changes[$0]!)" }.joined(separator: ",")
        return SHA256.hash(data: Data((renderer + transform + "{" + body + "}").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    static let libraryKey = "FilmComputer.virtualStocks.v1"
    static func library(_ storage: UserDefaults) -> [VirtualStock] {
        guard let bytes = storage.data(forKey: libraryKey),
              let stocks = try? JSONDecoder().decode([VirtualStock].self, from: bytes) else { return [] }
        return stocks
    }
    static func remove(_ stock: VirtualStock, from storage: UserDefaults = .standard) -> [VirtualStock] {
        let updated = library(storage).filter { $0 != stock }
        if let encoded = try? JSONEncoder().encode(updated) {
            storage.set(encoded, forKey: libraryKey)
        }
        return updated
    }
}

// An independent renderer has a catalog identity of its own. Historical
// versions still use the original grain and viewing fields on the wire.
struct StockVariant: Decodable, Identifiable {
    let id, name, model: String
    var fastModel: String?
    var stock: String?
    var supersedes: String?
    var kind: String?
    var isHighlightRecovery: Bool { kind == "highlight_recovery" }

    static func current(_ id: String?, in variants: [StockVariant]?) -> String? {
        guard let id else { return nil }
        return variants?.first(where: { $0.supersedes == id })?.id ?? id
    }
}

struct StockVersion: Identifiable, Equatable {
    let id, name: String
    var areaGrain = true
    var stockGrain = false
    var slideView: String?
    var variant: String?
    var requiresRaw = false
    var negativeFidelity: Bool?
}

struct StockVersions {
    let releases: [StockVersion]
    let experiments: [StockVersion]
    let current: StockVersion?
    let title: String
    var supportsStockGrain: Bool { experiments.contains(where: \.stockGrain) }
    var badge: String? {
        guard !releases.isEmpty, current != releases.first else { return nil }
        guard let current else { return title.components(separatedBy: " · ").last }
        if current.variant != nil { return current.name.components(separatedBy: " · ").first }
        return current.stockGrain ? "Stock grain" : current.id
    }

    static let standardNegatives: Set<String> = [
        "pro400h", "ektar100", "vision3_250d", "aerocolor125",
        "gold200", "portra160", "portra800", "ultramax400", "superia400", "fujic200",
        "vision3_50d", "vision3_200t", "vision3_500t",
        "natura1600", "reala100", "pro160s", "pro160c",
        "eterna500", "eterna_vivid500", "agfa_vista100", "vericolor3",
        "exr_100t", "eastman_5247",
    ]

    init(stock: String, area: Bool?, grain: Bool?, view: String?, variant: String?, variants: [StockVariant]?,
         negativeFidelity: Bool? = nil) {
        let slides = view != nil
        let scan = slides ? "lab_scan" : nil
        let areaVersion = StockVersion(id: "v2", name: slides ? "v2 · Lab Scan" : "v2 · Area grain", slideView: scan)
        let pointVersion = StockVersion(id: "v1", name: slides ? "v1 · Lab Scan, point grain" : "v1 · Point grain",
                                        areaGrain: false, slideView: scan)
        switch stock {
        case "velvia50", "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200":
            releases = [StockVersion(id: "v2", name: "v2 · Lightbox", slideView: "lightbox"),
                        StockVersion(id: "v1", name: "v1 · Lab Scan", slideView: scan)]
            experiments = []
        case "cinestill800t":
            let catalog = variants ?? []
            releases = [StockVersion(id: "v7", name: "v7 · Fidelity", negativeFidelity: true),
                        StockVersion(id: "v5", name: "v5 · Standard", negativeFidelity: false)]
            experiments = catalog.map { item in
                StockVersion(id: item.id, name: item.name, variant: item.id,
                             requiresRaw: item.isHighlightRecovery)
            }
        case "negative":
            let fidelity = StockVersion(id: "v3", name: "v3 · Fidelity", negativeFidelity: true)
            let areaNeg = StockVersion(id: "v2", name: "v2 · Area grain", negativeFidelity: false)
            let pointNeg = StockVersion(id: "v1", name: "v1 · Point grain", areaGrain: false, negativeFidelity: false)
            releases = [fidelity, areaNeg, pointNeg]
            experiments = [StockVersion(id: "grain", name: "v2 · Stock grain", stockGrain: true, negativeFidelity: false)]
        case let neg where Self.standardNegatives.contains(neg):
            releases = [StockVersion(id: "v2", name: "v2 · Fidelity", negativeFidelity: true),
                        StockVersion(id: "v1", name: "v1 · Standard", negativeFidelity: false)]
            experiments = []
        case "original", "ektachrome100", "provia100f", "velvia100", "kodachrome64":
            let lightbox = StockVersion(id: "v3", name: "v3 · Lightbox", slideView: "lightbox")
            releases = (slides ? [lightbox] : []) + [areaVersion, pointVersion]
            let grainTrial = StockVersion(id: "grain", name: slides ? "v2 · Lab Scan, stock grain" : "v2 · Stock grain",
                                          stockGrain: true, slideView: scan)
            let catalog = variants ?? []
            let archived = Set(catalog.compactMap(\.supersedes))
            experiments = catalog.compactMap { item in
                // Only surface an archived filter calibration on the edit using it.
                if archived.contains(item.id) {
                    guard item.id == variant else { return nil }
                    let label = item.name.components(separatedBy: " · ")[0] + " · Legacy filters"
                    return StockVersion(id: item.id, name: label, variant: item.id)
                }
                return StockVersion(id: item.id, name: item.name, variant: item.id)
            } + [grainTrial]
        default:
            releases = []
            experiments = []
        }
        // A view and a grain override can also be combined manually. Never
        // label those edits as the default, or normalize them on open.
        let fixedArea = Self.standardNegatives.contains(stock) ||
            ["velvia50", "cinestill800t", "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"].contains(stock)
        current = (releases + experiments).first { version in
            if let variant { return version.variant == variant }
            guard version.variant == nil, version.slideView == view else { return false }
            if let fid = version.negativeFidelity, fid != negativeFidelity { return false }
            return fixedArea || (version.stockGrain == (grain == true) &&
                version.areaGrain == (area == true || grain == true))
        }
        if let current { title = current.name + (current == releases.first ? " (default)" : "") }
        else if variant != nil { title = "Unavailable version" }
        else if releases.isEmpty { title = "" }
        else if !slides { title = "Custom" }
        else { title = grain == true ? "Lightbox · Stock grain" : "Lightbox · Point grain" }
    }
}

// Older edits and recipes have a single 81C flag. Preserve its wire format.
enum LensFilter: String, Codable, CaseIterable {
    case warmLight = "81A", warmMed = "81B", warm = "81C", amber = "85B"
    case coolLight = "82A", cool = "82B", blue = "80A"
}

enum FilmOptions {
    static let gates = [16, 24, 36, 56, 69, 90, 120]
    static let intervals = [1.0 / 3, 0.5, 1.0]
}

struct FilmRoll: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    let created: Date
    var frames: [String] = []
    var recent: [String] = []
    var stockID: String

    mutating func remember(_ id: String) {
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 16 { recent.removeLast() }
    }
}

// Store only references alongside the existing original folders. Photographs
// missing from the index, including pre-library imports, are always singles.
struct LibraryIndex: Codable {
    var rolls: [FilmRoll] = []
    var picks: Set<String> = []

    var nextRollName: String {
        var number = rolls.count + 1
        while rolls.contains(where: { $0.name == "Roll " + String(format: "%02d", number) }) { number += 1 }
        return "Roll " + String(format: "%02d", number)
    }

    mutating func reconcile(_ available: Set<String>) {
        var remaining = available
        picks.formIntersection(available)
        for i in rolls.indices {
            rolls[i].frames = rolls[i].frames.filter { remaining.remove($0) != nil }
            let members = Set(rolls[i].frames)
            rolls[i].recent.removeAll { !members.contains($0) }
        }
        rolls.removeAll { $0.frames.isEmpty }
    }
}

// Discrete orientation + fine straighten applied after film development and before cropping.
// Identity geometry is always omitted from JSON and recipes to keep older formats untouched.
struct CropGeometry: Codable, Equatable, Hashable {
    var rotate: Int = 0        // 0, 90, 180, 270 clockwise
    var flip_h: Bool = false   // horizontal mirror after discrete rotation
    var flip_v: Bool = false   // vertical mirror after discrete rotation
    var angle: Double = 0.0    // fine clockwise straighten in degrees [-45, +45]

    static let identity = CropGeometry()

    var isIdentity: Bool {
        rotate == 0 && !flip_h && !flip_v && abs(angle) < 1e-6
    }

    var hasStraighten: Bool { abs(angle) >= 1e-6 }

    var canonical: CropGeometry? {
        var r = ((rotate % 360) + 360) % 360
        if ![0, 90, 180, 270].contains(r) { r = 0 }
        var fh = flip_h, fv = flip_v
        if fh && fv {
            r = (r + 180) % 360
            fh = false; fv = false
        }
        let clampedAngle = min(45.0, max(-45.0, angle.isFinite ? angle : 0.0))
        let roundedAngle = abs(clampedAngle) < 1e-6 ? 0.0 : (clampedAngle * 10000).rounded() / 10000
        let result = CropGeometry(rotate: r, flip_h: fh, flip_v: fv, angle: roundedAngle)
        return result.isIdentity ? nil : result
    }

    static func valid(_ g: CropGeometry) -> Bool {
        [0, 90, 180, 270].contains(g.rotate) && g.angle.isFinite && abs(g.angle) <= 45.0001
    }

    func orientedSize(_ size: CGSize) -> CGSize {
        (rotate == 90 || rotate == 270) ? CGSize(width: size.height, height: size.width) : size
    }

    func rotatedCW() -> CropGeometry {
        CropGeometry(rotate: (rotate + 90) % 360, flip_h: flip_v, flip_v: flip_h, angle: angle).canonical ?? .identity
    }

    func rotatedCCW() -> CropGeometry {
        CropGeometry(rotate: (rotate + 270) % 360, flip_h: flip_v, flip_v: flip_h, angle: angle).canonical ?? .identity
    }

    func flippedHorizontal() -> CropGeometry {
        CropGeometry(rotate: rotate, flip_h: !flip_h, flip_v: flip_v, angle: -angle).canonical ?? .identity
    }

    func flippedVertical() -> CropGeometry {
        CropGeometry(rotate: rotate, flip_h: flip_h, flip_v: !flip_v, angle: -angle).canonical ?? .identity
    }

    var json: [String: Any] {
        ["rotate": rotate, "flip_h": flip_h, "flip_v": flip_v, "angle": angle]
    }
}

// Top-left coordinates in the oriented full negative. The wire format matches
// Settings.crop on the desktop. Round origin and extent independently.
struct Framing {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    let rect: CGRect

    static func valid(_ v: [Double]) -> Bool {
        v.count == 4 && v[0] >= 0 && v[1] >= 0 && v[2] > 0 && v[3] > 0 &&
        v[0] + v[2] <= 1.0000001 && v[1] + v[3] <= 1.0000001
    }

    init(_ value: [Double]?) {
        if let v = value, Self.valid(v) {
            rect = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
        } else { rect = Self.full }
    }

    func pixels(_ size: CGSize, geometry: CropGeometry? = nil) -> CGRect {
        let oriented = geometry?.orientedSize(size) ?? size
        let x = min(oriented.width - 1, (rect.minX * oriented.width).rounded())
        let y = min(oriented.height - 1, (rect.minY * oriented.height).rounded())
        return CGRect(x: x, y: y,
                      width: min(oriented.width - x, max(1, (rect.width * oriented.width).rounded())),
                      height: min(oriented.height - y, max(1, (rect.height * oriented.height).rounded())))
    }

    /// Map a normalized point in the cropped/transformed view back to raw source normalized coordinates.
    func mapOutputPointToSource(_ pt: CGPoint, sourceSize: CGSize, geometry: CropGeometry?) -> CGPoint {
        var u = rect.minX + pt.x * rect.width
        var v = rect.minY + pt.y * rect.height
        guard let g = geometry, !g.isIdentity else { return CGPoint(x: u, y: v) }
        let oriented = g.orientedSize(sourceSize)
        let w1 = max(1, oriented.width), h1 = max(1, oriented.height)
        if g.hasStraighten {
            let rad = g.angle * .pi / 180.0
            let c = cos(rad), s = sin(rad)
            let dx = (u - 0.5) * w1, dy = (v - 0.5) * h1
            u = 0.5 + (dx * c + dy * s) / w1
            v = 0.5 + (-dx * s + dy * c) / h1
        }
        if g.flip_h { u = 1 - u }
        if g.flip_v { v = 1 - v }
        switch g.rotate {
        case 90: return CGPoint(x: v, y: 1 - u)
        case 180: return CGPoint(x: 1 - u, y: 1 - v)
        case 270: return CGPoint(x: 1 - v, y: u)
        default: return CGPoint(x: u, y: v)
        }
    }

    /// Map a normalized point in raw source coordinates to the cropped/transformed view coordinates.
    func mapSourcePointToOutput(_ pt: CGPoint, sourceSize: CGSize, geometry: CropGeometry?) -> CGPoint {
        var u = pt.x, v = pt.y
        if let g = geometry, !g.isIdentity {
            switch g.rotate {
            case 90: let nx = 1 - v, ny = u; u = nx; v = ny
            case 180: u = 1 - u; v = 1 - v
            case 270: let nx = v, ny = 1 - u; u = nx; v = ny
            default: break
            }
            if g.flip_h { u = 1 - u }
            if g.flip_v { v = 1 - v }
            if g.hasStraighten {
                let oriented = g.orientedSize(sourceSize)
                let w1 = max(1, oriented.width), h1 = max(1, oriented.height)
                let rad = g.angle * .pi / 180.0
                let c = cos(rad), s = sin(rad)
                let dx = (u - 0.5) * w1, dy = (v - 0.5) * h1
                u = 0.5 + (dx * c - dy * s) / w1
                v = 0.5 + (dx * s + dy * c) / h1
            }
        }
        return CGPoint(x: (u - rect.minX) / rect.width, y: (v - rect.minY) / rect.height)
    }

    func source(_ r: CGRect, sourceSize: CGSize? = nil, geometry: CropGeometry? = nil) -> [Double] {
        guard let g = geometry, !g.isIdentity, let sz = sourceSize else {
            return [rect.minX + r.minX * rect.width, rect.minY + r.minY * rect.height,
                    r.width * rect.width, r.height * rect.height]
        }
        let corners = [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY),
        ].map { mapOutputPointToSource($0, sourceSize: sz, geometry: g) }
        let minX = max(0, min(1, corners.map(\.x).min() ?? 0))
        let maxX = max(minX + 1e-4, min(1, corners.map(\.x).max() ?? 1))
        let minY = max(0, min(1, corners.map(\.y).min() ?? 0))
        let maxY = max(minY + 1e-4, min(1, corners.map(\.y).max() ?? 1))
        return [minX, minY, maxX - minX, maxY - minY]
    }

    func visible(_ box: [Double]?, sourceSize: CGSize? = nil, geometry: CropGeometry? = nil) -> CGRect? {
        guard let box, Self.valid(box) else { return nil }
        guard let g = geometry, !g.isIdentity, let sz = sourceSize else {
            let r = Framing(box).rect.intersection(rect)
            guard !r.isEmpty else { return nil }
            return CGRect(x: (r.minX - rect.minX) / rect.width, y: (r.minY - rect.minY) / rect.height,
                          width: r.width / rect.width, height: r.height / rect.height)
        }
        let b = Framing(box).rect
        let corners = [
            CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY),
            CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY),
        ].map { mapSourcePointToOutput($0, sourceSize: sz, geometry: g) }
        let mapped = CGRect(
            x: corners.map(\.x).min() ?? 0,
            y: corners.map(\.y).min() ?? 0,
            width: max(0, (corners.map(\.x).max() ?? 0) - (corners.map(\.x).min() ?? 0)),
            height: max(0, (corners.map(\.y).max() ?? 0) - (corners.map(\.y).min() ?? 0))
        ).intersection(Self.full)
        return mapped.isEmpty ? nil : mapped
    }

    /// Check whether all four corners of `r` in oriented [0,1]^2 stay inside the source rotated CW by `angle`.
    static func isInsideRotated(_ r: CGRect, aspect: CGFloat, angle: Double) -> Bool {
        guard abs(angle) >= 1e-6 else {
            return r.minX >= -1e-6 && r.minY >= -1e-6 && r.maxX <= 1 + 1e-6 && r.maxY <= 1 + 1e-6
        }
        let rad = angle * .pi / 180.0
        let c = CGFloat(cos(rad)), s = CGFloat(sin(rad))
        let a = max(1e-4, aspect)
        let cx = r.midX - 0.5, cy = r.midY - 0.5
        let cu = (cx * a * c + cy * s) / a
        let cv = -cx * a * s + cy * c
        let hw = r.width * 0.5, hh = r.height * 0.5
        let rx = hw * abs(c) + hh * abs(s) / a
        let ry = hw * a * abs(s) + hh * abs(c)
        return abs(cu) + rx <= 0.5 + 1e-6 && abs(cv) + ry <= 0.5 + 1e-6
    }

    /// Largest inscribed rectangle centered at `r.center` (shrinking proportionally if needed)
    /// so zero black corners appear when rotated by `angle` degrees.
    static func inscribed(_ r: CGRect, aspect: CGFloat, angle: Double) -> CGRect {
        let clamped = CGRect(
            x: max(0, min(1 - r.width, r.minX)),
            y: max(0, min(1 - r.height, r.minY)),
            width: min(1, max(0.04, r.width)),
            height: min(1, max(0.04, r.height))
        )
        guard abs(angle) >= 1e-6 else { return clamped }
        let rad = angle * .pi / 180.0
        let c = CGFloat(cos(rad)), s = CGFloat(sin(rad))
        let a = max(1e-4, aspect)

        // First pull center inside the rotated source bounds if needed
        var cx = clamped.midX - 0.5
        var cy = clamped.midY - 0.5
        let cu = (cx * a * c + cy * s) / a
        let cv = -cx * a * s + cy * c
        let limU = CGFloat(0.48), limV = CGFloat(0.48)
        let clampedU = max(-limU, min(limU, cu))
        let clampedV = max(-limV, min(limV, cv))
        if clampedU != cu || clampedV != cv {
            cx = (clampedU * a * c - clampedV * s) / a
            cy = clampedU * a * s + clampedV * c
        }
        let availU = max(1e-4, 0.5 - abs(clampedU))
        let availV = max(1e-4, 0.5 - abs(clampedV))
        let hw = clamped.width * 0.5
        let hh = clamped.height * 0.5
        let reqU = hw * abs(c) + hh * abs(s) / a
        let reqV = hw * a * abs(s) + hh * abs(c)
        let scale = min(1.0, availU / max(1e-6, reqU), availV / max(1e-6, reqV))
        let nw = max(0.04, clamped.width * scale)
        let nh = max(0.04, clamped.height * scale)
        return CGRect(x: 0.5 + cx - nw * 0.5, y: 0.5 + cy - nh * 0.5, width: nw, height: nh)
    }

    /// Largest centered rectangle with normalized width/height ratio `normalizedRatio` inside rotated frame.
    static func fitted(_ normalizedRatio: CGFloat, aspect: CGFloat = 1, angle: Double = 0) -> CGRect {
        guard abs(angle) >= 1e-6 else {
            let w = min(1, normalizedRatio), h = min(1, 1 / normalizedRatio)
            return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
        }
        let rad = angle * .pi / 180.0
        let ac = CGFloat(abs(cos(rad))), as_ = CGFloat(abs(sin(rad)))
        let a = max(1e-4, aspect)
        let rPx = normalizedRatio * a
        let t1 = (0.5 * a) / max(1e-6, rPx * ac + as_)
        let t2 = 0.5 / max(1e-6, rPx * as_ + ac)
        let t = min(t1, t2)
        let w = min(1, max(0.04, 2 * t * normalizedRatio))
        let h = min(1, max(0.04, 2 * t))
        return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    /// Clamp a translated rectangle to stay strictly inside the rotated source bounds.
    static func clampMove(_ r: CGRect, aspect: CGFloat, angle: Double) -> CGRect {
        guard abs(angle) >= 1e-6 else {
            return CGRect(x: min(1 - r.width, max(0, r.minX)),
                          y: min(1 - r.height, max(0, r.minY)),
                          width: r.width, height: r.height)
        }
        let rad = angle * .pi / 180.0
        let c = CGFloat(cos(rad)), s = CGFloat(sin(rad))
        let a = max(1e-4, aspect)
        let hw = r.width * 0.5, hh = r.height * 0.5
        let rx = hw * abs(c) + hh * abs(s) / a
        let ry = hw * a * abs(s) + hh * abs(c)
        let maxU = max(0, 0.5 - rx)
        let maxV = max(0, 0.5 - ry)
        let cx = r.midX - 0.5, cy = r.midY - 0.5
        let cu = max(-maxU, min(maxU, (cx * a * c + cy * s) / a))
        let cv = max(-maxV, min(maxV, -cx * a * s + cy * c))
        let ncx = (cu * a * c - cv * s) / a
        let ncy = cu * a * s + cv * c
        return CGRect(x: 0.5 + ncx - hw, y: 0.5 + ncy - hh, width: r.width, height: r.height)
    }

    /// Transform a normalized crop rect under a single 90° CW/CCW rotation or H/V flip.
    static func rotateRectCW(_ r: CGRect) -> CGRect {
        CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
    }
    static func rotateRectCCW(_ r: CGRect) -> CGRect {
        CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
    }
    static func flipRectH(_ r: CGRect) -> CGRect {
        CGRect(x: 1 - r.maxX, y: r.minY, width: r.width, height: r.height)
    }
    static func flipRectV(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    // LibRaw sizes before orientation, followed by its two sensor-relative
    // insets. Prefer DefaultUserCrop over DefaultCrop, then apply flip bits.
    static func camera(_ data: [Int]) -> CGRect? {
        guard data.count == 14 else { return nil }
        let h = CGFloat(data[0]), w = CGFloat(data[1]), flip = data[4]
        guard w > 0, h > 0 else { return nil }
        var r = full
        for i in [10, 6] {
            guard data[i] < 65535, data[i+1] < 65535, data[i+2] > 0, data[i+3] > 0 else { continue }
            let box = CGRect(x: CGFloat(data[i]-data[3])/w, y: CGFloat(data[i+1]-data[2])/h,
                             width: CGFloat(data[i+2])/w, height: CGFloat(data[i+3])/h)
            let clipped = box.intersection(full)
            guard !clipped.isEmpty else { continue }
            r = clipped
            break
        }
        if r == full, (99...10000).contains(data[5]) {
            let ratio = CGFloat(data[5]) / 1000 * h / w
            if abs(ratio - 1) > 0.02 { r = fitted(ratio) }
        }
        guard r != full else { return nil }
        if flip & 1 != 0 { r.origin.x = 1 - r.maxX }
        if flip & 2 != 0 { r.origin.y = 1 - r.maxY }
        if flip & 4 != 0 { r = CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) }
        return r
    }

    static func cameraCrop(_ data: [Int]) -> [Double]? {
        guard let box = camera(data) else { return nil }
        return [box.minX, box.minY, box.width, box.height]
    }
}
