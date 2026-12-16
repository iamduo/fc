import SwiftUI
import UIKit

enum Control: String, CaseIterable, Identifiable {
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
    func steps(at value: Double) -> [Double] {
        // Keep five different choices, including a pinned total outside normal travel.
        let below = Int(max(0, (value + limit) / step + 1e-7))
        let above = Int(max(0, (limit - value) / step + 1e-7))
        let current = max(4 - above, min(2, below))
        return (0..<5).map { value + Double($0 - current) * step }
    }
}

struct Stock: Decodable, Identifiable {
    let id, name, family: String
    let lab: [String: Double]
    let reason: String
    var paper: Bool { id == "negative" }
    var controls: [Control] { Control.allCases.filter { $0 != .paper || paper } }
}

struct Frame: Decodable, Identifiable {
    let id: Int
    let name: String
    let credit: String?
    let stocks: [Stock]

    static func load() throws -> [Frame] {
        guard let url = Bundle.main.url(forResource: "roll", withExtension: "json", subdirectory: "Proofs")
        else { throw CocoaError(.fileNoSuchFile) }
        let frames = try JSONDecoder().decode([Frame].self, from: Data(contentsOf: url))
        guard !frames.isEmpty, frames.allSatisfy({ !$0.stocks.isEmpty && $0.stocks.contains { $0.id == "neutral" } })
        else { throw CocoaError(.fileReadCorruptFile) }
        return frames
    }
    private static let cache: NSCache<NSString, UIImage> = {
        let images = NSCache<NSString, UIImage>()
        images.totalCostLimit = 96 * 1024 * 1024
        return images
    }()
    func printImage(_ stock: Stock, assisted: Bool) -> UIImage? {
        let key = "\(id)-\(stock.id)" + (assisted ? "-lab" : "")
        if let image = Self.cache.object(forKey: key as NSString) { return image }
        guard let url = Bundle.main.url(forResource: key, withExtension: "jpg", subdirectory: "Proofs"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        Self.cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
        return image
    }
}

struct Edit: Equatable {
    var index = 0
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
    var id: Int { frame.id }
    private(set) var edit = Edit()
    private var previous: [Edit] = []
    private var future: [Edit] = []
    var axis: Control = .exposure
    var point: CGPoint
    var audition: Double?
    var stock: Stock { frame.stocks[edit.index] }
    var current: Double { edit.offset(axis) }
    var choices: [Double] { axis.steps(at: current) }
    var canUndo: Bool { !previous.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var live: Edit {
        var copy = edit
        if let audition { copy.manual[axis] = audition }
        return copy
    }
    init(_ frame: Frame) {
        self.frame = frame
        // Initial loupe positions for the two study compositions.
        switch frame.name {
        case "Breakwater": point = CGPoint(x: 0.665, y: 0.716)
        case "Headland": point = CGPoint(x: 0.432, y: 0.438)
        default: point = CGPoint(x: 0.5, y: 0.5)
        }
    }
    private func restore(_ value: Edit) {
        audition = nil
        edit = value
        if !stock.controls.contains(axis) { axis = .exposure }
    }
    func update(_ change: (inout Edit) -> Void) {
        var copy = edit
        change(&copy)
        audition = nil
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
