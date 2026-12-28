import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

enum FilmIdentity {
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func ink(_ hex: Int) -> CGColor {
        let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
        return CGColor(colorSpace: rgb, components: components + [1])!
    }

    static let signalCG = ink(0xff4038)
    static let signal = Color(cgColor: signalCG)
    static let paper = Color(cgColor: ink(0xeaeae7))
    static let surround = Color(white: 0.035)
    static let panel = Color(white: 0.124)
    static let silver = Color(white: 0.74)
    static let rule = Color.white.opacity(0.19)

    // The broken perimeter matches the meter. Only large marks carry the
    // dot display so the toolbar version stays legible at a glance.
    static func drawMark(in context: CGContext, rect: CGRect, monochrome: Bool = false) {
        let side = min(rect.width, rect.height)
        let scale = side / 26
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        let light = ink(monochrome ? 0x161616 : 0xf6f6f4)
        context.setStrokeColor(light)
        func arc(_ radius: CGFloat, _ width: CGFloat, _ start: CGFloat, _ end: CGFloat) {
            context.setLineWidth(width)
            context.addArc(center: .zero, radius: radius, startAngle: start * .pi / 180,
                           endAngle: end * .pi / 180, clockwise: false)
            context.strokePath()
        }
        let detailed = !monochrome && side > 120
        if detailed {
            arc(11.6, 1, 130, 152)
            arc(11.6, 1, 161, 230)
            arc(11.6, 1, 239, 345)
            arc(11.6, 1, 354, 410)
            context.setFillColor(light)
            context.fill(CGRect(x: -1.7, y: 11.3, width: 3.4, height: 0.6))
            let columns = [62, 65, 65, 65, 62, 0, 98, 81, 73, 73, 70]
            for (x, column) in columns.enumerated() {
                for y in 0..<7 where column & (1 << y) != 0 {
                    let center = CGPoint(x: CGFloat(x - 5) * 1.38, y: CGFloat(y - 3) * 1.38)
                    context.fillEllipse(in: CGRect(x: center.x - 0.56, y: center.y - 0.56, width: 1.12, height: 1.12))
                }
            }
        } else {
            arc(11, 3, 6, 115)
            arc(11, 3, 139, 278)
            arc(5.5, 2.7, -68, 193)
        }
        context.setFillColor(monochrome ? light : signalCG)
        let radius: CGFloat = detailed ? 1.38 : 2.75
        context.fillEllipse(in: CGRect(x: 8.1 - radius, y: -8.1 - radius, width: radius * 2, height: radius * 2))
    }

    static func drawIndex(in context: inout GraphicsContext, x: CGFloat, top: CGFloat = 1.5, height: CGFloat = 18.5) {
        let ink = GraphicsContext.Shading.color(signal)
        context.fill(Path(ellipseIn: CGRect(x: x - 3, y: top, width: 6, height: 6)), with: ink)
        context.fill(Path(CGRect(x: x - 1, y: top + 4, width: 2, height: max(4, height - 4))), with: ink)
    }

    @MainActor static func detentHaptic(reduceMotion: Bool) {
        guard !reduceMotion else { return }
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #elseif os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
}

struct FilmMark: View {
    var width: CGFloat = 30
    var monochrome = false

    var body: some View {
        Canvas { context, size in
            context.withCGContext {
                FilmIdentity.drawMark(in: $0, rect: CGRect(origin: .zero, size: size), monochrome: monochrome)
            }
        }
        .frame(width: width, height: width * 26 / 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Film Computer")
    }
}

// A small, fixed 5 × 7 display for short headings and stock codes.
// Each byte is one column, with the least significant bit at the top.
struct MatrixText: View {
    private static let columns: [Character: [UInt8]] = [
        "A": [126,9,9,9,126], "B": [127,73,73,73,54], "C": [62,65,65,65,34],
        "D": [127,65,65,65,62], "E": [127,73,73,73,65], "F": [127,9,9,9,1],
        "G": [62,65,73,73,122], "H": [127,8,8,8,127], "I": [65,65,127,65,65],
        "J": [32,64,65,63,1], "K": [127,8,20,34,65], "L": [127,64,64,64,64],
        "M": [127,2,12,2,127], "N": [127,4,8,16,127], "O": [62,65,65,65,62],
        "P": [127,9,9,9,6], "Q": [62,65,81,33,94], "R": [127,9,25,41,70],
        "S": [38,73,73,73,50], "T": [1,1,127,1,1], "U": [63,64,64,64,63],
        "V": [31,32,64,32,31], "W": [127,32,24,32,127], "X": [99,20,8,20,99],
        "Y": [3,4,120,4,3], "Z": [97,81,73,69,67],
        "0": [62,65,65,65,62], "1": [0,66,127,64,0], "2": [98,81,73,73,70],
        "3": [34,65,73,73,54], "4": [24,20,18,127,16], "5": [39,69,69,69,57],
        "6": [62,73,73,73,48], "7": [1,113,9,5,3], "8": [54,73,73,73,54],
        "9": [6,73,73,73,62], "(": [28,34,65], ")": [65,34,28], " ": [0,0,0],
        "+": [8,8,62,8,8], "-": [8,8,8], ".": [64], "/": [96,16,8,4,3]
    ]
    private let text: String
    private let height: CGFloat
    private let color: Color

    init(_ text: String, height: CGFloat, color: Color = .white) {
        self.text = text
        self.height = height
        self.color = color
    }

    var body: some View {
        let letters = text.uppercased().compactMap { Self.columns[$0] }
        let pitch = height / 7
        let count = letters.reduce(0) { $0 + $1.count + 1 }
        Canvas { context, _ in
            var dots = Path()
            var x: CGFloat = 0
            for letter in letters {
                for column in letter {
                    for row in 0..<7 where column & (1 << row) != 0 {
                        let cell = CGRect(x: x, y: CGFloat(row) * pitch, width: pitch, height: pitch)
                        dots.addEllipse(in: cell.insetBy(dx: pitch * 0.085, dy: pitch * 0.085))
                    }
                    x += pitch
                }
                x += pitch
            }
            context.fill(dots, with: .color(color))
        }
        .frame(width: CGFloat(max(0, count - 1)) * pitch, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

struct StockDial: View {
    let name: String
    let diameter: CGFloat

    // Show a number from the label, never infer a sensitivity for a custom stock.
    private var code: String {
        let label = name.prefix { $0 != "·" }
        let groups = label.split(whereSeparator: { !$0.isNumber })
        if let code = groups.first(where: { (2...4).contains($0.count) }) { return String(code) }
        return String(label.filter(\.isLetter).prefix(2))
    }

    var body: some View {
        ZStack {
            Circle().fill(FilmIdentity.surround)
            Circle().trim(from: 0.02, to: 0.68)
                .stroke(.white, style: StrokeStyle(lineWidth: diameter * 0.04, lineCap: .round))
                .rotationEffect(.degrees(27)).padding(diameter * 0.085)
            Circle().trim(from: 0.73, to: 0.87)
                .stroke(.white, style: StrokeStyle(lineWidth: diameter * 0.04, lineCap: .round))
                .rotationEffect(.degrees(27)).padding(diameter * 0.085)
            Circle().fill(FilmIdentity.signal).frame(width: diameter * 0.10)
                .offset(x: diameter * 0.415)
            MatrixText(code, height: diameter * (code.count > 3 ? 0.20 : 0.245))
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

struct LabLamp: View {
    let active: Bool
    let diameter: CGFloat

    var body: some View {
        Canvas { context, size in
            let pitch = size.width / 11
            var lit = Path()
            for x in -3...3 {
                for y in -3...3 {
                    let r = x * x + y * y
                    guard r <= 12, active || r >= 7 else { continue }
                    let cell = CGRect(x: CGFloat(x + 5) * pitch, y: CGFloat(y + 5) * pitch,
                                      width: pitch, height: pitch)
                    lit.addEllipse(in: cell.insetBy(dx: pitch * 0.13, dy: pitch * 0.13))
                }
            }
            context.fill(lit, with: .color(active ? FilmIdentity.signal : FilmIdentity.silver))
        }
        .frame(width: diameter, height: diameter)
        .background(FilmIdentity.surround, in: Circle())
        .accessibilityHidden(true)
    }
}

// Larger optical assembly for the empty library, sharing the app icon’s ring.
struct GateIllustration: View {
    let diameter: CGFloat
    var body: some View {
        Canvas { context, size in
            let side = size.width
            let bounds = CGRect(origin: .zero, size: size)
            let center = CGPoint(x: side / 2, y: side / 2)
            var holes = Path()
            let pitch = side / 42
            for x in -20...20 {
                for y in -20...20 where x * x + y * y > 390 {
                    holes.addEllipse(in: CGRect(x: center.x + CGFloat(x) * pitch - 1,
                                                y: center.y + CGFloat(y) * pitch - 1, width: 2, height: 2))
                }
            }
            context.fill(holes, with: .color(.white.opacity(0.25)))
            for i in 0..<120 {
                let angle = Double(i) * .pi / 60
                func at(_ radius: CGFloat) -> CGPoint {
                    CGPoint(x: center.x + cos(angle) * side * radius, y: center.y + sin(angle) * side * radius)
                }
                var tick = Path()
                tick.move(to: at(i % 10 == 0 ? 0.39 : 0.425))
                tick.addLine(to: at(0.445))
                context.stroke(tick, with: .color(.white.opacity(i % 10 == 0 ? 0.9 : 0.45)), lineWidth: 1.5)
            }
            context.withCGContext {
                FilmIdentity.drawMark(in: $0, rect: bounds.insetBy(dx: side * 0.145, dy: side * 0.145))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

// The case is drawn in points, independent of the photograph and its color space.
struct InstrumentCase: View {
    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(FilmIdentity.paper))
            var marks = Path()
            for x in stride(from: 3.0, to: size.width, by: 6) {
                for y in stride(from: 3.0, to: size.height, by: 6) {
                    marks.addEllipse(in: CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            context.fill(marks, with: .color(.black.opacity(0.12)))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct EmptyLibrary<Actions: View>: View {
    let instruction: String
    @ViewBuilder let actions: Actions

    private var intake: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 10) {
                MatrixText("00", height: 26, color: .black)
                Text("FRAMES").font(.system(size: 12, weight: .medium, design: .monospaced))
                Spacer()
                Circle().fill(FilmIdentity.signal).frame(width: 12, height: 12)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("No frames")
            Spacer(minLength: 32)
            Text("Photographs")
                .font(.system(size: 42, weight: .medium)).tracking(-1.5)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(instruction)
                .font(.system(size: 16)).foregroundStyle(.black.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            actions.padding(.top, 30)
        }
        .frame(maxWidth: 420)
        .padding(28)
        .foregroundStyle(.black)
    }

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let height = space.size.height
            let stacked = width < 760 || width < height
            let plate = min(410, max(350, width * 0.29))
            let diameter = min(570, (stacked ? width : width - plate) * 0.8, height * (stacked ? 0.46 : 0.75))
            if stacked {
                ScrollView {
                    VStack(spacing: 0) {
                        if height > 540 {
                            GateIllustration(diameter: diameter).frame(maxHeight: .infinity)
                        }
                        intake.frame(maxWidth: .infinity).background(InstrumentCase())
                    }
                    .frame(minHeight: height)
                }
            } else {
                HStack(spacing: 0) {
                    ScrollView {
                        intake.frame(minHeight: height)
                    }
                    .frame(width: plate).background(InstrumentCase())
                    GateIllustration(diameter: diameter).frame(maxWidth: .infinity)
                }
            }
        }
    }
}

extension View {
    func filmKey(_ selected: Bool, height: CGFloat = 32) -> some View {
        foregroundStyle(selected ? Color.black : FilmIdentity.silver)
            .frame(height: height)
            .background(selected ? FilmIdentity.paper : Color.clear, in: Capsule())
            .contentShape(Rectangle())
    }
}

struct NavigationRule: View {
    var body: some View {
        Capsule().fill(FilmIdentity.signal).frame(height: 2)
    }
}

struct StockRule: View {
    var diverged = false

    var body: some View {
        Capsule().fill(diverged ? FilmIdentity.signal : .white.opacity(0.55)).frame(width: 3)
    }
}

struct Hairline: View {
    var vertical = false

    var body: some View {
        Rectangle().fill(FilmIdentity.rule)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
    }
}

// The light and dark edges keep the selection legible on snow and in shadows.
struct ProofOutline: View {
    var preview = false

    var body: some View {
        ZStack {
            Rectangle().strokeBorder(.black.opacity(0.75), lineWidth: preview ? 2 : 2.5)
            Rectangle().strokeBorder(.white.opacity(preview ? 0.72 : 1), lineWidth: preview ? 1 : 1.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if os(macOS)
// Observes trackpad/mouse scroll-wheel events over the hosting SwiftUI region
// without intercepting clicks, drags or hover states on child views.
struct ScrollWheelCatcher: NSViewRepresentable {
    let onBegin: () -> Void
    let onDelta: (_ pixels: CGFloat, _ fine: Bool) -> Void
    let onEnd: () -> Void

    final class AnchorView: NSView {
        var monitor: Any?
        var callbacks: ScrollWheelCatcher
        var active = false
        var endWork: DispatchWorkItem?

        init(_ callbacks: ScrollWheelCatcher) {
            self.callbacks = callbacks
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { installMonitor() }
            else { removeMonitor() }
        }

        private func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let win = self.window, event.window === win,
                      !self.isHiddenOrHasHiddenAncestor else { return event }
                let local = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(local) else { return event }
                // Ignore inertial momentum so the tape stops cleanly where fingers lift.
                if !event.momentumPhase.isEmpty { return nil }
                if event.phase == .ended || event.phase == .cancelled {
                    self.finish()
                    return nil
                }
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                let primary: CGFloat = abs(dx) >= abs(dy) ? -dx : dy
                guard abs(primary) > 1e-4 else {
                    if event.phase == .began { self.begin() }
                    return nil
                }
                if !self.active { self.begin() }
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
                self.callbacks.onDelta(primary * scale, event.modifierFlags.contains(.shift))
                if event.phase.isEmpty {
                    // Discrete mouse wheel has no .ended phase; group quick ticks.
                    self.endWork?.cancel()
                    let work = DispatchWorkItem { [weak self] in self?.finish() }
                    self.endWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
                }
                return nil
            }
        }

        private func begin() {
            endWork?.cancel()
            endWork = nil
            if !active {
                active = true
                callbacks.onBegin()
            }
        }

        private func finish() {
            endWork?.cancel()
            endWork = nil
            if active {
                active = false
                callbacks.onEnd()
            }
        }

        private func removeMonitor() {
            finish()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }

    func makeNSView(context: Context) -> AnchorView { AnchorView(self) }
    func updateNSView(_ nsView: AnchorView, context: Context) { nsView.callbacks = self }
}
#endif

// Unified continuous Vernier tape ruler: fixed centered red index needle,
// 10 decimal subdivisions per fine step, unclamped smooth drag across the full
// domain, tap-to-tick, flanking non-overlapping step buttons, and Mac trackpad/
// scroll-wheel support.
struct VernierTape: View {
    let value: Double
    let domain: ClosedRange<Double>
    let step: Double
    var subdivisions = 10
    var precision = 0.01
    var compact = false
    var height: CGFloat = 42
    var canDecrement = true
    var canIncrement = true
    var decrementLabel = "Decrease"
    var incrementLabel = "Increase"
    var decrementHelp = ""
    var incrementHelp = ""
    var accessibilityLabel = ""
    var accessibilityValue = ""
    var accessibilityId = "ruler"
    let label: (Double) -> String
    let onBegin: () -> Void
    let onChange: (Double) -> Void
    let onCommit: (Double) -> Void
    let onStep: (Int) -> Void
    var onAdjust: ((Int) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.State private var dragStart: Double?
    @SwiftUI.State private var didDrag = false
    @SwiftUI.State private var lastDragValue: Double?
    @SwiftUI.State private var lastCrossedStop: Int?

    private func snap(_ raw: Double) -> Double {
        let clamped = min(domain.upperBound, max(domain.lowerBound, raw))
        guard precision > 0 else { return clamped }
        let snapped = (clamped / precision).rounded() * precision
        return min(domain.upperBound, max(domain.lowerBound, (snapped * 10000).rounded() / 10000))
    }

    private func fireDetentIfNeeded(from oldVal: Double, to newVal: Double) {
        let stopIndex = Int((newVal / max(1e-8, step)).rounded())
        let crossedZero = (oldVal < -1e-8 && newVal >= 0) || (oldVal > 1e-8 && newVal <= 0)
        let hitEnd = (newVal <= domain.lowerBound + 1e-8 && oldVal > domain.lowerBound + 1e-8) ||
            (newVal >= domain.upperBound - 1e-8 && oldVal < domain.upperBound - 1e-8)
        let crossedMajor = lastCrossedStop != nil && stopIndex != lastCrossedStop && abs(newVal - Double(stopIndex) * step) < precision * 1.5
        if crossedZero || hitEnd || crossedMajor {
            FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
        }
        lastCrossedStop = stopIndex
    }

    private func chevron(_ direction: Int) -> some View {
        let enabled = direction < 0 ? canDecrement : canIncrement
        #if os(iOS)
        let w: CGFloat = 44
        #else
        let w: CGFloat = 30
        #endif
        return Button {
            onStep(direction)
            FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: compact ? 11 : 12.5, weight: .medium))
                .foregroundStyle(enabled ? FilmIdentity.silver : FilmIdentity.silver.opacity(0.24))
                .frame(width: w, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        #if os(iOS)
        .keyboardShortcut(direction > 0 ? .rightArrow : .leftArrow, modifiers: .option)
        #endif
        .accessibilityLabel(direction > 0 ? incrementLabel : decrementLabel)
        .help(direction > 0 ? incrementHelp : decrementHelp)
    }

    var body: some View {
        HStack(spacing: 0) {
            chevron(-1)
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let midX = w / 2
                let stepPx = max(48, min(92, w / 5.2))
                let minorStep = step / Double(max(1, subdivisions))
                let labelY = height - (compact ? 9.5 : 10.5)
                let tickTop: CGFloat = 7.5

                Canvas { ctx, size in
                    let halfSpan = Double(midX / stepPx) * step
                    let visLo = max(domain.lowerBound, value - halfSpan - minorStep)
                    let visHi = min(domain.upperBound, value + halfSpan + minorStep)
                    let kMin = Int(ceil((visLo - 1e-9) / minorStep))
                    let kMax = Int(floor((visHi + 1e-9) / minorStep))
                    let fontSize: CGFloat = compact ? 10.5 : 12

                    if kMin <= kMax {
                        for k in kMin...kMax {
                            let v = Double(k) * minorStep
                            if v < domain.lowerBound - 1e-7 || v > domain.upperBound + 1e-7 { continue }
                            let x = midX + CGFloat((v - value) / step) * stepPx
                            if x < -24 || x > size.width + 24 { continue }
                            let edgeDist = min(x, size.width - x)
                            let fade = min(1, max(0, edgeDist / 24))
                            let major = k % subdivisions == 0
                            let half = !major && (subdivisions % 2 == 0) && (k % (subdivisions / 2) == 0)
                            let isZero = k == 0
                            let isEnd = abs(v - domain.lowerBound) < minorStep * 0.45 || abs(v - domain.upperBound) < minorStep * 0.45
                            let tickH: CGFloat = isEnd ? 13 : (major ? 11.5 : (half ? 8 : 4.5))
                            let tickW: CGFloat = isEnd ? 2 : (isZero ? 1.5 : 1)
                            let alpha = (isEnd || major ? 0.92 : (half ? 0.56 : 0.34)) * fade
                            if alpha > 0.01 {
                                ctx.fill(
                                    major || half || isEnd
                                        ? Path(CGRect(x: x - tickW / 2, y: tickTop, width: tickW, height: tickH))
                                        : Path(ellipseIn: CGRect(x: x - 1.2, y: tickTop, width: 2.4, height: 2.4)),
                                    with: .color(.white.opacity(alpha))
                                )
                            }
                            if major && fade > 0.14 {
                                let nearCenter = abs(v - value) < step * 0.12
                                let text = Text(label(v))
                                    .font(.system(size: fontSize, weight: nearCenter ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle((nearCenter ? Color.white : FilmIdentity.silver).opacity(fade))
                                ctx.draw(text, at: CGPoint(x: x, y: labelY))
                            }
                        }
                    }

                    // Draw hard end stops when the domain boundary isn't on a minor tick.
                    for end in [domain.lowerBound, domain.upperBound] {
                        let ex = midX + CGFloat((end - value) / step) * stepPx
                        guard ex >= 0, ex <= size.width else { continue }
                        let fade = min(1, max(0, min(ex, size.width - ex) / 24))
                        ctx.fill(Path(CGRect(x: ex - 1, y: tickTop, width: 2, height: 13)),
                                 with: .color(.white.opacity(0.92 * fade)))
                    }

                    // Fixed centered index needle.
                    FilmIdentity.drawIndex(in: &ctx, x: midX, top: 1.5, height: 18)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { event in
                            if dragStart == nil {
                                dragStart = value
                                lastDragValue = value
                                lastCrossedStop = Int((value / max(1e-8, step)).rounded())
                                didDrag = false
                                onBegin()
                            }
                            guard let start = dragStart else { return }
                            if abs(event.translation.width) >= 3 { didDrag = true }
                            if didDrag {
                                // Dragging the tape left moves higher values under the center index.
                                let raw = start - Double(event.translation.width / stepPx) * step
                                let next = snap(raw)
                                let prev = lastDragValue ?? start
                                if abs(next - prev) > 1e-10 {
                                    fireDetentIfNeeded(from: prev, to: next)
                                    lastDragValue = next
                                    onChange(next)
                                }
                            }
                        }
                        .onEnded { event in
                            let start = dragStart ?? value
                            var finalValue = lastDragValue ?? start
                            if !didDrag {
                                // Tapping a visible mark on the tape jumps straight to it.
                                let raw = start + Double((event.location.x - midX) / stepPx) * step
                                let nearestMajor = (raw / step).rounded() * step
                                let majorX = midX + CGFloat((nearestMajor - start) / step) * stepPx
                                let target: Double
                                if abs(event.location.x - majorX) <= 13 && domain.contains(nearestMajor) {
                                    target = snap(nearestMajor)
                                } else {
                                    target = snap(raw)
                                }
                                finalValue = target
                                onChange(target)
                                FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
                            }
                            dragStart = nil
                            lastDragValue = nil
                            lastCrossedStop = nil
                            didDrag = false
                            onCommit(finalValue)
                        }
                )
            }
            .frame(height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(accessibilityId)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(accessibilityValue)
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? 1 : -1
                if let onAdjust { onAdjust(delta) } else { onStep(delta) }
            }
            chevron(1)
        }
        .frame(height: height)
    }
}

// Slim read-only full-range overview indicator beneath the Vernier tape.
struct VernierRangeBar: View {
    let value: Double
    let domain: ClosedRange<Double>
    let window: ClosedRange<Double>
    let leftLabel: String
    let rightLabel: String
    var compact = false

    var body: some View {
        let span = max(1e-8, domain.upperBound - domain.lowerBound)
        Canvas { ctx, size in
            let midY = size.height * 0.5
            let inset = min(52, max(36, size.width * 0.08))
            let railWidth = max(40, size.width - 2 * inset)
            let pos: (Double) -> CGFloat = { v in
                inset + CGFloat(min(1, max(0, (v - domain.lowerBound) / span))) * railWidth
            }
            let font = Font.system(size: compact ? 9.5 : 10, design: .monospaced)
            let endInk = FilmIdentity.silver.opacity(0.68)
            ctx.draw(Text(leftLabel).font(font).foregroundStyle(endInk),
                     at: CGPoint(x: inset - 7, y: midY), anchor: .trailing)
            ctx.draw(Text(rightLabel).font(font).foregroundStyle(endInk),
                     at: CGPoint(x: size.width - inset + 7, y: midY), anchor: .leading)

            // Baseline rail.
            ctx.fill(Path(CGRect(x: inset, y: midY - 0.5, width: railWidth, height: 1)),
                     with: .color(.white.opacity(0.18)))

            // Zero mark if inside domain.
            if domain.contains(0) {
                let zx = pos(0)
                ctx.fill(Path(CGRect(x: zx - 0.5, y: midY - 3, width: 1, height: 6)),
                         with: .color(.white.opacity(0.42)))
            }

            // Soft window band for the 5 linked proof crops.
            let x0 = pos(window.lowerBound), x1 = pos(window.upperBound)
            let band = CGRect(x: x0, y: midY - 2, width: max(4, x1 - x0), height: 4)
            ctx.fill(Path(roundedRect: band, cornerRadius: 2), with: .color(.white.opacity(0.22)))

            // Current value pip.
            let mx = pos(value)
            ctx.fill(Path(roundedRect: CGRect(x: mx - 1.25, y: midY - 4.5, width: 2.5, height: 9), cornerRadius: 1),
                     with: .color(FilmIdentity.signal))
        }
        .frame(height: 15)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Calibrated 41-tick precision track shared by Film Finish (Mac & iPad) and
// FilterDataSheet color-temperature control.
struct CalibratedScale: View {
    let value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var step = 0.05
    var majorCount = 4
    var minorPerMajor = 10
    var gradient: Gradient? = nil
    var height: CGFloat = 34
    let onPreview: (Double) -> Void
    let onCommit: () -> Void
    var onCancel: () -> Void = {}

    @GestureState private var dragging = false
    @SwiftUI.State private var cursor = ScrollCursor()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private final class ScrollCursor {
        var value: Double?
        var remainder = 0.0
    }

    private var span: Double { max(1e-8, range.upperBound - range.lowerBound) }

    private func snap(_ raw: Double, fine: Bool = false) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        let s = fine ? min(step, 0.01) : step
        guard s > 0 else { return clamped }
        let rounded = (clamped / s).rounded() * s
        return min(range.upperBound, max(range.lowerBound, (rounded * 1000).rounded() / 1000))
    }

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 6
            let length = max(1, geo.size.width - pad * 2)
            let totalTicks = max(1, majorCount * minorPerMajor)
            let norm: (Double) -> CGFloat = { v in CGFloat(min(1, max(0, (v - range.lowerBound) / span))) }
            let curX = pad + length * norm(value)
            let defX = pad + length * norm(defaultValue)

            Canvas { ctx, size in
                let midY = size.height * 0.54
                if let gradient {
                    let bar = CGRect(x: pad, y: midY - 1.5, width: length, height: 3)
                    ctx.fill(Path(roundedRect: bar, cornerRadius: 1.5),
                             with: .linearGradient(gradient, startPoint: CGPoint(x: pad, y: 0), endPoint: CGPoint(x: pad + length, y: 0)))
                }
                for i in 0...totalTicks {
                    let t = CGFloat(i) / CGFloat(totalTicks)
                    let x = pad + length * t
                    let major = i.isMultiple(of: minorPerMajor)
                    let mid = !major && minorPerMajor.isMultiple(of: 2) && i.isMultiple(of: minorPerMajor / 2)
                    let h: CGFloat = major ? 13 : (mid ? 9 : 5.5)
                    let activeFill = gradient == nil && t <= norm(value) + 1e-4
                    ctx.fill(Path(CGRect(x: x - 0.5, y: midY - h / 2, width: 1, height: h)),
                             with: .color(.white.opacity(activeFill ? 0.84 : (major ? 0.52 : 0.30))))
                }
                // Subtle dot marking the default baseline.
                ctx.fill(Path(ellipseIn: CGRect(x: defX - 1.5, y: size.height - 4.5, width: 3, height: 3)),
                         with: .color(FilmIdentity.silver))
                FilmIdentity.drawIndex(in: &ctx, x: curX, top: max(1, midY - 14), height: 22)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { gesture in
                        let t = Double((gesture.location.x - pad) / length)
                        let next = snap(range.lowerBound + t * span)
                        if abs(next - value) > 1e-8 {
                            if abs(next - defaultValue) < 1e-6 { FilmIdentity.detentHaptic(reduceMotion: reduceMotion) }
                            onPreview(next)
                        }
                    }
                    .onEnded { _ in onCommit() }
            )
            .onChange(of: dragging) { _, active in if !active { onCancel() } }
            #if os(macOS)
            .background(
                ScrollWheelCatcher(
                    onBegin: { cursor.value = value; cursor.remainder = 0 },
                    onDelta: { px, fine in
                        let current = cursor.value ?? value
                        let delta = Double(px / length) * span * (fine ? 0.25 : 0.65)
                        let raw = current + cursor.remainder + delta
                        let next = snap(raw, fine: fine)
                        cursor.remainder = raw - next
                        cursor.value = next
                        if abs(next - current) > 1e-8 {
                            if abs(next - defaultValue) < 1e-6 { FilmIdentity.detentHaptic(reduceMotion: reduceMotion) }
                            onPreview(next)
                        }
                    },
                    onEnd: {
                        cursor.value = nil
                        cursor.remainder = 0
                        onCommit()
                    }
                )
            )
            #endif
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { direction in
            onPreview(snap(value + (direction == .increment ? step : -step)))
            onCommit()
        }
    }
}
