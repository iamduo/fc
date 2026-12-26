import Foundation
import CryptoKit

enum RAWExposure: String, Codable, CaseIterable {
    case camera, linear
    var title: String { self == .camera ? "Camera Exposure" : "Linear RAW" }

    func caption(auto: Bool, cameraEV: Double?) -> String {
        if auto { return "Auto meters the scene in place of the selected RAW exposure." }
        if self == .linear { return "Use unadjusted RAW levels before your manual offset." }
        guard let cameraEV else { return "Reading camera exposure…" }
        if cameraEV == 0 { return "No camera offset for this file. This matches Linear RAW." }
        return String(format: "Camera baseline %+.2f EV. Your manual offset applies separately.", cameraEV)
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
