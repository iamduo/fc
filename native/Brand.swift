import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Optical Instrument v3 Appearance & Palette (Darkroom + D50 Light Table)

private struct OpticalLightTableKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var opticalLightTable: Bool {
        get { self[OpticalLightTableKey.self] }
        set { self[OpticalLightTableKey.self] = newValue }
    }
}

struct OpticalPalette {
    let lightTable: Bool

    var bg: Color { lightTable ? Color(red: 0.941, green: 0.933, blue: 0.910) : Color(red: 0.039, green: 0.039, blue: 0.047) }
    var rail: Color { lightTable ? Color(red: 0.961, green: 0.953, blue: 0.933) : Color(red: 0.059, green: 0.059, blue: 0.071) }
    var surface: Color { lightTable ? Color(red: 0.922, green: 0.910, blue: 0.878) : Color(red: 0.078, green: 0.078, blue: 0.094) }
    var elevated: Color { lightTable ? Color(red: 0.890, green: 0.878, blue: 0.843) : Color(red: 0.106, green: 0.106, blue: 0.125) }
    var photoWell: Color { lightTable ? Color(red: 0.043, green: 0.043, blue: 0.051) : Color(red: 0.035, green: 0.035, blue: 0.043) }
    var reticleWell: Color { lightTable ? Color(red: 0.071, green: 0.071, blue: 0.082) : Color(red: 0.027, green: 0.027, blue: 0.035) }

    var ink: Color { lightTable ? Color(red: 0.082, green: 0.082, blue: 0.090) : Color(red: 0.953, green: 0.949, blue: 0.933) }
    var inkSecondary: Color { lightTable ? Color(red: 0.380, green: 0.376, blue: 0.357) : Color(red: 0.549, green: 0.549, blue: 0.573) }
    var inkTertiary: Color { lightTable ? Color(red: 0.600, green: 0.592, blue: 0.565) : Color(red: 0.322, green: 0.322, blue: 0.349) }
    var line: Color { lightTable ? Color(red: 0.082, green: 0.082, blue: 0.090).opacity(0.12) : Color.white.opacity(0.095) }
    var lineStrong: Color { lightTable ? Color(red: 0.082, green: 0.082, blue: 0.090).opacity(0.25) : Color.white.opacity(0.21) }

    var invBg: Color { lightTable ? Color(red: 0.082, green: 0.082, blue: 0.090) : Color(red: 0.953, green: 0.949, blue: 0.933) }
    var invInk: Color { lightTable ? Color(red: 0.961, green: 0.953, blue: 0.933) : Color(red: 0.047, green: 0.047, blue: 0.055) }

    /// Signature measurement fiducial — Rebate Gold (#E2A13B dark / #A6690B light).
    /// Rooted in 35mm film edge-code markings and brass optical vernier engravings.
    var signal: Color { lightTable ? Color(red: 0.651, green: 0.412, blue: 0.043) : Color(red: 0.886, green: 0.631, blue: 0.231) }
    var coral: Color { signal }

    var blueRay: Color { lightTable ? Color(red: 0.149, green: 0.447, blue: 0.824) : Color(red: 0.369, green: 0.741, blue: 1.0) }
    var greenRay: Color { lightTable ? Color(red: 0.125, green: 0.596, blue: 0.424) : Color(red: 0.455, green: 0.906, blue: 0.749) }
    var redRay: Color { lightTable ? Color(red: 0.839, green: 0.306, blue: 0.204) : Color(red: 1.0, green: 0.525, blue: 0.376) }

    static let visibleSpectrum = Gradient(stops: [
        .init(color: Color(red: 0.424, green: 0.298, blue: 1.0), location: 0.0),
        .init(color: Color(red: 0.227, green: 0.553, blue: 1.0), location: 0.22),
        .init(color: Color(red: 0.235, green: 0.851, blue: 0.596), location: 0.46),
        .init(color: Color(red: 0.941, green: 0.788, blue: 0.302), location: 0.68),
        .init(color: Color(red: 0.941, green: 0.427, blue: 0.259), location: 0.85),
        .init(color: Color(red: 0.788, green: 0.176, blue: 0.208), location: 1.0),
    ])
}

enum FilmIdentity {
    // Original artwork from Through the Emulsion, in a 30 × 26 box.
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func ink(_ hex: Int) -> CGColor {
        let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
        return CGColor(colorSpace: rgb, components: components + [1])!
    }

    private static let rebateGold = ink(0xe2a13b)
    private static let spectrumRed = ink(0xeb5e45)
    static let signal = Color(cgColor: rebateGold)
    static let signalCG = rebateGold
    static let surround = Color(red: 0.039, green: 0.039, blue: 0.047)   // Calibrated Darkroom #0A0A0C
    static let panel = Color(red: 0.059, green: 0.059, blue: 0.071)      // Optical Rail #0F0F12
    static let surface = Color(red: 0.078, green: 0.078, blue: 0.094)    // Card Surface #141418
    static let elevated = Color(red: 0.106, green: 0.106, blue: 0.125)   // Control Well #1B1B20
    static let photoWell = Color(red: 0.035, green: 0.035, blue: 0.043)  // Neutral Photo Well #09090B
    static let silver = Color(red: 0.58, green: 0.58, blue: 0.61)        // Crisp Secondary Ink
    static let rule = Color.white.opacity(0.11)                          // Architectural Swiss Hairline

    private static let rays: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
        (1, 14, 2, ink(0x9e89ff)),
        (7, 18, 5, ink(0x5ebdff)),
        (13, 21, 10, ink(0x74e7bf)),
        (19, 24, 15, ink(0xffcf7a)),
        (25, 27, 20, spectrumRed)
    ]

    // Both app icons and in-app marks use the same top-left origin.
    static func drawMark(in context: CGContext, rect: CGRect, monochrome: Bool = false) {
        let scale = min(rect.width / 30, rect.height / 26)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX - 14 * scale, y: rect.midY - 13 * scale)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineWidth(2.7)
        let printInk = monochrome ? ink(0x1a1a1a) : nil
        for (base, x, y, color) in rays {
            context.setStrokeColor(printInk ?? color)
            context.move(to: CGPoint(x: base, y: 24))
            context.addLine(to: CGPoint(x: x, y: y))
            context.strokePath()
        }
    }

    // Optically centered index needle: symmetric chevron cap feeding a hairline
    // directly on the measured value.
    static func drawIndex(in context: inout GraphicsContext, x: CGFloat, top: CGFloat = 1.5, height: CGFloat = 18.5, color: Color? = nil) {
        let ink = GraphicsContext.Shading.color(color ?? signal)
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
    @Environment(\.opticalLightTable) private var lightTable
    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Capsule().fill(p.ink).frame(height: 2)
    }
}

struct StockRule: View {
    var diverged = false
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Capsule().fill(diverged ? p.coral : p.inkSecondary.opacity(0.55)).frame(width: 2.5)
    }
}

struct Hairline: View {
    var vertical = false
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Rectangle().fill(p.line)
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
    @Environment(\.opticalLightTable) private var lightTable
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
                    let p = OpticalPalette(lightTable: lightTable)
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
                            let tickH: CGFloat = isEnd ? 13 : (major ? 12 : (half ? 8 : 4.5))
                            let tickW: CGFloat = isEnd ? 1.8 : (isZero ? 1.5 : 0.95)
                            let alpha = (isEnd || major ? 0.90 : (half ? 0.50 : 0.28)) * fade
                            if alpha > 0.01 {
                                ctx.fill(
                                    Path(CGRect(x: x - tickW / 2, y: tickTop, width: tickW, height: tickH)),
                                    with: .color(p.ink.opacity(alpha))
                                )
                            }
                            if major && fade > 0.14 {
                                let nearCenter = abs(v - value) < step * 0.12
                                let text = Text(label(v))
                                    .font(.system(size: fontSize, weight: nearCenter ? .semibold : .regular, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(nearCenter ? p.ink : p.inkSecondary)
                                let label = ctx.resolve(text)
                                let halfWidth = label.measure(in: size).width / 2
                                // Fade the whole number before any digit crosses the tape edge.
                                var ink = ctx
                                ink.opacity *= Double(min(1, max(0, (edgeDist - halfWidth) / 16)))
                                ink.draw(label, at: CGPoint(x: x, y: labelY))
                            }
                        }
                    }

                    // Draw hard end stops when the domain boundary isn't on a minor tick.
                    for end in [domain.lowerBound, domain.upperBound] {
                        let ex = midX + CGFloat((end - value) / step) * stepPx
                        guard ex >= 0, ex <= size.width else { continue }
                        let fade = min(1, max(0, min(ex, size.width - ex) / 24))
                        ctx.fill(Path(CGRect(x: ex - 0.9, y: tickTop, width: 1.8, height: 13)),
                                 with: .color(p.ink.opacity(0.90 * fade)))
                    }

                    // Fixed centered index needle.
                    FilmIdentity.drawIndex(in: &ctx, x: midX, top: 1.5, height: 18, color: p.signal)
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
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let span = max(1e-8, domain.upperBound - domain.lowerBound)
        Canvas { ctx, size in
            let midY = size.height * 0.5
            let inset = min(52, max(36, size.width * 0.08))
            let railWidth = max(40, size.width - 2 * inset)
            let pos: (Double) -> CGFloat = { v in
                inset + CGFloat(min(1, max(0, (v - domain.lowerBound) / span))) * railWidth
            }
            let font = Font.system(size: compact ? 9.5 : 10, design: .monospaced)
            let endInk = p.inkSecondary.opacity(0.75)
            ctx.draw(Text(leftLabel).font(font).foregroundStyle(endInk),
                     at: CGPoint(x: inset - 7, y: midY), anchor: .trailing)
            ctx.draw(Text(rightLabel).font(font).foregroundStyle(endInk),
                     at: CGPoint(x: size.width - inset + 7, y: midY), anchor: .leading)

            // Baseline rail.
            ctx.fill(Path(CGRect(x: inset, y: midY - 0.5, width: railWidth, height: 1)),
                     with: .color(p.ink.opacity(0.16)))

            // Zero mark if inside domain.
            if domain.contains(0) {
                let zx = pos(0)
                ctx.fill(Path(CGRect(x: zx - 0.5, y: midY - 3, width: 1, height: 6)),
                         with: .color(p.ink.opacity(0.42)))
            }

            // Soft window band for the 5 linked proof crops.
            let x0 = pos(window.lowerBound), x1 = pos(window.upperBound)
            let band = CGRect(x: x0, y: midY - 2, width: max(4, x1 - x0), height: 4)
            ctx.fill(Path(roundedRect: band, cornerRadius: 2), with: .color(p.ink.opacity(0.20)))

            // Current value pip.
            let mx = pos(value)
            ctx.fill(Path(roundedRect: CGRect(x: mx - 1.25, y: midY - 4.5, width: 2.5, height: 9), cornerRadius: 1),
                     with: .color(p.coral))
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
    var focused: Bool = true
    var compactMarks = false
    let onPreview: (Double) -> Void
    let onCommit: () -> Void
    var onCancel: () -> Void = {}

    @GestureState private var dragging = false
    @SwiftUI.State private var cursor = ScrollCursor()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.opticalLightTable) private var lightTable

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
                let p = OpticalPalette(lightTable: lightTable)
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
                    let h: CGFloat = compactMarks ? (major ? 9 : 4) : (major ? 13 : (mid ? 9 : 5.5))
                    let activeFill = gradient == nil && t >= min(norm(defaultValue), norm(value)) - 1e-4 && t <= max(norm(defaultValue), norm(value)) + 1e-4
                    ctx.fill(Path(CGRect(x: x - 0.5, y: midY - h / 2, width: 1, height: h)),
                             with: .color(p.ink.opacity(activeFill ? 0.85 : (major ? 0.44 : 0.24))))
                }
                if compactMarks {
                    let mark = CGRect(x: curX - 1.25, y: midY - 7, width: 2.5, height: 14)
                    ctx.fill(Path(mark), with: .color(focused ? p.signal : p.ink))
                    return
                }
                // Subtle dot marking the default baseline.
                ctx.fill(Path(ellipseIn: CGRect(x: defX - 1.5, y: size.height - 4.5, width: 3, height: 3)),
                         with: .color(p.inkSecondary))
                if focused {
                    FilmIdentity.drawIndex(in: &ctx, x: curX, top: max(1, midY - 14), height: 22, color: p.signal)
                } else {
                    var cap = Path()
                    let top = max(1, midY - 14)
                    cap.move(to: CGPoint(x: curX - 3.5, y: top))
                    cap.addLine(to: CGPoint(x: curX + 3.5, y: top))
                    cap.addLine(to: CGPoint(x: curX, y: top + 4.8))
                    cap.closeSubpath()
                    ctx.fill(cap, with: .color(p.ink))
                    ctx.fill(Path(CGRect(x: curX - 0.75, y: top + 3.8, width: 1.5, height: 18)), with: .color(p.ink))
                }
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
            .background {
                // Compact scales live in a scrolling rail. Leave the wheel to that scroll view.
                if !compactMarks {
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
                }
            }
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
