import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// FC–1 chassis. Keep the photographic surround neutral regardless of the case finish.
enum Instrument {
    static let caseColor = Color(red: 0.846, green: 0.848, blue: 0.837)
    static let ink = Color(red: 0.105, green: 0.108, blue: 0.113)
    static let dim = Color(white: 0.327)
    static let orange = Color(red: 1, green: 0.328, blue: 0.035)
    static let screen = Color(white: 0.085)
    static let blue = Color(red: 0.04, green: 0.355, blue: 0.87)
    static let meter = Color(red: 0.77, green: 0.8, blue: 0.74)
}

struct InstrumentName: View {
    var body: some View {
        HStack(spacing: 9) {
            Text("FC–1").font(.system(size: 26, weight: .bold)).tracking(-1.2)
            Text("film computer").font(.system(size: 16, weight: .semibold)).tracking(-0.65)
        }
        .lineLimit(1).fixedSize().foregroundStyle(Instrument.ink)
        .frame(width: 175, height: 32)
        .accessibilityElement(children: .combine)
    }
}

struct InstrumentVent: View {
    var body: some View {
        Canvas { ctx, _ in
            for y in 0..<4 {
                for x in 0..<12 {
                    let hole = CGRect(x: CGFloat(x * 7 + 1), y: CGFloat(y * 7 + 1), width: 4, height: 4)
                    ctx.fill(Path(ellipseIn: hole.offsetBy(dx: 0, dy: 1)), with: .color(.white.opacity(0.8)))
                    ctx.fill(Path(ellipseIn: hole), with: .color(Instrument.ink))
                }
            }
        }.frame(width: 84, height: 28).accessibilityHidden(true)
    }
}

struct StockIcon: View {
    var body: some View {
        Canvas { ctx, _ in
            let body = Path(roundedRect: CGRect(x: 3, y: 5, width: 24, height: 31), cornerRadius: 2)
            ctx.fill(body, with: .color(Instrument.ink))
            ctx.fill(Path(CGRect(x: 9, y: 1, width: 11, height: 5)), with: .color(Instrument.ink))
            ctx.fill(Path(CGRect(x: 3, y: 11, width: 24, height: 17)), with: .color(Instrument.orange))
            ctx.fill(Path(CGRect(x: 29, y: 10, width: 9, height: 21)), with: .color(Instrument.ink))
            for y in [12, 27] {
                ctx.fill(Path(CGRect(x: 32, y: y, width: 3, height: 2)), with: .color(Instrument.caseColor))
            }
            for x in [6,10,14,18] {
                ctx.fill(Path(CGRect(x: x, y: 16, width: 2, height: 7)), with: .color(Instrument.ink))
            }
        }.frame(width: 40, height: 40).accessibilityHidden(true)
    }
}

extension View {
    // The dark foot of each cap sits below its face. Keep its touch area rectangular.
    func machineKey(active: Bool = false, primary: Bool = false) -> some View {
        let surface = primary ? Instrument.orange : active ? Instrument.ink : Color(white: 0.91)
        let foot = primary ? Color(red: 0.63, green: 0.22, blue: 0.04) : active ? Color.black : Color(white: 0.57)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return foregroundStyle(active && !primary ? .white : Instrument.ink)
            .background(shape.fill(surface)
                .overlay(shape.strokeBorder(.white.opacity(active ? 0.15 : 0.46), lineWidth: 1))
                .background(shape.fill(foot).offset(y: 2))
                .shadow(color: .black.opacity(0.21), radius: 1, y: 1))
            .contentShape(Rectangle())
    }
}

// Seven segments in clockwise order starting with the top bar, then the crossbar.
struct SegmentReadout: View {
    let value: Double
    let height: CGFloat
    private static let masks = [63, 6, 91, 79, 102, 109, 125, 7, 127, 111]

    var body: some View {
        let label = String(format: "%.2f", abs(value))
        let digits = label.compactMap(\.wholeNumberValue)
        let actualHeight = height
        Canvas { ctx, size in
            let pitch = min(size.height / 100, size.width / CGFloat(46 + digits.count * 65))
            ctx.translateBy(x: 0, y: (size.height - pitch * 100) / 2)
            ctx.scaleBy(x: pitch, y: pitch)
            let ink = Instrument.ink
            if abs(value) >= 0.005 {
                ctx.fill(Path(CGRect(x: 2, y: 46, width: 30, height: 8)), with: .color(ink))
                if value > 0 { ctx.fill(Path(CGRect(x: 13, y: 35, width: 8, height: 30)), with: .color(ink)) }
            }
            ctx.translateBy(x: 40, y: 0)
            for (i, n) in digits.enumerated() {
                if i == digits.count - 2 {
                    ctx.fill(Path(CGRect(x: -4, y: 90, width: 10, height: 10)), with: .color(ink))
                    ctx.translateBy(x: 9, y: 0)
                }
                let segments = [(7,0,40,9),(45,6,9,40),(45,54,9,40),(7,91,40,9),
                                (0,54,9,40),(0,6,9,40),(7,45,40,10)]
                for (j, rect) in segments.enumerated() {
                    let (x,y,w,h) = rect
                    let area = CGRect(x: x, y: y, width: w, height: h)
                    let lit = Self.masks[n] & (1 << j) != 0
                    ctx.fill(Path(roundedRect: area, cornerRadius: 1.6), with: .color(ink.opacity(lit ? 1 : 0.06)))
                }
                ctx.translateBy(x: 65, y: 0)
            }
        }
        .frame(width: actualHeight * 2.45, height: actualHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "%.2f", value))
    }
}

struct InstrumentDial: View {
    let value: Double
    let range: ClosedRange<Double>
    let diameter: CGFloat
    let onBegin: () -> Void
    let onValue: (Double) -> Void
    let onEnd: () -> Void
    @SwiftUI.State private var start: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var span: Double { max(0.01, range.upperBound - range.lowerBound) }
    private var rotation: Double { 270 * ((value - range.lowerBound) / span - 0.5) }
    private func adjust(_ raw: Double) {
        let next = min(range.upperBound, max(range.lowerBound, (raw * 100).rounded() / 100))
        if next != value && (next == 0 || next == range.lowerBound || next == range.upperBound) {
            FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
        }
        onValue(next)
    }

    private var bezel: some View {
        Canvas { ctx, size in
            let r = size.width / 2
            ctx.translateBy(x: r, y: r)
            ctx.rotate(by: .degrees(-135))
            for i in 0...48 {
                let major = i % 8 == 0
                let w: CGFloat = major ? 2.2 : 1
                ctx.fill(Path(CGRect(x: -w / 2, y: -r, width: w, height: r * (major ? 0.14 : 0.063))),
                         with: .color(Instrument.ink.opacity(major ? 1 : 0.65)))
                ctx.rotate(by: .degrees(270 / 48))
            }
        }
    }
    var body: some View {
        ZStack {
            bezel
            Circle().fill(Instrument.ink.opacity(0.86)).padding(diameter * 0.112)
            Circle().fill(LinearGradient(colors: [Color(red: 1, green: 0.44, blue: 0.1), Instrument.orange],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(.white.opacity(0.34), lineWidth: 1))
                .overlay {
                    Capsule().fill(Instrument.ink).frame(width: max(3, diameter * 0.034), height: diameter * 0.21)
                        .offset(y: -diameter * 0.237).rotationEffect(.degrees(rotation))
                }
                .padding(diameter * 0.137)
                .background(Circle().fill(Color(red: 0.75, green: 0.19, blue: 0.01))
                    .padding(diameter * 0.13).offset(y: diameter * 0.024))
                .offset(y: -diameter * 0.022)
                .shadow(color: .black.opacity(0.26), radius: 2, y: 3)
        }
        .frame(width: diameter, height: diameter).contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { event in
            if start == nil { start = value; onBegin() }
            let delta = (event.translation.width - event.translation.height) / max(220, 2 * diameter)
            adjust((start ?? value) + span * delta)
        }.onEnded { _ in
            start = nil
            onEnd()
        })
        .onDisappear { if start != nil { start = nil; onEnd() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Adjustment dial")
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { direction in
            onBegin()
            adjust(value + (direction == .increment ? 0.01 : -0.01))
            onEnd()
        }
    }
}

enum FilmIdentity {
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func ink(_ hex: Int) -> CGColor {
        let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
        return CGColor(colorSpace: rgb, components: components + [1])!
    }

    private static let coral = ink(0xff661f)
    static let signal = Color(cgColor: coral)
    static let signalCG = coral
    static let surround = Color(white: 0.062)
    static let panel = Color(white: 0.09)
    static let silver = Color(white: 0.76)
    static let rule = Color.white.opacity(0.21)

    static func drawMark(in context: CGContext, rect: CGRect, monochrome: Bool = false) {
        let scale = min(rect.width, rect.height) / 26
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX, y: rect.midY)
        context.scaleBy(x: scale, y: scale)
        let printInk = ink(monochrome ? 0x171717 : 0xf2f2ef)
        context.setFillColor(printInk)
        for _ in 0..<8 {
            context.fill(CGRect(x: -0.6, y: -13, width: 1.2, height: 2.3))
            context.rotate(by: .pi / 4)
        }
        context.setFillColor(monochrome ? printInk : ink(0xff5408))
        context.fillEllipse(in: CGRect(x: -9.3, y: -9.3, width: 18.6, height: 18.6))
        context.setFillColor(ink(monochrome ? 0xf0f0f0 : 0x151515))
        context.rotate(by: .pi / 4)
        context.fill(CGRect(x: -0.8, y: -9.5, width: 1.6, height: 6.6))
    }

    // Optically centered index needle: symmetric chevron cap feeding a hairline
    // directly on the measured value.
    static func drawIndex(in context: inout GraphicsContext, x: CGFloat, top: CGFloat = 1.5, height: CGFloat = 18.5) {
        let ink = GraphicsContext.Shading.color(signal)
        var cap = Path()
        cap.move(to: CGPoint(x: x - 4, y: top))
        cap.addLine(to: CGPoint(x: x + 4, y: top))
        cap.addLine(to: CGPoint(x: x, y: top + 5.2))
        cap.closeSubpath()
        context.fill(cap, with: ink)
        context.fill(Path(CGRect(x: x - 0.75, y: top + 4, width: 1.5, height: max(4, height - 4))), with: ink)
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

struct NavigationRule: View {
    var body: some View {
        Capsule().fill(.white.opacity(0.9)).frame(height: 2)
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

// Unified continuous Vernier tape ruler: fixed centered coral index needle,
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
                                    Path(CGRect(x: x - tickW / 2, y: tickTop, width: tickW, height: tickH)),
                                    with: .color(.white.opacity(alpha))
                                )
                            }
                            if major && fade > 0.14 {
                                let nearCenter = abs(v - value) < step * 0.12
                                let text = Text(label(v))
                                    .font(.system(size: fontSize, weight: nearCenter ? .semibold : .regular).monospacedDigit())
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
