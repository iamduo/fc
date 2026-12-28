import SwiftUI

// MARK: - Nothing Glyph Interface Telemetry Arc
// Reimagines Nothing Phone's segmented white LED Glyph bars + singular Red recording dot
// as a live optical exposure displacement & render progress instrument.

struct NothingGlyphArc: View {
    let normalizedValue: Double // -1.0 ... +1.0 (0 = neutral center)
    let isDeveloping: Bool
    let isLabActive: Bool
    let theme: NothingTheme
    var compact: Bool = false

    private let segmentCount = 15

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width * 0.5
            let cy = size.height * 0.86
            let outerR = min(size.width * 0.44, size.height * 0.76)
            let startDeg: Double = 198
            let endDeg: Double = 342
            let span = endDeg - startDeg
            let segAngle = span / Double(segmentCount)
            let midIndex = segmentCount / 2 // 7
            let clamped = max(-1.0, min(1.0, normalizedValue))
            let activeIndex = midIndex + Int((clamped * Double(midIndex)).rounded())

            // Faint exposed housing arc (always inside dark OLED well -> crisp light traces)
            let oledWhite = Color(red: 0.95, green: 0.95, blue: 0.94)
            var track = Path()
            track.addArc(center: CGPoint(x: cx, y: cy), radius: outerR - 8,
                         startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
            ctx.stroke(track, with: .color(Color.white.opacity(0.14)), lineWidth: 0.75)

            // 15 segmented Glyph LED pills
            for i in 0..<segmentCount {
                let a0 = startDeg + Double(i) * segAngle + 1.8
                let a1 = startDeg + Double(i + 1) * segAngle - 1.8
                var seg = Path()
                seg.addArc(center: CGPoint(x: cx, y: cy), radius: outerR,
                           startAngle: .degrees(a0), endAngle: .degrees(a1), clockwise: false)

                let isCenter = i == midIndex
                let isInRange: Bool
                if activeIndex >= midIndex {
                    isInRange = i >= midIndex && i <= activeIndex
                } else {
                    isInRange = i <= midIndex && i >= activeIndex
                }
                let isTip = i == activeIndex && abs(clamped) > 0.04

                let strokeColor: Color
                let lineW: CGFloat = compact ? 3.5 : 4.4
                if isTip {
                    strokeColor = NothingPalette.redLED
                } else if isInRange {
                    strokeColor = isDeveloping ? oledWhite.opacity(0.65) : oledWhite
                } else if isCenter {
                    strokeColor = Color.white.opacity(0.45)
                } else {
                    strokeColor = Color.white.opacity(0.13)
                }

                if isTip {
                    ctx.stroke(seg, with: .color(NothingPalette.redLED.opacity(0.42)),
                               style: StrokeStyle(lineWidth: lineW + 4.5, lineCap: .round))
                }
                ctx.stroke(seg, with: .color(strokeColor),
                           style: StrokeStyle(lineWidth: lineW, lineCap: .round))
            }

            // Inner Glyph diagonal bar + singular Nothing Red recording pip
            let pipX = cx + outerR * 0.44
            let pipY = cy - outerR * 0.34
            let pipR: CGFloat = compact ? 3.2 : 3.8
            if isLabActive {
                ctx.fill(Path(ellipseIn: CGRect(x: pipX - pipR - 3, y: pipY - pipR - 3,
                                                width: (pipR + 3) * 2, height: (pipR + 3) * 2)),
                         with: .color(NothingPalette.redLED.opacity(0.32)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: pipX - pipR, y: pipY - pipR, width: pipR * 2, height: pipR * 2)),
                     with: .color(isLabActive ? NothingPalette.redLED : Color.white.opacity(0.22)))

            // Horizontal Glyph bar at bottom center
            let barW: CGFloat = compact ? 22 : 28
            let barRect = CGRect(x: cx - barW / 2, y: cy - 3, width: barW, height: 2.5)
            ctx.fill(Path(roundedRect: barRect, cornerRadius: 1.25),
                     with: .color(isDeveloping ? NothingPalette.redLED : oledWhite.opacity(0.78)))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Nothing Circular Quick-Setting Disc (Iconic Nothing OS Widget)

struct NothingCircularDisc: View {
    let icon: String
    let label: String
    let active: Bool
    let theme: NothingTheme
    var diameter: CGFloat = 36
    var showRedPip: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(active ? theme.invertedBg : theme.elevated)
                Circle()
                    .strokeBorder(active ? Color.clear : theme.border, lineWidth: 1)
                Image(systemName: icon)
                    .font(.system(size: diameter * 0.37, weight: .medium))
                    .foregroundStyle(active ? theme.invertedInk : theme.ink)
            }
            .frame(width: diameter, height: diameter)
            .overlay(alignment: .topTrailing) {
                if showRedPip {
                    Circle()
                        .fill(theme.red)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(theme.canvas, lineWidth: 1.2))
                        .offset(x: 1, y: -1)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.34 : 1)
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: - Nothing Dot-Matrix Continuous Vernier Tape + 5-Frame Live Proof Strip

struct NothingDotVernier: View {
    let value: Double
    let domain: ClosedRange<Double>
    let step: Double
    var subdivisions: Int = 10
    var precision: Double = 0.01
    let theme: NothingTheme
    let label: (Double) -> String
    let onChange: (Double) -> Void
    let onStep: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.State private var dragStart: Double?
    @SwiftUI.State private var didDrag = false
    @SwiftUI.State private var lastValue: Double?
    @SwiftUI.State private var lastMajor: Int?

    private func snap(_ raw: Double) -> Double {
        let clamped = min(domain.upperBound, max(domain.lowerBound, raw))
        let rounded = (clamped / precision).rounded() * precision
        return min(domain.upperBound, max(domain.lowerBound, (rounded * 10000).rounded() / 10000))
    }

    private func fireDetent(from oldVal: Double, to newVal: Double) {
        let idx = Int((newVal / max(1e-8, step)).rounded())
        let crossedZero = (oldVal < -1e-8 && newVal >= 0) || (oldVal > 1e-8 && newVal <= 0)
        let crossedMajor = lastMajor != nil && idx != lastMajor && abs(newVal - Double(idx) * step) < precision * 1.5
        if crossedZero || crossedMajor {
            FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
        }
        lastMajor = idx
    }

    var body: some View {
        HStack(spacing: 4) {
            stepButton(-1)
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let midX = w * 0.5
                let stepPx = max(56, min(98, w / 4.8))
                let minorStep = step / Double(subdivisions)

                Canvas { ctx, size in
                    let halfSpan = Double(midX / stepPx) * step
                    let visLo = max(domain.lowerBound, value - halfSpan - minorStep)
                    let visHi = min(domain.upperBound, value + halfSpan + minorStep)
                    let kMin = Int(ceil((visLo - 1e-9) / minorStep))
                    let kMax = Int(floor((visHi + 1e-9) / minorStep))

                    // Dot-matrix tick columns (authentic circular Nothing dots!)
                    let dotSpacing: CGFloat = 4.2
                    let topY: CGFloat = 9.0

                    if kMin <= kMax {
                        for k in kMin...kMax {
                            let v = Double(k) * minorStep
                            if v < domain.lowerBound - 1e-7 || v > domain.upperBound + 1e-7 { continue }
                            let x = midX + CGFloat((v - value) / step) * stepPx
                            if x < -20 || x > size.width + 20 { continue }
                            let fade = min(1, max(0, min(x, size.width - x) / 26))
                            let major = k % subdivisions == 0
                            let half = !major && k % (subdivisions / 2) == 0
                            let isZero = k == 0

                            let rows = major ? 3 : (half ? 2 : 1)
                            let r: CGFloat = major ? 1.45 : (half ? 1.15 : 0.9)
                            let alpha = (major ? 0.92 : (half ? 0.55 : 0.30)) * fade

                            for row in 0..<rows {
                                let y = topY + CGFloat(row) * dotSpacing
                                let dotColor = isZero && row == 0 ? theme.ink.opacity(fade) : theme.ink.opacity(alpha)
                                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                         with: .color(dotColor))
                            }

                            if major && fade > 0.18 {
                                let nearCenter = abs(v - value) < step * 0.14
                                let txt = Text(label(v))
                                    .font(.system(size: 10.5, weight: nearCenter ? .bold : .medium, design: .monospaced))
                                    .foregroundStyle((nearCenter ? theme.ink : theme.muted).opacity(fade))
                                ctx.draw(txt, at: CGPoint(x: x, y: size.height - 8))
                            }
                        }
                    }

                    // Centered Nothing Red Index Needle (triangle cap + vertical glowing red dot column)
                    var cap = Path()
                    cap.move(to: CGPoint(x: midX - 4.2, y: 1.0))
                    cap.addLine(to: CGPoint(x: midX + 4.2, y: 1.0))
                    cap.addLine(to: CGPoint(x: midX, y: 6.2))
                    cap.closeSubpath()
                    ctx.fill(cap, with: .color(theme.red))

                    for row in 0..<4 {
                        let y = topY + CGFloat(row) * dotSpacing
                        let rr: CGFloat = 1.6
                        ctx.fill(Path(ellipseIn: CGRect(x: midX - rr, y: y - rr, width: rr * 2, height: rr * 2)),
                                 with: .color(theme.red))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { ev in
                            if dragStart == nil {
                                dragStart = value
                                lastValue = value
                                lastMajor = Int((value / max(1e-8, step)).rounded())
                                didDrag = false
                            }
                            guard let start = dragStart else { return }
                            if abs(ev.translation.width) >= 3 { didDrag = true }
                            if didDrag {
                                let raw = start - Double(ev.translation.width / stepPx) * step
                                let next = snap(raw)
                                let prev = lastValue ?? start
                                if abs(next - prev) > 1e-10 {
                                    fireDetent(from: prev, to: next)
                                    lastValue = next
                                    onChange(next)
                                }
                            }
                        }
                        .onEnded { ev in
                            if !didDrag {
                                let start = dragStart ?? value
                                let raw = start + Double((ev.location.x - midX) / stepPx) * step
                                let nearestMajor = (raw / step).rounded() * step
                                let majorX = midX + CGFloat((nearestMajor - start) / step) * stepPx
                                let target = (abs(ev.location.x - majorX) <= 13 && domain.contains(nearestMajor))
                                    ? snap(nearestMajor) : snap(raw)
                                onChange(target)
                                FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
                            }
                            dragStart = nil
                            lastValue = nil
                            lastMajor = nil
                            didDrag = false
                        }
                )
                .background(
                    ScrollWheelCatcher(
                        onBegin: { lastValue = value },
                        onDelta: { px, fine in
                            let cur = lastValue ?? value
                            let mult = fine ? 0.25 : 0.75
                            let next = snap(cur + Double(px / stepPx) * step * mult)
                            if abs(next - cur) > 1e-10 {
                                fireDetent(from: cur, to: next)
                                lastValue = next
                                onChange(next)
                            }
                        },
                        onEnd: { lastValue = nil }
                    )
                )
            }
            .frame(height: 40)
            stepButton(1)
        }
    }

    private func stepButton(_ dir: Int) -> some View {
        let enabled = dir < 0 ? value > domain.lowerBound + 1e-6 : value < domain.upperBound - 1e-6
        return Button {
            onStep(dir)
            FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
        } label: {
            Image(systemName: dir < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? theme.muted : theme.dim)
                .frame(width: 24, height: 34)
                .background(theme.elevated.opacity(enabled ? 0.8 : 0.35), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Read-only dot-matrix full-range overview rail beneath the Nothing Vernier.
struct NothingDotRangeBar: View {
    let value: Double
    let domain: ClosedRange<Double>
    let leftLabel: String
    let rightLabel: String
    let theme: NothingTheme

    var body: some View {
        let span = max(1e-8, domain.upperBound - domain.lowerBound)
        let norm = min(1, max(0, (value - domain.lowerBound) / span))
        let zeroNorm = domain.contains(0) ? (0 - domain.lowerBound) / span : nil

        HStack(spacing: 8) {
            Text(leftLabel).font(NothingPalette.mono9).foregroundStyle(theme.muted).frame(width: 28, alignment: .trailing)
            GeometryReader { geo in
                let count = max(18, Int(geo.size.width / 7.5))
                let activeDot = Int((norm * Double(count - 1)).rounded())
                let zeroDot = zeroNorm.map { Int(($0 * Double(count - 1)).rounded()) }
                Canvas { ctx, size in
                    let cy = size.height * 0.5
                    for i in 0..<count {
                        let t = CGFloat(i) / CGFloat(max(1, count - 1))
                        let x = 3 + t * (size.width - 6)
                        let isCur = i == activeDot
                        let isZero = i == zeroDot
                        let inSpan: Bool
                        if let z = zeroDot {
                            inSpan = (i >= min(z, activeDot) && i <= max(z, activeDot))
                        } else {
                            inSpan = i <= activeDot
                        }
                        let r: CGFloat = isCur ? 3.2 : (isZero ? 2.0 : 1.15)
                        let col: Color = isCur ? theme.red : (inSpan ? theme.ink.opacity(0.65) : theme.dim)
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: cy - r, width: r * 2, height: r * 2)),
                                 with: .color(col))
                    }
                }
            }
            .frame(height: 11)
            Text(rightLabel).font(NothingPalette.mono9).foregroundStyle(theme.muted).frame(width: 34, alignment: .leading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Nothing Dot-Matrix Calibrated Slider (for Finish & Emulsion Texture)

struct NothingDotSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var step: Double = 0.05
    var valueText: String
    let theme: NothingTheme
    let onChange: (Double) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var span: Double { max(1e-8, range.upperBound - range.lowerBound) }
    private var isModified: Bool { abs(value - defaultValue) > max(1e-4, step * 0.25) }

    private func snap(_ raw: Double) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        let rounded = (clamped / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, (rounded * 1000).rounded() / 1000))
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if isModified {
                    Circle().fill(theme.red).frame(width: 5, height: 5)
                }
                Text(title.uppercased())
                    .font(NothingPalette.mono9)
                    .tracking(0.9)
                    .foregroundStyle(isModified ? theme.ink : theme.muted)
                    .lineLimit(1)
                Spacer()
                Button {
                    onChange(defaultValue)
                    FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
                } label: {
                    Text(valueText)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isModified ? theme.red : theme.ink)
                }
                .buttonStyle(.plain)
                .help("Click value to reset \(title)")
            }

            GeometryReader { geo in
                let pad: CGFloat = 5
                let w = max(1, geo.size.width - pad * 2)
                let norm = min(1, max(0, (value - range.lowerBound) / span))
                let defNorm = min(1, max(0, (defaultValue - range.lowerBound) / span))
                let dots = max(19, min(35, Int(w / 6.5)))

                Canvas { ctx, size in
                    let cy = size.height * 0.5
                    let curIdx = Int((norm * Double(dots - 1)).rounded())
                    let defIdx = Int((defNorm * Double(dots - 1)).rounded())

                    for i in 0..<dots {
                        let x = pad + w * CGFloat(i) / CGFloat(dots - 1)
                        let isCur = i == curIdx
                        let isDef = i == defIdx
                        let lit: Bool = (i >= min(defIdx, curIdx) && i <= max(defIdx, curIdx))
                        let r: CGFloat = isCur ? 3.8 : (isDef ? 2.1 : (lit ? 1.5 : 1.15))
                        let c: Color
                        if isCur { c = theme.red }
                        else if lit { c = theme.ink.opacity(0.88) }
                        else if isDef { c = theme.muted }
                        else { c = theme.dim }
                        ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: cy - r, width: r * 2, height: r * 2)),
                                 with: .color(c))
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            let t = Double((g.location.x - pad) / w)
                            let next = snap(range.lowerBound + t * span)
                            if abs(next - value) > 1e-8 {
                                if abs(next - defaultValue) < 1e-6 {
                                    FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
                                }
                                onChange(next)
                            }
                        }
                )
            }
            .frame(height: 18)
        }
    }
}

// MARK: - Nothing Dot-Matrix Live Scope (Real Metal Histogram / Curve / Waveform)

struct NothingDotScope: View {
    let scopes: ScanScopesData?
    let finish: ScanFinish
    let clipping: ScanClippingStats
    @Binding var kind: ScanScopeKind
    let theme: NothingTheme

    private let kinds: [ScanScopeKind] = [.histogram, .toneCurve, .waveform]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(kinds) { item in
                    let sel = kind == item
                    Button { kind = item } label: {
                        Text(item.shortTitle.uppercased())
                            .font(NothingPalette.mono9)
                            .tracking(0.8)
                            .foregroundStyle(sel ? theme.invertedInk : theme.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(sel ? theme.invertedBg : theme.elevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                let hiClip = clipping.output_high_pct
                let loClip = clipping.output_low_pct
                HStack(spacing: 6) {
                    Text(String(format: "LO %.1f%%", loClip))
                        .foregroundStyle(loClip > 0.5 ? theme.red : theme.muted)
                    Text(String(format: "HI %.1f%%", hiClip))
                        .foregroundStyle(hiClip > 0.5 ? theme.red : theme.muted)
                }
                .font(NothingPalette.mono9)
            }

            // OLED Smoked Scope Window
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.oledWell)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)

                Canvas { ctx, size in
                    let padX: CGFloat = 10
                    let padY: CGFloat = 8
                    let w = max(1, size.width - padX * 2)
                    let h = max(1, size.height - padY * 2)

                    // Subtle dot-matrix scope graticule
                    let gx = 16, gy = 6
                    for r in 0...gy {
                        for c in 0...gx {
                            let x = padX + w * CGFloat(c) / CGFloat(gx)
                            let y = padY + h * CGFloat(r) / CGFloat(gy)
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)),
                                     with: .color(Color.white.opacity(0.10)))
                        }
                    }

                    switch kind {
                    case .histogram, .parade, .vectorscope:
                        drawDotHistogram(ctx: ctx, padX: padX, padY: padY, w: w, h: h)
                    case .toneCurve:
                        drawDotCurve(ctx: ctx, padX: padX, padY: padY, w: w, h: h)
                    case .waveform:
                        drawDotWaveform(ctx: ctx, padX: padX, padY: padY, w: w, h: h)
                    }
                }
            }
            .frame(height: 112)
        }
    }

    private func drawDotHistogram(ctx: GraphicsContext, padX: CGFloat, padY: CGFloat, w: CGFloat, h: CGFloat) {
        let luma = scopes?.histLuma ?? []
        let rArr = scopes?.histR ?? []
        let cols = 34
        let rows = 15
        // Compress extreme single-bin spikes with sqrt scaling so midtones read richly in dot-matrix form
        let sorted = (luma + rArr).sorted()
        let p97 = sorted.isEmpty ? 1.0 : max(0.001, sorted[Int(Double(sorted.count - 1) * 0.96)])
        let pitchX = w / CGFloat(cols)
        let pitchY = h / CGFloat(rows)

        for c in 0..<cols {
            let idx = luma.isEmpty ? 0 : min(luma.count - 1, c * luma.count / cols)
            let rawL = luma.isEmpty ? (0.3 + 0.5 * sin(Double(c) * 0.28) * sin(Double(c) * 0.28)) : (luma[idx] / p97)
            let rawR = rArr.isEmpty ? rawL : (rArr[min(rArr.count - 1, idx)] / p97)
            let lv = min(1.0, pow(max(0.0, rawL), 0.52))
            let rv = min(1.0, pow(max(0.0, rawR), 0.52))
            let litRows = max(1, Int((lv * Double(rows)).rounded()))
            let redPeakRow = Int((rv * Double(rows)).rounded())

            for row in 0..<rows {
                let x = padX + (CGFloat(c) + 0.5) * pitchX
                let y = padY + h - (CGFloat(row) + 0.5) * pitchY
                if row < litRows {
                    let isHotEdge = row == litRows - 1 && (c == 0 || c == cols - 1) && lv > 0.35
                    let col: Color = isHotEdge ? NothingPalette.redLED : Color.white.opacity(0.86)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.5, y: y - 1.5, width: 3.0, height: 3.0)), with: .color(col))
                } else if row == redPeakRow && !rArr.isEmpty && rv > 0.15 {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)),
                             with: .color(NothingPalette.redLED.opacity(0.92)))
                }
            }
        }
    }

    private func drawDotCurve(ctx: GraphicsContext, padX: CGFloat, padY: CGFloat, w: CGFloat, h: CGFloat) {
        // Diagonal identity dotted line
        for i in 0...20 {
            let t = CGFloat(i) / 20.0
            let x = padX + t * w
            let y = padY + (1 - t) * h
            ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)),
                     with: .color(Color.white.opacity(0.22)))
        }
        // Tone curve preview driven by ScanFinish exposure/contrast/shadows/highlights/midtones
        let samples = 36
        for i in 0...samples {
            let xNorm = Double(i) / Double(samples)
            let evGain = pow(2.0, finish.exposure * 0.45)
            var y = min(1.0, max(0.0, xNorm * evGain))
            // Midtones gamma
            let mid = pow(2.0, -finish.midtones / 140.0)
            y = pow(max(0.0001, y), mid)
            // Contrast S-curve
            let c = finish.contrast / 100.0
            let s = y - 0.5
            y = min(1.0, max(0.0, y + c * s * (1.0 - 4.0 * s * s) * 0.65))
            // Shadows / Highlights lifts
            let shWeight = pow(1.0 - xNorm, 2.2)
            let hiWeight = pow(xNorm, 2.2)
            y = min(1.0, max(0.0, y + (finish.shadows / 260.0) * shWeight + (finish.highlights / 260.0) * hiWeight))

            let px = padX + CGFloat(xNorm) * w
            let py = padY + CGFloat(1.0 - y) * h
            let isEndpoint = i == 0 || i == samples
            ctx.fill(Path(ellipseIn: CGRect(x: px - 1.9, y: py - 1.9, width: 3.8, height: 3.8)),
                     with: .color(isEndpoint ? NothingPalette.red : Color.white))
        }
    }

    private func drawDotWaveform(ctx: GraphicsContext, padX: CGFloat, padY: CGFloat, w: CGFloat, h: CGFloat) {
        guard let sc = scopes, !sc.wfLuma.isEmpty, sc.wfCols > 0, sc.wfRows > 0 else {
            drawDotHistogram(ctx: ctx, padX: padX, padY: padY, w: w, h: h)
            return
        }
        let cols = sc.wfCols
        let rows = sc.wfRows
        let stepC = max(1, cols / 32)
        let stepR = max(1, rows / 14)
        for r in stride(from: 0, to: rows, by: stepR) {
            for c in stride(from: 0, to: cols, by: stepC) {
                let idx = r * cols + c
                guard idx < sc.wfLuma.count else { continue }
                let v = sc.wfLuma[idx]
                guard v > 0.08 else { continue }
                let x = padX + (CGFloat(c) / CGFloat(max(1, cols - 1))) * w
                let y = padY + (1.0 - CGFloat(r) / CGFloat(max(1, rows - 1))) * h
                let isHot = r >= rows - 2 && v > 0.35
                let rad: CGFloat = min(2.0, 0.9 + CGFloat(v) * 1.1)
                ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)),
                         with: .color(isHot ? NothingPalette.red : Color.white.opacity(min(0.95, 0.25 + v * 0.75))))
            }
        }
    }
}
