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
    var highlightRecovery: Bool?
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

    init(stock: String, area: Bool?, grain: Bool?, view: String?, variant: String?, variants: [StockVariant]?,
         highlightRecovery: Bool? = nil) {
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
            releases = [StockVersion(id: "v6", name: "v6 · Highlight recovery", highlightRecovery: true),
                        StockVersion(id: "v5", name: "v5 · Standard", highlightRecovery: false)]
            experiments = catalog.map { item in
                StockVersion(id: item.id, name: item.name, variant: item.id,
                             requiresRaw: item.isHighlightRecovery)
            }
        case "negative", "original", "ektachrome100", "provia100f", "velvia100", "kodachrome64":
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
        let fixedArea = ["velvia50", "cinestill800t", "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"].contains(stock)
        current = (releases + experiments).first { version in
            if let variant { return version.variant == variant }
            if let hr = version.highlightRecovery {
                return version.variant == nil && hr == (highlightRecovery == true)
            }
            return version.variant == nil && version.slideView == view &&
                (fixedArea || (version.stockGrain == (grain == true) &&
                    version.areaGrain == (area == true || grain == true)))
        }
        if let current { title = current.name + (current == releases.first ? " (default)" : "") }
        else if variant != nil { title = "Unavailable version" }
        else if releases.isEmpty { title = "" }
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

    func pixels(_ size: CGSize) -> CGRect {
        let x = min(size.width - 1, (rect.minX * size.width).rounded())
        let y = min(size.height - 1, (rect.minY * size.height).rounded())
        return CGRect(x: x, y: y, width: min(size.width - x, max(1, (rect.width * size.width).rounded())),
                      height: min(size.height - y, max(1, (rect.height * size.height).rounded())))
    }

    func source(_ r: CGRect) -> [Double] {
        [rect.minX + r.minX * rect.width, rect.minY + r.minY * rect.height,
         r.width * rect.width, r.height * rect.height]
    }

    func visible(_ box: [Double]?) -> CGRect? {
        guard let box, Self.valid(box) else { return nil }
        let r = Framing(box).rect.intersection(rect)
        guard !r.isEmpty else { return nil }
        return CGRect(x: (r.minX - rect.minX) / rect.width, y: (r.minY - rect.minY) / rect.height,
                      width: r.width / rect.width, height: r.height / rect.height)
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

    static func fitted(_ ratio: CGFloat) -> CGRect {
        let w = min(1, ratio), h = min(1, 1 / ratio)
        return CGRect(x: (1-w)/2, y: (1-h)/2, width: w, height: h)
    }
}
