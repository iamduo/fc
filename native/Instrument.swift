import SwiftUI

struct PlateHeader: View {
    var body: some View {
        HStack(spacing: 9) {
            ViewThatFits(in: .horizontal) {
                MatrixText("Film Computer", height: 15, color: .black)
                MatrixText("Film Computer", height: 13, color: .black)
                MatrixText("FC", height: 15, color: .black)
            }
            Spacer(minLength: 0)
            Text("(02)").font(.system(size: 12, weight: .medium, design: .monospaced)).fixedSize()
            Circle().fill(FilmIdentity.signal).frame(width: 10, height: 10)
        }
        .frame(height: 32).foregroundStyle(.black)
        .accessibilityElement(children: .ignore).accessibilityLabel("Film Computer 02")
    }
}

struct MaterialBadge: View {
    let name: String
    let detail: String
    var diverged = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 32, weight: .medium)).tracking(-1.2)
                    .lineLimit(1).minimumScaleFactor(0.55)
                HStack(spacing: 5) {
                    if diverged { Circle().fill(FilmIdentity.signal).frame(width: 6, height: 6) }
                    Text(detail.uppercased()).font(.system(size: 11, weight: .medium, design: .monospaced))
                        .tracking(0.6).foregroundStyle(.black.opacity(0.72))
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.down")
                .font(.system(size: 14, weight: .medium)).frame(width: 36, height: 36)
                .overlay(Circle().stroke(.black.opacity(0.42), lineWidth: 1))
        }
        .frame(height: 66).foregroundStyle(.black).contentShape(Rectangle())
    }
}

// A relative turn avoids a discontinuity when the finger crosses twelve
// o'clock. Inside the display the same control accepts a straight drag.
struct MeterTurn {
    let domain: ClosedRange<Double>
    let initial: Double
    private var angle: Double?
    private(set) var position: Double

    static func angle(at point: CGPoint, diameter: CGFloat) -> Double {
        atan2(point.y - diameter / 2, point.x - diameter / 2)
    }

    init(value: Double, domain: ClosedRange<Double>, start: CGPoint, diameter: CGFloat) {
        self.domain = domain
        position = value
        initial = value
        if hypot(start.x - diameter / 2, start.y - diameter / 2) >= diameter * 0.25 {
            angle = Self.angle(at: start, diameter: diameter)
        }
    }

    mutating func move(to point: CGPoint, translation: CGSize, diameter: CGFloat) -> Double {
        let extent = domain.upperBound - domain.lowerBound
        let raw: Double
        if let previous = angle {
            let current = Self.angle(at: point, diameter: diameter)
            let delta = current - previous
            raw = position + atan2(sin(delta), cos(delta)) * extent / (280 * .pi / 180)
            angle = current
        } else {
            raw = initial + (translation.width - translation.height) / (diameter * 1.6) * extent
        }
        position = min(domain.upperBound, max(domain.lowerBound, raw))
        return min(domain.upperBound, max(domain.lowerBound, (position * 100).rounded() / 100))
    }
}

private struct MeterRing: View {
    let fraction: Double
    let diameter: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let side = size.width
            let middle = CGPoint(x: side / 2, y: side / 2)
            func point(_ degrees: Double, radius: CGFloat) -> CGPoint {
                let theta = degrees * .pi / 180
                return CGPoint(x: middle.x + side * radius * sin(theta),
                               y: middle.y - side * radius * cos(theta))
            }
            func track(_ from: Double, _ to: Double, _ radius: CGFloat, _ width: CGFloat, _ tint: Color) {
                guard to > from else { return }
                var p = Path()
                p.addArc(center: middle, radius: side * radius, startAngle: .degrees(from - 90),
                         endAngle: .degrees(to - 90), clockwise: false)
                ctx.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            // Four translucent light guides have different lengths. The gap at
            // the foot of the ring leaves space for the unit and the two limits.
            let index = -140 + fraction * 280
            for (start, end) in [(-140.0, -118.0), (-111, -38), (-31, 75), (82, 140)] {
                track(start, end, 0.44, side * 0.037, .black.opacity(0.8))
                track(start, end, 0.44, side * 0.029, .white.opacity(0.20))
                track(start, min(index, end), 0.44, side * 0.029, .white)
            }
            for n in -30...30 {
                let angle = Double(n) * 140 / 30
                let major = n.isMultiple(of: 5)
                var p = Path()
                p.move(to: point(angle, radius: major ? 0.339 : 0.365))
                p.addLine(to: point(angle, radius: 0.381))
                ctx.stroke(p, with: .color(.white.opacity(major ? 0.9 : 0.44)), lineWidth: major ? 1.45 : 1)
            }
            var pointer = Path()
            pointer.move(to: point(index, radius: 0.316))
            pointer.addLine(to: point(index, radius: 0.392))
            ctx.stroke(pointer, with: .color(FilmIdentity.signal), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            let lamp = point(index, radius: 0.44)
            let lampRadius = side * 0.026
            ctx.fill(Path(ellipseIn: CGRect(x: lamp.x - lampRadius, y: lamp.y - lampRadius,
                                             width: lampRadius * 2, height: lampRadius * 2)),
                     with: .color(FilmIdentity.signal))
        }
        .frame(width: diameter, height: diameter)
    }
}

struct GlyphMeter: View {
    let value: Double
    let domain: ClosedRange<Double>
    let step: Double
    let title: String
    let unit: String
    let diameter: CGFloat
    let onBegin: () -> Void
    let onPreview: (Double) -> Void
    let onCommit: (Double) -> Void
    let onPress: () -> Void

    @SwiftUI.State private var turn: MeterTurn?
    @SwiftUI.State private var last: Double?
    @GestureState private var touching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var formatted: String {
        let v = last ?? value
        return String(format: v > 0.0049 ? "%+.2f" : "%.2f", abs(v) < 0.005 ? 0 : v)
    }

    private var fraction: Double {
        let v = last ?? value
        return min(1, max(0, (v - domain.lowerBound) / max(0.01, domain.upperBound - domain.lowerBound)))
    }

    private func finishTurn() {
        guard let final = last else { return }
        turn = nil
        last = nil
        onCommit(final)
    }

    private func adjust(_ sign: Double) {
        let next = min(domain.upperBound, max(domain.lowerBound, value + sign * step))
        guard next != value else { return }
        onBegin()
        onPreview(next)
        onCommit(next)
    }

    private var face: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.21), Color(white: 0.08)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.black, lineWidth: 1.2))
                .shadow(color: .black.opacity(0.20), radius: 3, y: 3)
            Circle().fill(Color(white: 0.055)).padding(diameter * 0.099)
            MeterRing(fraction: fraction, diameter: diameter)
            VStack(spacing: diameter * 0.048) {
                Text(title.uppercased()).font(.system(size: max(9, diameter * 0.041), weight: .medium, design: .monospaced))
                    .tracking(0.7).lineLimit(1).minimumScaleFactor(0.65).frame(width: diameter * 0.51)
                MatrixText(formatted, height: diameter * (formatted.count > 4 ? 0.147 : 0.17))
                Text(unit.isEmpty ? "OFFSET" : unit)
                    .font(.system(size: max(10, diameter * 0.047), weight: .medium, design: .monospaced))
                    .tracking(1.1)
            }
            .foregroundStyle(Color.white.opacity(0.84))
            HStack {
                Text(domain.lowerBound.formatted(.number.precision(.fractionLength(0...2))))
                Spacer()
                Text("+" + domain.upperBound.formatted(.number.precision(.fractionLength(0...2))))
            }
            .font(.system(size: max(9, diameter * 0.042), design: .monospaced))
            .foregroundStyle(.white.opacity(0.78))
            .frame(width: diameter * 0.45).offset(y: diameter * 0.31)
            Capsule().fill(.white).frame(width: diameter * 0.135, height: diameter * 0.022)
                .offset(y: diameter * 0.439)
        }
        .frame(width: diameter, height: diameter)
    }

    var body: some View {
        face.contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, state, _ in state = true }
                .onChanged { gesture in
                    guard turn != nil || hypot(gesture.translation.width, gesture.translation.height) > 3 else { return }
                    if turn == nil {
                        turn = MeterTurn(value: value, domain: domain, start: gesture.startLocation, diameter: diameter)
                        onBegin()
                    }
                    guard let next = turn?.move(to: gesture.location, translation: gesture.translation, diameter: diameter),
                          next != last else { return }
                    let previous = last ?? value
                    if next == domain.lowerBound || next == domain.upperBound ||
                        (previous < 0 && next >= 0) || (previous > 0 && next <= 0) {
                        FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
                    }
                    last = next
                    onPreview(next)
                }
                .onEnded { _ in
                    if turn == nil { onPress() } else { finishTurn() }
                }
            )
            .onChange(of: touching) { _, active in if !active { finishTurn() } }
            .onDisappear { finishTurn() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + " dial")
            .accessibilityValue(formatted + " " + unit)
            .accessibilityIdentifier("glyph-meter")
            .accessibilityAction { onPress() }
            .accessibilityAdjustableAction { direction in adjust(direction == .increment ? 1 : -1) }
            .help("Turn the ring or drag across the display to adjust. Click for precise entry.")
    }
}
