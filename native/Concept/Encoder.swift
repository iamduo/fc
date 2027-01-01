import SwiftUI
import AppKit

enum AxisControl: String, CaseIterable {
    case film = "Exposure", paper = "Paper", warmth = "Warmth", tint = "Tint"
    case grain = "Grain", halation = "Halation", diffusion = "Diffusion"

    var key: String? {
        switch self {
        case .film: return "film_ev"
        case .paper: return "print_ev"
        case .warmth: return "warmth"
        case .tint: return "tint"
        default: return nil
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .film: return -3...3
        case .paper: return -2...2
        case .warmth: return -0.6...0.6
        case .tint: return -0.45...0.45
        default: return 0...2
        }
    }
    var unit: String { self == .film || self == .paper ? "EV" : "" }
    var divisions: Int {
        switch self {
        case .film, .warmth, .tint: return 6
        default: return 4
        }
    }
    var span: Double { range.upperBound - range.lowerBound }
    var step: Double { unit == "EV" ? 0.1 : 0.01 }
    func available(_ material: String) -> Bool {
        if self == .paper { return material == "negative" }
        return key != nil || (material != "neutral" && material != "natural")
    }
    func read(_ edit: Edit) -> Double {
        switch self {
        case .grain: return edit.finish.grain
        case .halation: return edit.finish.halation
        case .diffusion: return edit.finish.diffusion
        default: return edit.manual[key ?? ""] ?? 0
        }
    }
    func write(_ input: Double, to edit: inout Edit) {
        let value = min(range.upperBound, max(range.lowerBound, (input * 100).rounded() / 100))
        switch self {
        case .grain: edit.finish.grain = value
        case .halation: edit.finish.halation = value
        case .diffusion: edit.finish.diffusion = value
        default: if let key { edit.manual[key] = value }
        }
    }
    func fraction(_ value: Double) -> Double { min(1, max(0, (value - range.lowerBound) / span)) }
    func label(_ value: Double) -> String {
        String(format: value > 0 && key != nil ? "%+.2f" : "%.2f", value == 0 ? 0 : value)
    }
    func mark(_ division: Int) -> String {
        let n = range.lowerBound + span * Double(division) / Double(divisions)
        if abs(n) < 0.001 { return "0" }
        let places = self == .tint ? 2 : (unit == "EV" ? 0 : 1)
        return String(format: (key == nil ? "%.*f" : "%+.*f"), places, n)
    }
}

struct Scale: View {
    let axis: AxisControl
    @Binding var value: Double
    @Environment(\.displayScale) private var displayScale
    private let inset: Double = 18

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 2 * inset)
            Canvas { ctx, size in
                let count = axis.divisions * 10
                let base = size.height * 0.60
                for i in 0...count {
                    let x = inset + width * Double(i) / Double(count)
                    let major = i % 10 == 0
                    let height = major ? 16.0 : (i % 5 == 0 ? 11.0 : 6.0)
                    let aligned = (x * displayScale).rounded() / displayScale
                    let line = CGRect(x: aligned, y: base - height, width: 1, height: height)
                    ctx.fill(Path(line), with: .color(Field.gray(major ? 217 : 117)))
                    if major {
                        let label = Text(axis.mark(i / 10)).font(Field.data).foregroundStyle(Field.silver)
                        ctx.draw(label, at: CGPoint(x: x, y: base + 14))
                    }
                }
                let x = inset + width * axis.fraction(value)
                var pointer = Path()
                pointer.move(to: .init(x: x - 4, y: base - 28))
                pointer.addLine(to: .init(x: x + 4, y: base - 28))
                pointer.addLine(to: .init(x: x, y: base - 22))
                pointer.closeSubpath()
                pointer.addRect(.init(x: x - 1, y: base - 24, width: 2, height: 26))
                ctx.fill(pointer, with: .color(Field.lamp))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                value = axis.range.lowerBound + (drag.location.x - inset) / width * axis.span
            })
        }
        .help("Click or drag to set \(axis.rawValue.lowercased())")
        .accessibilityHidden(true) // The adjacent wheel exposes the same setting.
    }
}

// Relative motion is independent of the point where the photographer grabbed the dial.
struct WheelInput: NSViewRepresentable {
    let move: (Double) -> Void
    let reset: () -> Void
    final class Wheel: NSView {
        var input: WheelInput
        var last = CGPoint.zero
        init(_ input: WheelInput) {
            self.input = input
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            last = event.locationInWindow
            if event.clickCount == 2 { input.reset() }
            NSCursor.closedHand.set()
        }
        override func mouseDragged(with event: NSEvent) {
            let p = event.locationInWindow
            input.move((p.x - last.x + p.y - last.y) / (event.modifierFlags.contains(.shift) ? 5 : 1))
            last = p
        }
        override func mouseUp(with event: NSEvent) { NSCursor.openHand.set() }
        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            let delta = abs(dy) >= abs(dx) ? dy : -dx
            input.move(delta * (event.hasPreciseScrollingDeltas ? 0.6 : 6))
        }
    }
    func makeNSView(context: Context) -> Wheel { Wheel(self) }
    func updateNSView(_ nsView: Wheel, context: Context) { nsView.input = self }
}

struct Encoder: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Canvas { ctx, size in
                ctx.translateBy(x: size.width / 2, y: size.height / 2)
                ctx.rotate(by: .degrees(-135))
                for i in 0...40 {
                    let major = i % 5 == 0
                    let tick = CGRect(x: -0.6, y: major ? -62 : -59, width: 1.2, height: major ? 7 : 4)
                    ctx.fill(Path(tick), with: .color(major ? Field.ink : Field.gray(131)))
                    ctx.rotate(by: .degrees(6.75))
                }
            }
            Circle().fill(Field.ink).frame(width: 101, height: 101)
                .shadow(color: .white, radius: 0.5, y: 1)
                .shadow(color: .black.opacity(0.36), radius: 2, y: 3)
                .shadow(color: .black.opacity(0.24), radius: 6, x: 2, y: 6)
            Circle().fill(LinearGradient(colors: [Field.gray(102), Field.ink, .black],
                                         startPoint: .top, endPoint: .bottom))
                .frame(width: 98, height: 98)
            Canvas { ctx, _ in
                ctx.translateBy(x: 50, y: 50)
                for _ in 0..<112 {
                    ctx.fill(Path(CGRect(x: -0.75, y: -49, width: 1.5, height: 8)), with: .color(.black.opacity(0.8)))
                    ctx.rotate(by: .degrees(360 / 112))
                }
            }.frame(width: 100, height: 100).rotationEffect(.degrees(270 * fraction - 135))
            Circle().fill(AngularGradient(colors: [Field.gray(49), Field.gray(35), Field.gray(45),
                                                    Field.gray(32), Field.gray(52), Field.gray(63), Field.gray(49)],
                                           center: .center))
                .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.05), .black.opacity(0.32)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [Field.gray(130), .black],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 1.1))
                .frame(width: 87, height: 87).offset(y: -1.5)
            Capsule().fill(Field.orange).frame(width: 3.5, height: 14).offset(y: -34)
                .rotationEffect(.degrees(270 * fraction - 135))
            HStack(spacing: 58) {
                Image(systemName: "minus")
                Image(systemName: "plus")
            }.font(.system(size: 10, weight: .bold)).foregroundStyle(Field.secondary).offset(y: 54)
        }.frame(width: 130, height: 130).accessibilityHidden(true)
    }
}

struct Dial: View {
    let axis: AxisControl
    @Binding var value: Double
    @State private var remainder = 0.0
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func move(_ amount: Double) {
        let through = value + remainder + amount * axis.span / 390
        let bounded = min(axis.range.upperBound, max(axis.range.lowerBound, through))
        let rounded = (bounded * 100).rounded() / 100
        remainder = bounded - rounded
        guard value != rounded else { return }
        if !reduceMotion, rounded == axis.read(Edit()) || !axis.range.contains(through) {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        value = rounded
    }

    var body: some View {
        Encoder(fraction: axis.fraction(value))
            .overlay {
                if enabled {
                    WheelInput(move: move, reset: { remainder = 0; value = axis.read(Edit()) })
                }
            }
            .help("Drag right or up, or scroll. Hold Shift while dragging for precision. Double-click to reset.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(axis.rawValue)
            .accessibilityValue("\(axis.label(value)) \(axis.unit)")
            .accessibilityAdjustableAction { direction in
                value += direction == .increment ? axis.step : -axis.step
            }
    }
}
