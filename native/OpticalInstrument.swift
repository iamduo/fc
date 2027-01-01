import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// OpticalPalette & EnvironmentValues.opticalLightTable live in Brand.swift so
// standalone icon builds (build-icon.sh) remain self-contained.

// MARK: - Section Header & Darkroom/Light Table Switch

struct OpticalSectionHeader: View {
    let title: String
    var detail: String = ""
    var action: (() -> Void)? = nil
    @Environment(\.opticalLightTable) private var lightTable

    private func heading(_ p: OpticalPalette) -> Text {
        // Only the register number is a fiducial. Plain headings don't need an accent.
        guard title.prefix(2).allSatisfy(\.isNumber), title.dropFirst(2).hasPrefix(" / ") else {
            return Text(title)
        }
        return Text("\(Text(title.prefix(2)).foregroundColor(p.signal))\(title.dropFirst(2))")
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 8) {
            heading(p)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(0.9)
                .foregroundStyle(p.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if !detail.isEmpty {
                if let action {
                    Button(action: action) {
                        Text(detail)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(p.inkSecondary)
                            .frame(minHeight: opticalTargetHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(detail)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(p.inkSecondary)
                }
            }
        }
        .textCase(.uppercase)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

private var opticalTargetHeight: CGFloat {
    #if os(iOS)
    44
    #else
    28
    #endif
}

struct OpticalModeToggle: View {
    @Binding var lightTable: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { lightTable.toggle() }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 0.941, green: 0.933, blue: 0.910), location: 0.0),
                                .init(color: Color(red: 0.941, green: 0.933, blue: 0.910), location: 0.49),
                                .init(color: Color(red: 0.04, green: 0.04, blue: 0.05), location: 0.51),
                                .init(color: Color(red: 0.04, green: 0.04, blue: 0.05), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(Circle().strokeBorder(p.lineStrong, lineWidth: 0.8))
                    .frame(width: 9.5, height: 9.5)
                ViewThatFits(in: .horizontal) {
                    Text(lightTable ? "LIGHT TABLE" : "DARKROOM")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)
                        .frame(width: 76, alignment: .leading)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .padding(.horizontal, 8)
            .frame(minWidth: opticalTargetHeight, minHeight: opticalTargetHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(lightTable ? "Switch to Darkroom mode" : "Switch to D50 Light Table mode")
        .help("Toggle Darkroom / D50 Archival Light Table")
    }
}

struct OpticalHairline: View {
    var vertical = false
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Rectangle()
            .fill(p.line)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
    }
}

// MARK: - Meter switch and format selector

struct OpticalMeterSwitch: View {
    let isOn: Bool
    let action: () -> Void
    @Environment(\.opticalLightTable) private var lightTable
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? p.invBg : p.elevated)
                    .overlay(
                        Capsule()
                            .strokeBorder(isOn ? p.invBg : p.lineStrong, lineWidth: 0.9)
                    )
                Circle()
                    .fill(isOn ? p.invInk : p.inkSecondary)
                    .frame(width: 14, height: 14)
                    .padding(3)
            }
            .frame(width: 38, height: 20)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
            .frame(minWidth: opticalTargetHeight, minHeight: opticalTargetHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

struct OpticalFormatSelector: View {
    let gates: [Int]
    let selected: Double
    let onSelect: (Int) -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 0) {
            ForEach(gates, id: \.self) { mm in
                let active = Double(mm) == selected
                Button { onSelect(mm) } label: {
                    Text(active ? "\(mm) mm" : "\(mm)")
                        .font(.system(size: 10, weight: active ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(active ? p.ink : p.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: opticalTargetHeight)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(p.elevated)
                                    .padding(2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("rail-gate-\(mm)")
                .accessibilityLabel("Format \(mm) mm")
                .accessibilityAddTraits(active ? .isSelected : [])
                .help("Use the \(mm) mm film gate")
            }
        }
        .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A compact, directly adjustable form of the existing film settings scale.
struct OpticalEffectScale: View {
    let title: String
    let value: Double
    let onPreview: (Double) -> Void
    let onCommit: () -> Void
    let onCancel: () -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let changed = abs(value - 1) > 0.001
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(p.inkSecondary)
                .frame(width: 76, alignment: .leading)
            CalibratedScale(value: value, range: 0...2, defaultValue: 1, step: 0.05,
                            majorCount: 4, minorPerMajor: 5, height: opticalTargetHeight,
                            focused: changed, compactMarks: true, onPreview: onPreview,
                            onCommit: onCommit, onCancel: onCancel)
                .accessibilityLabel(title)
                .accessibilityIdentifier("rail-effect-" + title.lowercased())
            Button {
                onPreview(value >= 1.5 ? 0.5 : value + 0.5)
                onCommit()
            } label: {
                Text(String(format: "%.2f×", value))
                    .font(.system(size: 12, design: .monospaced).monospacedDigit())
                    .foregroundStyle(changed ? p.signal : p.ink)
                    .frame(width: 52, height: opticalTargetHeight, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Step " + title)
            .accessibilityValue(String(format: "%.2f×", value))
            .help("Step \(title.lowercased()) by 0.5× or drag the scale for fine adjustments")
        }
    }
}

// MARK: - 3-Column Archival Telemetry Ledger

struct OpticalLedgerItem {
    let label: String
    let value: String
    var tint: Color? = nil
}

struct OpticalLedger: View {
    let items: [OpticalLedgerItem]
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 16) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.label)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .tracking(0.6)
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(item.value)
                        .font(.system(size: 14, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(item.tint ?? p.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    if index > 0 {
                        OpticalHairline(vertical: true).frame(height: 28).offset(x: -8)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(minHeight: opticalTargetHeight)
        .contentShape(Rectangle())
    }
}

// MARK: - Archival 35mm Rebate Specimen Badge

struct ArchivalRebateBadge: View {
    let chemistry: String
    let balance: String
    let speed: String
    var diverged: Bool = false
    @Environment(\.opticalLightTable) private var lightTable

    static func parseMetadata(stockID: String, stockName: String = "", family: String) -> (chem: String, bal: String, speed: String) {
        let lower = (stockID + " " + stockName).lowercased()
        if lower.contains("800t") || lower.contains("cinestill") { return ("CS-41", "3200K", "800T") }
        if lower.contains("500t") { return ("ECN-2", "3200K", "500T") }
        if lower.contains("200t") { return ("ECN-2", "3200K", "200T") }
        if lower.contains("portra 400") || lower.contains("portra400") { return ("C-41", "5500K", "400") }
        if lower.contains("portra 160") || lower.contains("portra160") { return ("C-41", "5500K", "160") }
        if lower.contains("portra 800") || lower.contains("portra800") { return ("C-41", "5500K", "800") }
        if lower.contains("pro 400") || lower.contains("pro400") { return ("C-41", "5500K", "400H") }
        if lower.contains("ektar") { return ("C-41", "5500K", "100") }
        if lower.contains("gold") { return ("C-41", "5500K", "200") }
        if lower.contains("ektachrome") || lower.contains("e100") { return ("E-6", "D50", "100") }
        if lower.contains("velvia 50") || lower.contains("velvia50") { return ("E-6", "D50", "50") }
        if lower.contains("velvia") { return ("E-6", "D50", "100") }
        if lower.contains("provia") { return ("E-6", "D50", "100F") }
        if lower.contains("kodachrome 64") || lower.contains("kodachrome64") { return ("K-14", "D50", "64") }
        if lower.contains("kodachrome 25") || lower.contains("kodachrome25") { return ("K-14", "D50", "25") }
        if lower.contains("kodachrome") { return ("K-14", "D50", "64") }
        if lower.contains("acros") { return ("B&W", "ORTHO", "100") }
        if lower.contains("trix") || lower.contains("tri-x") { return ("B&W", "PAN", "400") }
        if lower.contains("delta") { return ("B&W", "T-GRN", "100") }
        if lower.contains("hp5") { return ("B&W", "PAN", "400") }
        if lower.contains("double") || lower.contains("5222") { return ("D-96", "PAN", "5222") }
        if lower.contains("ortho") { return ("B&W", "ORTHO", "80") }
        if lower.contains("original") { return ("POS", "D50", "01") }
        if lower.contains("natural") { return ("NAT", "D65", "2D") }
        if lower.contains("neutral") { return ("RAW", "D65", "00") }
        let digits = (stockName.isEmpty ? stockID : stockName).filter(\.isNumber)
        let iso = digits.isEmpty ? String((stockName.isEmpty ? stockID : stockName).prefix(3)).uppercased() : String(digits.prefix(4))
        let isSlide = family.lowercased().contains("revers") || family.lowercased().contains("slide")
        return (isSlide ? "E-6" : "C-41", isSlide ? "D50" : "5500K", iso)
    }

    var body: some View {
        ArchivalRebateBadgeBody(
            chemistry: chemistry,
            balance: balance,
            speed: speed,
            diverged: diverged,
            lightTable: lightTable
        )
        .equatable()
    }
}

private struct ArchivalRebateBadgeBody: View, Equatable {
    let chemistry: String
    let balance: String
    let speed: String
    let diverged: Bool
    let lightTable: Bool

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(spacing: 4) {
            sprockets(p.inkSecondary.opacity(0.45))
            HStack(spacing: 4) {
                Text(speed)
                    .font(.system(size: 16, weight: .medium).monospacedDigit())
                    .tracking(-0.3)
                    .foregroundStyle(p.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(chemistry)
                    Text(balance)
                }
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(diverged ? p.signal : p.inkSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            sprockets(p.inkSecondary.opacity(0.45))
        }
        .padding(6)
        .frame(width: 84)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            if diverged {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(p.signal.opacity(0.65), lineWidth: 0.75)
            }
        }
    }

    private func sprockets(_ color: Color) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<8, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 0.6)
                    .fill(color)
                    .frame(height: 3)
            }
        }
    }
}

// MARK: - Circular Darkroom Photometer / Sensitometer / Color Head / Tone Loupe Reticle

enum OpticalReticleMode {
    case sensitometer(ev: Double, domain: ClosedRange<Double>, slide: Bool)
    case colorHead(warmth: Double, tint: Double, value: Double, domain: ClosedRange<Double>)
    case toneLoupe(ev: Double, contrast: Double, shadows: Double, highlights: Double)
    case horizon(degrees: Double)
}

/// The exposure scale is already on the workbench. Keep the illustrative
/// response curve available for inspection, and the two-axis color control live.
struct OpticalResponseControl: View {
    let mode: OpticalReticleMode
    let size: CGFloat
    var onBegin: (() -> Void)? = nil
    var onValueDelta: ((Double) -> Void)? = nil
    var onColorDrag: ((Double, Double) -> Void)? = nil
    var onCommit: (() -> Void)? = nil
    @Environment(\.opticalLightTable) private var lightTable
    @State private var showCurve = false

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        if case .sensitometer(let ev, _, let slide) = mode {
            Button { showCurve = true } label: {
                HStack(spacing: 6) {
                    Path { curve in
                        curve.move(to: CGPoint(x: 0, y: 12))
                        curve.addCurve(to: CGPoint(x: 18, y: 0),
                                       control1: CGPoint(x: 12, y: 12),
                                       control2: CGPoint(x: 6, y: 0))
                    }
                    .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    .frame(width: 18, height: 12)
                    .scaleEffect(y: slide ? -1 : 1)
                    Text("Exposure curve")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(p.inkSecondary)
                .fixedSize()
                .frame(minHeight: opticalTargetHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exposure-curve")
            .help("Inspect the exposure curve and drag to adjust exposure")
            .popover(isPresented: $showCurve) {
                VStack(spacing: 16) {
                    HStack {
                        Text("Exposure curve").font(.system(size: 15, weight: .medium))
                        Spacer()
                        Text(String(format: "%+.2f EV", ev))
                            .font(.system(size: 13, design: .monospaced).monospacedDigit())
                            .foregroundStyle(p.signal)
                    }
                    OpticalReticleView(mode: mode, size: 164, onBegin: onBegin,
                                       onValueDelta: onValueDelta, onCommit: onCommit)
                        .accessibilityLabel("Exposure")
                        .accessibilityValue(String(format: "%+.2f EV", ev))
                        .accessibilityIdentifier("exposure-curve-plot")
                    Text("The dot shows your exposure on an illustrative response curve. Drag right or up to increase exposure.")
                        .font(.system(size: 13))
                        .foregroundStyle(p.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(p.ink)
                .padding(20)
                .frame(width: 300)
                .background(p.rail)
                .environment(\.opticalLightTable, lightTable)
                .preferredColorScheme(lightTable ? .light : .dark)
            }
        } else if case .colorHead = mode {
            VStack(spacing: 2) {
                OpticalReticleView(mode: mode, size: size - 12, onBegin: onBegin,
                                   onColorDrag: onColorDrag, onCommit: onCommit, showsScale: false)
                Text("Color balance")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
            }
            .help("Drag horizontally for warmth and vertically for tint")
        }
    }
}

struct OpticalReticleView: View {
    let mode: OpticalReticleMode
    var size: CGFloat = 148
    var onBegin: (() -> Void)? = nil
    var onValueDelta: ((Double) -> Void)? = nil
    var onColorDrag: ((Double, Double) -> Void)? = nil
    var onCommit: (() -> Void)? = nil
    var showsScale = true
    @Environment(\.opticalLightTable) private var lightTable
    @State private var lastDrag: CGPoint?

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let c = CGPoint(x: w / 2, y: h / 2)
            let housingR = min(w, h) * 0.475

            // Deep optical lens barrel interior
            let barrelRect = CGRect(x: c.x - housingR, y: c.y - housingR, width: housingR * 2, height: housingR * 2)
            ctx.fill(Path(ellipseIn: barrelRect), with: .color(p.reticleWell))
            ctx.stroke(Path(ellipseIn: barrelRect), with: .color(p.lineStrong), lineWidth: 0.75)

            if showsScale {
                drawScale(in: &ctx, center: c, diameter: min(w, h))
            }

            // Inner glass reticle chamber
            let innerR = min(w, h) * (showsScale ? 0.355 : 0.415)
            let innerPath = Path(ellipseIn: CGRect(x: c.x - innerR, y: c.y - innerR, width: innerR * 2, height: innerR * 2))
            if showsScale { ctx.stroke(innerPath, with: .color(.white.opacity(0.12)), lineWidth: 0.7) }

            ctx.drawLayer { layer in
                layer.clip(to: innerPath)

                // Subtle densitometer crosshairs
                for k in -1...1 {
                    let off = CGFloat(k) * innerR * 0.48
                    var hLine = Path()
                    hLine.move(to: CGPoint(x: c.x - innerR, y: c.y + off))
                    hLine.addLine(to: CGPoint(x: c.x + innerR, y: c.y + off))
                    layer.stroke(hLine, with: .color(.white.opacity(0.065)), lineWidth: 0.6)
                    var vLine = Path()
                    vLine.move(to: CGPoint(x: c.x + off, y: c.y - innerR))
                    vLine.addLine(to: CGPoint(x: c.x + off, y: c.y + innerR))
                    layer.stroke(vLine, with: .color(.white.opacity(0.065)), lineWidth: 0.6)
                }

                switch mode {
                case .sensitometer(let ev, _, let slide):
                    drawSensitometer(in: &layer, center: c, innerR: innerR, ev: ev, slide: slide, coral: FilmIdentity.signal)
                case .colorHead(let warmth, let tint, _, _):
                    drawColorHead(in: &layer, center: c, innerR: innerR, warmth: warmth, tint: tint, coral: FilmIdentity.signal)
                case .toneLoupe(let ev, let contrast, let shadows, let highlights):
                    drawToneLoupe(in: &layer, center: c, innerR: innerR, ev: ev, contrast: contrast, shadows: shadows, highlights: highlights)
                case .horizon(let deg):
                    drawHorizon(in: &layer, center: c, innerR: innerR, degrees: deg, coral: FilmIdentity.signal)
                }
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .modifier(ReticleDragModifier(
            enabled: onValueDelta != nil || onColorDrag != nil,
            mode: mode,
            size: size,
            lastDrag: $lastDrag,
            onBegin: onBegin,
            onValueDelta: onValueDelta,
            onColorDrag: onColorDrag,
            onCommit: onCommit
        ))
    }

    private func drawScale(in ctx: inout GraphicsContext, center c: CGPoint, diameter: CGFloat) {
        // Outer 48-tick camera-lens graduation ring
        let rOut = diameter * 0.442
        for i in 0...48 {
            let deg = -135.0 + (Double(i) / 48.0) * 270.0
            let a = (deg - 90.0) * .pi / 180.0
            let major = i.isMultiple(of: 8)
            let mid = !major && i.isMultiple(of: 4)
            let len: CGFloat = major ? 5.2 : (mid ? 3.4 : 1.9)
            var tick = Path()
            tick.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * rOut, y: c.y + CGFloat(sin(a)) * rOut))
            tick.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * (rOut - len), y: c.y + CGFloat(sin(a)) * (rOut - len)))
            ctx.stroke(
                tick,
                with: .color(.white.opacity(i == 24 ? 0.85 : (major ? 0.44 : 0.15))),
                lineWidth: i == 24 ? 1.2 : (major ? 0.9 : 0.65)
            )
        }

        // Outer calibration index chevron
        let norm: Double
        switch mode {
        case .sensitometer(let ev, let dom, _):
            norm = (ev - dom.lowerBound) / max(1e-6, dom.upperBound - dom.lowerBound)
        case .colorHead(_, _, let val, let dom):
            norm = (val - dom.lowerBound) / max(1e-6, dom.upperBound - dom.lowerBound)
        case .toneLoupe(let ev, _, _, _):
            norm = (ev + 2.0) / 4.0
        case .horizon(let deg):
            norm = (deg + 15.0) / 30.0
        }
        let clampedNorm = min(1, max(0, norm))
        let needleDeg = -135.0 + clampedNorm * 270.0
        var needleCtx = ctx
        needleCtx.translateBy(x: c.x, y: c.y)
        needleCtx.rotate(by: .degrees(needleDeg))
        var chevron = Path()
        chevron.move(to: CGPoint(x: -2.6, y: -rOut - 0.5))
        chevron.addLine(to: CGPoint(x: 2.6, y: -rOut - 0.5))
        chevron.addLine(to: CGPoint(x: 0, y: -rOut + 6.2))
        chevron.closeSubpath()
        needleCtx.fill(chevron, with: .color(FilmIdentity.signal))
    }

    private func drawSensitometer(in ctx: inout GraphicsContext, center c: CGPoint, innerR: CGFloat, ev: Double, slide: Bool, coral: Color) {
        let pad: CGFloat = 7
        let x0 = c.x - innerR + pad, x1 = c.x + innerR - pad
        let y0 = c.y + innerR * 0.70, y1 = c.y - innerR * 0.70
        let shift = ev / 6.0
        // This reticle describes one exposure response. Its marker uses the
        // same curve as the line, including when viewing a transparency.
        func response(_ position: Double) -> Double {
            let density = 1 / (1 + exp(-7 * (position - 0.5 - shift * 0.45)))
            return slide ? 1 - density : density
        }
        var curve = Path()
        for i in 0...48 {
            let t = Double(i) / 48
            let pt = CGPoint(x: x0 + CGFloat(t) * (x1 - x0), y: y0 - CGFloat(response(t)) * (y0 - y1))
            if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
        }
        ctx.stroke(curve, with: .color(OpticalPalette(lightTable: false).ink.opacity(0.92)), lineWidth: 1.4)
        let u = min(0.88, max(0.12, 0.5 + ev / 4.2))
        let d = response(u)
        let mx = x0 + CGFloat(u) * (x1 - x0)
        let my = y0 - CGFloat(d) * (y0 - y1)

        var guide = Path()
        guide.move(to: CGPoint(x: mx, y: c.y - innerR))
        guide.addLine(to: CGPoint(x: mx, y: c.y + innerR))
        ctx.stroke(guide, with: .color(coral.opacity(0.45)), lineWidth: 0.8)
        let spot = Path(ellipseIn: CGRect(x: mx - 3.5, y: my - 3.5, width: 7, height: 7))
        ctx.fill(spot, with: .color(coral))
        ctx.stroke(spot, with: .color(OpticalPalette(lightTable: false).reticleWell), lineWidth: 1)
    }

    private func drawColorHead(in ctx: inout GraphicsContext, center c: CGPoint, innerR: CGFloat, warmth: Double, tint: Double, coral: Color) {
        for f in [0.36, 0.70] {
            let rr = innerR * CGFloat(f)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2)),
                       with: .color(.white.opacity(0.11)), lineWidth: 0.65)
        }
        let fnt = Font.system(size: 7.5, weight: .semibold, design: .monospaced)
        ctx.draw(Text("C").font(fnt).foregroundStyle(Color(red: 0.369, green: 0.741, blue: 1.0).opacity(0.78)), at: CGPoint(x: c.x - innerR + 9, y: c.y))
        ctx.draw(Text("W").font(fnt).foregroundStyle(Color(red: 1.0, green: 0.812, blue: 0.478).opacity(0.82)), at: CGPoint(x: c.x + innerR - 9, y: c.y))
        ctx.draw(Text("G").font(fnt).foregroundStyle(Color(red: 0.455, green: 0.906, blue: 0.749).opacity(0.78)), at: CGPoint(x: c.x, y: c.y - innerR + 9))
        ctx.draw(Text("M").font(fnt).foregroundStyle(Color(red: 0.863, green: 0.494, blue: 0.839).opacity(0.78)), at: CGPoint(x: c.x, y: c.y + innerR - 8))

        let bx = c.x + CGFloat((warmth / 0.6).clamped(to: -1...1)) * (innerR * 0.68)
        let by = c.y - CGFloat((tint / 0.45).clamped(to: -1...1)) * (innerR * 0.68)
        var vec = Path()
        vec.move(to: c); vec.addLine(to: CGPoint(x: bx, y: by))
        ctx.stroke(vec, with: .color(.white.opacity(0.40)), lineWidth: 0.85)
        ctx.fill(Path(ellipseIn: CGRect(x: bx - 2.8, y: by - 2.8, width: 5.6, height: 5.6)), with: .color(coral))
        ctx.stroke(Path(ellipseIn: CGRect(x: bx - 5.2, y: by - 5.2, width: 10.4, height: 10.4)), with: .color(.white.opacity(0.9)), lineWidth: 0.9)
    }

    private func drawToneLoupe(in ctx: inout GraphicsContext, center c: CGPoint, innerR: CGFloat, ev: Double, contrast: Double, shadows: Double, highlights: Double) {
        let x0 = c.x - innerR * 0.78, x1 = c.x + innerR * 0.78
        let y0 = c.y + innerR * 0.44, y1 = c.y - innerR * 0.56
        let channels: [(Double, Color, Color)] = [
            (0.28, Color(red: 0.369, green: 0.741, blue: 1.0).opacity(0.75), Color(red: 0.369, green: 0.741, blue: 1.0).opacity(0.14)),
            (0.50, Color(red: 0.455, green: 0.906, blue: 0.749).opacity(0.75), Color(red: 0.455, green: 0.906, blue: 0.749).opacity(0.14)),
            (0.70, Color(red: 1.0, green: 0.541, blue: 0.400).opacity(0.82), Color(red: 1.0, green: 0.541, blue: 0.400).opacity(0.16)),
        ]
        for (peak, stroke, fill) in channels {
            var area = Path()
            var line = Path()
            area.move(to: CGPoint(x: x0, y: y0))
            for i in 0...32 {
                let t = Double(i) / 32.0
                let v = min(1.0, 0.16 + 0.62 * exp(-pow((t - peak) * 3.8, 2)) + 0.36 * exp(-pow((t - 0.15) * 6.5, 2)))
                let pt = CGPoint(x: x0 + CGFloat(t) * (x1 - x0), y: y0 - CGFloat(v) * (y0 - y1) * 0.85)
                area.addLine(to: pt)
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            area.addLine(to: CGPoint(x: x1, y: y0))
            area.closeSubpath()
            ctx.fill(area, with: .color(fill))
            ctx.stroke(line, with: .color(stroke), lineWidth: 0.9)
        }
        var base = Path()
        base.move(to: CGPoint(x: x0, y: y0)); base.addLine(to: CGPoint(x: x1, y: y0))
        ctx.stroke(base, with: .color(.white.opacity(0.22)), lineWidth: 0.7)

        var curve = Path()
        for i in 0...32 {
            let t = Double(i) / 32.0
            var y = (t * pow(2.0, ev * 0.42)).clamped(to: 0...1)
            let s = y - 0.5
            y = (y + (contrast / 100.0) * s * (1.0 - 4.0 * s * s) * 0.62).clamped(to: 0...1)
            y = (y + (shadows / 260.0) * pow(1.0 - t, 2.2) + (highlights / 260.0) * pow(t, 2.2)).clamped(to: 0...1)
            let pt = CGPoint(x: x0 + CGFloat(t) * (x1 - x0), y: y0 - CGFloat(y) * (y0 - y1))
            if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
        }
        ctx.stroke(curve, with: .color(.white), lineWidth: 1.35)
        ctx.draw(Text("TONE LOUPE").font(.system(size: 6.6, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.46)),
                 at: CGPoint(x: c.x, y: c.y + innerR - 9.5))
    }

    private func drawHorizon(in ctx: inout GraphicsContext, center c: CGPoint, innerR: CGFloat, degrees: Double, coral: Color) {
        var ref = Path()
        ref.move(to: CGPoint(x: c.x - innerR * 0.76, y: c.y))
        ref.addLine(to: CGPoint(x: c.x + innerR * 0.76, y: c.y))
        ctx.stroke(ref, with: .color(.white.opacity(0.24)), lineWidth: 0.8)

        var rot = ctx
        rot.translateBy(x: c.x, y: c.y)
        rot.rotate(by: .degrees(degrees))
        var bar = Path()
        bar.move(to: CGPoint(x: -innerR * 0.68, y: 0))
        bar.addLine(to: CGPoint(x: innerR * 0.68, y: 0))
        rot.stroke(bar, with: .color(coral), lineWidth: 1.6)
        rot.fill(Path(ellipseIn: CGRect(x: -2.8, y: -2.8, width: 5.6, height: 5.6)), with: .color(coral))

        ctx.draw(Text("HORIZON").font(.system(size: 6.8, weight: .medium, design: .monospaced)).foregroundStyle(.white.opacity(0.46)),
                 at: CGPoint(x: c.x, y: c.y + innerR - 9.5))
    }
}

// MARK: - Continuous 81λ Spectral Sensitivity Datasheet Card + Live Wratten Overlay

struct SpectralSensitivityCard: View {
    let stockID: String
    let mountedFilter: LensFilter?
    var mountedBWFilter: BWContrastFilter? = nil
    @Environment(\.opticalLightTable) private var lightTable
    @State private var showingPlot = false

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Button { showingPlot = true } label: {
            Text("Spectrum")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.inkSecondary)
                .fixedSize()
                .frame(minHeight: opticalTargetHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Spectral sensitivity")
        .accessibilityIdentifier("stock-spectrum")
        .help("Show spectral sensitivity from 380 to 780 nm")
        .popover(isPresented: $showingPlot) {
            SpectralSensitivityBody(stockID: stockID, mountedFilter: mountedFilter,
                                    mountedBWFilter: mountedBWFilter, lightTable: lightTable)
                .frame(width: 320)
                .padding(12)
                .background(p.rail)
                .environment(\.opticalLightTable, lightTable)
                .preferredColorScheme(lightTable ? .light : .dark)
        }
    }
}

private struct SpectralSensitivityBody: View {
    let stockID: String
    let mountedFilter: LensFilter?
    let mountedBWFilter: BWContrastFilter?
    private let chartHeight: CGFloat = 116
    let lightTable: Bool

    private var isBWStock: Bool {
        ["acros100", "trix400", "delta100", "hp5plus", "doublex5222", "ortho80"].contains(stockID.lowercased())
    }

    private func bwSensitivity(_ t: Double) -> Double {
        let nm = 380.0 + 400.0 * t
        let s = stockID.lowercased()
        let cutoff: Double
        let steep: Double
        let dip: Double
        switch s {
        case "ortho80":     cutoff = 574.0; steep = 11.0; dip = 0.08
        case "acros100":    cutoff = 630.0; steep = 10.0; dip = 0.14
        case "delta100":    cutoff = 644.0; steep = 11.0; dip = 0.10
        case "hp5plus":     cutoff = 651.0; steep = 12.0; dip = 0.11
        case "doublex5222": cutoff = 648.0; steep = 11.0; dip = 0.22
        default:            cutoff = 652.0; steep = 11.0; dip = 0.18 // trix400
        }
        let blue = 0.90 * exp(-0.5 * pow((nm - 415.0) / 58.0, 2))
        let mid = (0.76 - dip * exp(-0.5 * pow((nm - 505.0) / 26.0, 2)))
        let redEdge = 1.0 / (1.0 + exp((nm - cutoff) / steep))
        let base = max(blue, mid) * redEdge
        return min(0.95, max(0.02, base))
    }

    private func wrattenTransmittance(_ flt: BWContrastFilter, t: Double) -> Double {
        let nm = 380.0 + 400.0 * t
        switch flt {
        case .w8:  return 0.90 / (1.0 + exp(-(nm - 480.0) / 9.0))
        case .w21: return 0.90 / (1.0 + exp(-(nm - 554.0) / 8.0))
        case .w25: return 0.90 / (1.0 + exp(-(nm - 604.0) / 8.0))
        case .w11: return 0.56 * exp(-0.5 * pow((nm - 532.0) / 48.0, 2))
        }
    }

    private func wrattenColor(_ flt: BWContrastFilter) -> Color {
        switch flt {
        case .w8:  return Color(red: 0.93, green: 0.83, blue: 0.30)
        case .w21: return Color(red: 0.95, green: 0.55, blue: 0.20)
        case .w25: return Color(red: 0.90, green: 0.30, blue: 0.28)
        case .w11: return Color(red: 0.35, green: 0.80, blue: 0.48)
        }
    }

    private var peaks: [(c: Double, w: Double, h: Double)] {
        let lower = stockID.lowercased()
        if lower.contains("800t") || lower.contains("cinestill") {
            return [(0.19, 0.09, 0.94), (0.47, 0.09, 0.80), (0.76, 0.10, 0.86)]
        }
        if lower.contains("pro400") {
            return [(0.21, 0.09, 0.80), (0.43, 0.12, 0.90), (0.72, 0.09, 0.76)]
        }
        if lower.contains("ektar") {
            return [(0.20, 0.075, 0.86), (0.49, 0.08, 0.92), (0.75, 0.075, 0.96)]
        }
        if lower.contains("velvia") {
            return [(0.21, 0.07, 0.94), (0.49, 0.07, 0.98), (0.76, 0.07, 0.98)]
        }
        if lower.contains("kodachrome") {
            return [(0.19, 0.085, 0.80), (0.48, 0.09, 0.84), (0.76, 0.09, 0.95)]
        }
        if lower.contains("ektachrome") || lower.contains("e100") {
            return [(0.20, 0.08, 0.92), (0.48, 0.085, 0.88), (0.73, 0.085, 0.86)]
        }
        return [(0.20, 0.09, 0.78), (0.48, 0.10, 0.84), (0.74, 0.09, 0.90)]
    }

    private func filterTransmittance(_ filter: LensFilter, t: Double) -> Double {
        switch filter {
        case .warmLight: return 0.64 + 0.32 * pow(t, 0.68)
        case .warmMed:   return 0.54 + 0.42 * pow(t, 0.78)
        case .warm:      return 0.44 + 0.52 * pow(t, 0.86)
        case .amber:     return 0.14 + 0.82 / (1.0 + exp(-9.0 * (t - 0.38)))
        case .coolLight: return 0.92 - 0.24 * pow(t, 1.15)
        case .cool:      return 0.91 - 0.42 * pow(t, 1.22)
        case .blue:      return 0.90 - 0.68 * pow(t, 1.30)
        }
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        // Keep the plot on a fixed dark surround, including its grid and curve inks.
        let well = OpticalPalette(lightTable: false)
        let filterName = isBWStock ? mountedBWFilter?.shortTitle : mountedFilter?.rawValue
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text("SPECTRAL SENSITIVITY")
                Spacer(minLength: 0)
                if let filterName {
                    Text(filterName).foregroundStyle(FilmIdentity.signal)
                }
                Text("81λ")
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .tracking(0.9)
            .foregroundStyle(well.inkSecondary)
            .lineLimit(1)

            Canvas { ctx, size in
                let w = size.width, h = chartHeight
                // The 81 samples span 380…780 nm. Ticks, labels and curves share that origin.
                for nm in stride(from: 400, through: 750, by: 50) {
                    let x = w * CGFloat(nm - 380) / 400
                    let major = nm.isMultiple(of: 100)
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: major ? 0 : h - 3))
                    tick.addLine(to: CGPoint(x: x, y: h + 1))
                    ctx.stroke(tick, with: .color(well.ink.opacity(major ? 0.16 : 0.3)), lineWidth: 0.75)
                    if major {
                        let value = Text("\(nm)").font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(well.inkSecondary)
                        ctx.draw(value, at: CGPoint(x: x, y: h + 9))
                    }
                }
                ctx.draw(Text("nm").font(.system(size: 9, design: .monospaced)).foregroundStyle(well.inkSecondary),
                         at: CGPoint(x: w, y: h + 9), anchor: .trailing)
                for j in 1..<3 {
                    let y = h * CGFloat(j) / 3.0
                    var g = Path(); g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: w, y: y))
                    ctx.stroke(g, with: .color(well.line), lineWidth: 0.6)
                }

                if isBWStock {
                    var area = Path()
                    var line = Path()
                    area.move(to: CGPoint(x: 0, y: h - 2))
                    for s in 0...80 {
                        let t = Double(s) / 80.0
                        let v = bwSensitivity(t)
                        let pt = CGPoint(x: CGFloat(t) * w, y: h - 3 - CGFloat(v) * (h - 8))
                        area.addLine(to: pt)
                        if s == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                    }
                    area.addLine(to: CGPoint(x: w, y: h - 2))
                    area.closeSubpath()
                    ctx.fill(area, with: .color(well.ink.opacity(0.08)))
                    ctx.stroke(line, with: .color(well.ink.opacity(0.88)), lineWidth: 1.4)

                    if let bw = mountedBWFilter {
                        var tr = Path()
                        for s in 0...80 {
                            let t = Double(s) / 80.0
                            let v = wrattenTransmittance(bw, t: t)
                            let pt = CGPoint(x: CGFloat(t) * w, y: h - 3 - CGFloat(v) * (h - 8))
                            if s == 0 { tr.move(to: pt) } else { tr.addLine(to: pt) }
                        }
                        ctx.stroke(tr, with: .color(wrattenColor(bw)), style: StrokeStyle(lineWidth: 1.45, dash: [4, 3]))
                    }
                } else {
                    let colors = [well.blueRay, well.greenRay, well.redRay]
                    for (idx, pk) in peaks.enumerated() {
                        var area = Path()
                        var line = Path()
                        area.move(to: CGPoint(x: 0, y: h - 2))
                        for s in 0...80 {
                            let t = Double(s) / 80.0
                            let z = (t - pk.c) / pk.w
                            let v = pk.h * exp(-0.5 * z * z) + 0.08 * pk.h * exp(-0.5 * pow((t - (pk.c - 0.10)) / (pk.w * 1.4), 2))
                            let pt = CGPoint(x: CGFloat(t) * w, y: h - 3 - CGFloat(min(0.96, v)) * (h - 8))
                            area.addLine(to: pt)
                            if s == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                        }
                        area.addLine(to: CGPoint(x: w, y: h - 2))
                        area.closeSubpath()
                        ctx.fill(area, with: .color(colors[idx].opacity(0.06)))
                        ctx.stroke(line, with: .color(colors[idx].opacity(0.88)), lineWidth: 1.1)
                    }

                    if let flt = mountedFilter {
                        var tr = Path()
                        for s in 0...80 {
                            let t = Double(s) / 80.0
                            let v = filterTransmittance(flt, t: t)
                            let pt = CGPoint(x: CGFloat(t) * w, y: h - 3 - CGFloat(v) * (h - 8))
                            if s == 0 { tr.move(to: pt) } else { tr.addLine(to: pt) }
                        }
                        ctx.stroke(tr, with: .color(well.ink.opacity(0.82)), style: StrokeStyle(lineWidth: 1.25, dash: [4, 3]))
                    }
                }
            }
            .frame(height: chartHeight + 14)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(p.reticleWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityValue("380 to 780 nanometers, 81 samples")
        .accessibilityIdentifier("stock-spectrum-plot")
    }
}

// MARK: - Subtle Darkroom Optical Easel Corner Fiducials

struct OpticalPhotoFiducials: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let len: CGFloat = 9
            Path { p in
                // Top-left
                p.move(to: CGPoint(x: 0, y: len)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: len, y: 0))
                // Top-right
                p.move(to: CGPoint(x: w - len, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: len))
                // Bottom-left
                p.move(to: CGPoint(x: 0, y: h - len)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: len, y: h))
                // Bottom-right
                p.move(to: CGPoint(x: w - len, y: h)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w, y: h - len))
            }
            .stroke(Color.white.opacity(0.20), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Floating Smoked-Glass Gallery Dock Shell

struct OpticalFloatingDock<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let shape = Capsule(style: .continuous)
        HStack(spacing: 2) {
            content
        }
        .padding(4)
        .background(Color(red: 0.062, green: 0.062, blue: 0.078).opacity(0.84), in: shape)
        .background(.ultraThinMaterial, in: shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
        .environment(\.colorScheme, .dark)
    }
}

struct OpticalDockButton: View {
    let title: String
    var icon: String? = nil
    var active: Bool
    var indicator = false
    let action: () -> Void

    var body: some View {
        let ink = OpticalPalette(lightTable: false).ink
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 11, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .tracking(0.3)
                if indicator { Circle().fill(FilmIdentity.signal).frame(width: 5, height: 5) }
            }
            .lineLimit(1)
            .foregroundStyle(active ? ink : ink.opacity(0.72))
            .padding(.horizontal, 10)
            .frame(minWidth: opticalTargetHeight, minHeight: opticalTargetHeight)
            .background(active ? ink.opacity(0.16) : Color.clear, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

// MARK: - Optical Sheet & Flow Primitives (shared by Mac & iPad modals, popovers, and panels)

private struct ReticleDragModifier: ViewModifier {
    let enabled: Bool
    let mode: OpticalReticleMode
    let size: CGFloat
    @Binding var lastDrag: CGPoint?
    let onBegin: (() -> Void)?
    let onValueDelta: ((Double) -> Void)?
    let onColorDrag: ((Double, Double) -> Void)?
    let onCommit: (() -> Void)?
    @State private var dragging = false

    func body(content: Content) -> some View {
        if enabled {
            content.gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { g in
                        if !dragging {
                            dragging = true
                            onBegin?()
                        }
                        if case .colorHead = mode, let onColorDrag {
                            let nx = Double((g.location.x - size / 2) / (size * 0.28)).clamped(to: -1...1)
                            let ny = Double(-(g.location.y - size / 2) / (size * 0.28)).clamped(to: -1...1)
                            onColorDrag(nx * 0.6, ny * 0.45)
                            return
                        }
                        if let onValueDelta {
                            let prev = lastDrag ?? g.startLocation
                            let dx = g.location.x - prev.x
                            let dy = prev.y - g.location.y
                            lastDrag = g.location
                            onValueDelta(Double(dx + dy) / 110.0)
                        }
                    }
                    .onEnded { _ in
                        dragging = false
                        lastDrag = nil
                        onCommit?()
                    }
            )
        } else {
            content
        }
    }
}

struct OpticalSheetHeader<Trailing: View>: View {
    let code: String
    let title: String
    var subtitle: String = ""
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.opticalLightTable) private var lightTable

    init(code: String, title: String, subtitle: String = "", @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.code = code
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                if !code.isEmpty {
                    Text(code)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(p.signal)
                        .textCase(.uppercase)
                }
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(p.ink)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

struct OpticalCard<Content: View>: View {
    var highlighted: Bool = false
    var padding: CGFloat = 12
    @ViewBuilder let content: Content
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        content
            .padding(padding)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(highlighted ? p.signal.opacity(0.75) : p.line, lineWidth: highlighted ? 1.0 : 0.8)
            )
    }
}

struct OpticalPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var disabled: Bool = false
    var height: CGFloat = 34
    var fullWidth = false
    let action: () -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)) }
                Text(title).font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(p.invInk)
            .padding(.horizontal, 14)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(p.invBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.38 : 1)
    }
}

struct OpticalSecondaryButton: View {
    let title: String
    var icon: String? = nil
    var active: Bool = false
    var disabled: Bool = false
    var height: CGFloat = 34
    let action: () -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .medium)) }
                Text(title).font(.system(size: 12, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? p.signal : p.ink)
            .padding(.horizontal, 12)
            .frame(height: height)
            .background(active ? p.elevated : p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(active ? p.signal.opacity(0.65) : p.line, lineWidth: 0.85)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.38 : 1)
    }
}

struct OpticalTag: View {
    let text: String
    var highlighted: Bool = false
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundStyle(highlighted ? p.signal : p.inkSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(highlighted ? p.signal.opacity(0.14) : p.elevated, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(highlighted ? p.signal.opacity(0.35) : p.line, lineWidth: 0.6)
            )
    }
}

struct OpticalCompactRebateBadge: View {
    let chemistry: String
    let speed: String
    var active: Bool = false
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(spacing: 1) {
            Text(chemistry)
                .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                .tracking(0.5)
                .foregroundStyle(active ? p.signal : p.inkSecondary)
            Text(speed)
                .font(.system(size: speed.count >= 4 ? 10.5 : 12, weight: .semibold, design: .monospaced).monospacedDigit())
                .foregroundStyle(active ? p.ink : p.ink.opacity(0.88))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 40, height: 30)
        .background(active ? p.elevated : p.surface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(active ? p.signal.opacity(0.8) : p.line, lineWidth: active ? 1 : 0.7)
        )
    }
}

// MARK: - Helper

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, self))
    }
}
