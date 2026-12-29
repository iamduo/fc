import Foundation
import SwiftUI

enum ScanDetailPreset: String, CaseIterable, Identifiable {
    case off = "off"
    case gentle = "gentle"
    case crisp = "crisp"

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    func apply(to finish: ScanFinish) -> ScanFinish {
        var out = finish
        switch self {
        case .off:
            out.sharpen_amount = 0; out.sharpen_radius = 1.2; out.sharpen_threshold = 0.02
            out.grain_smooth = 0; out.chroma_smooth = 0
        case .gentle:
            out.sharpen_amount = 28; out.sharpen_radius = 1.0; out.sharpen_threshold = 0.025
            out.grain_smooth = 18; out.chroma_smooth = 24
        case .crisp:
            out.sharpen_amount = 58; out.sharpen_radius = 1.2; out.sharpen_threshold = 0.015
            out.grain_smooth = 10; out.chroma_smooth = 20
        }
        return out
    }
}

enum ScanSurround: String, CaseIterable, Identifiable {
    case dark = "Dark"
    case midGray = "Mid-gray"
    case light = "Light"

    var id: String { rawValue }

    var backgroundColor: Color {
        switch self {
        case .dark: return Color(red: 0.055, green: 0.055, blue: 0.06)
        case .midGray: return Color(red: 0.46, green: 0.46, blue: 0.46)
        case .light: return Color(red: 0.88, green: 0.88, blue: 0.88)
        }
    }
}

enum ScanScopeKind: String, CaseIterable, Identifiable {
    case histogram = "Histogram"
    case toneCurve = "Tone curve"
    case waveform = "Waveform"
    case parade = "Parade"
    case vectorscope = "Vectorscope"

    var id: String { rawValue }
    var shortTitle: String {
        switch self {
        case .histogram: return "Hist"
        case .toneCurve: return "Curve"
        case .waveform: return "Wave"
        case .parade: return "Parade"
        case .vectorscope: return "Vector"
        }
    }
}

struct ScanScopesData: Equatable {
    var inputLabel: String = "Output · sRGB"
    var scopeLabel: String = "Frame"
    var statusLabel: String = "Draft"
    var bins: Int = 64
    var histR: [Double] = []
    var histG: [Double] = []
    var histB: [Double] = []
    var histLuma: [Double] = []
    var histInput: [Double] = []
    var clipping = ScanClippingStats()
    var wfCols: Int = 64
    var wfRows: Int = 32
    var wfLuma: [Double] = []
    var wfR: [Double] = []
    var wfG: [Double] = []
    var wfB: [Double] = []
    var vecSize: Int = 40
    var vecGrid: [Double] = []
    var shadowCast: (cb: Double, cr: Double) = (0, 0)
    var midtoneCast: (cb: Double, cr: Double) = (0, 0)
    var highlightCast: (cb: Double, cr: Double) = (0, 0)

    static func == (lhs: ScanScopesData, rhs: ScanScopesData) -> Bool {
        lhs.inputLabel == rhs.inputLabel && lhs.scopeLabel == rhs.scopeLabel
            && lhs.statusLabel == rhs.statusLabel && lhs.histLuma == rhs.histLuma
            && lhs.clipping == rhs.clipping && lhs.wfLuma == rhs.wfLuma && lhs.vecGrid == rhs.vecGrid
    }

    static func parse(_ dict: [String: Any]?) -> ScanScopesData? {
        guard let d = dict else { return nil }
        func doubles(_ k: String) -> [Double] { (d[k] as? [NSNumber])?.map(\.doubleValue) ?? [] }
        func pair(_ z: String) -> (Double, Double) {
            guard let b = d["color_by_brightness"] as? [String: Any],
                  let row = b[z] as? [String: Any] else { return (0, 0) }
            return ((row["cb"] as? NSNumber)?.doubleValue ?? 0,
                    (row["cr"] as? NSNumber)?.doubleValue ?? 0)
        }
        return ScanScopesData(
            inputLabel: (d["input_label"] as? String) ?? "Output · sRGB",
            scopeLabel: (d["scope_label"] as? String) ?? "Frame",
            statusLabel: (d["status_label"] as? String) ?? "Draft",
            bins: (d["bins"] as? Int) ?? 64,
            histR: doubles("hist_r"),
            histG: doubles("hist_g"),
            histB: doubles("hist_b"),
            histLuma: doubles("hist_luma"),
            histInput: doubles("hist_input"),
            clipping: ScanClippingStats.parse(d["clipping"] as? [String: Any]),
            wfCols: (d["wf_cols"] as? Int) ?? 64,
            wfRows: (d["wf_rows"] as? Int) ?? 32,
            wfLuma: doubles("wf_luma"),
            wfR: doubles("wf_r"),
            wfG: doubles("wf_g"),
            wfB: doubles("wf_b"),
            vecSize: (d["vec_size"] as? Int) ?? 40,
            vecGrid: doubles("vec_grid"),
            shadowCast: pair("shadows"),
            midtoneCast: pair("midtones"),
            highlightCast: pair("highlights")
        )
    }
}

/// Shared Mac + iPad darkroom Scopes inspector panel.
/// Always labeled with input space, frame/crop scope, and draft/settled status.
struct ScanScopesPanel: View {
    let scopes: ScanScopesData?
    let finish: ScanFinish
    @Binding var selectedKind: ScanScopeKind
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(ScanScopeKind.allCases) { kind in
                    let sel = selectedKind == kind
                    Button { selectedKind = kind } label: {
                        Text(kind.shortTitle)
                            .font(.system(size: 10, weight: sel ? .semibold : .medium, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(sel ? p.invInk : p.inkSecondary)
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(sel ? p.invBg : p.elevated, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(kind.rawValue)
                }
            }

            HStack(spacing: 6) {
                Text(selectedKind.rawValue.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(p.ink)
                Spacer(minLength: 4)
                if let s = scopes {
                    Text("\(s.inputLabel) · \(s.scopeLabel) · \(s.statusLabel)")
                        .font(.system(size: 9, design: .monospaced)).monospacedDigit().lineLimit(1)
                        .foregroundStyle(p.inkSecondary)
                }
            }

            Group {
                switch selectedKind {
                case .histogram:
                    histogramCanvas
                case .toneCurve:
                    toneCurveCanvas
                case .waveform:
                    waveformCanvas
                case .parade:
                    paradeCanvas
                case .vectorscope:
                    vectorscopeView
                }
            }
            .frame(height: 126)
            .background(p.reticleWell, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.lineStrong, lineWidth: 0.8))
        }
        .padding(10)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
    }

    private var histogramCanvas: some View {
        Canvas { ctx, size in
            guard let s = scopes, !s.histLuma.isEmpty else { return }
            func drawCurve(_ vals: [Double], color: Color, fill: Double) {
                guard vals.count > 1 else { return }
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in vals.enumerated() {
                    let x = CGFloat(i) / CGFloat(vals.count - 1) * size.width
                    let y = size.height * (1.0 - CGFloat(min(1, max(0, v))) * 0.92)
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                ctx.fill(path, with: .color(color.opacity(fill)))
                ctx.stroke(path, with: .color(color.opacity(0.85)), lineWidth: 1)
            }
            drawCurve(s.histR, color: .red, fill: 0.16)
            drawCurve(s.histG, color: .green, fill: 0.16)
            drawCurve(s.histB, color: .blue, fill: 0.18)
            drawCurve(s.histLuma, color: .white, fill: 0.10)
        }
        .overlay(alignment: .topTrailing) {
            if let c = scopes?.clipping {
                Text(String(format: "Clip R/G/B hi %.1f/%.1f/%.1f%% · lo %.1f%%", c.r_high_pct, c.g_high_pct, c.b_high_pct, c.output_low_pct))
                    .font(.system(size: 9)).monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.72)).padding(6)
            }
        }
    }

    private var toneCurveCanvas: some View {
        Canvas { ctx, size in
            // Background input distribution histogram
            if let hist = scopes?.histInput, hist.count > 1 {
                var bg = Path()
                bg.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in hist.enumerated() {
                    let x = CGFloat(i) / CGFloat(hist.count - 1) * size.width
                    let y = size.height * (1.0 - CGFloat(min(1, max(0, v))) * 0.85)
                    bg.addLine(to: CGPoint(x: x, y: y))
                }
                bg.addLine(to: CGPoint(x: size.width, y: size.height))
                bg.closeSubpath()
                ctx.fill(bg, with: .color(Color.white.opacity(0.10)))
            }
            // Identity diagonal reference
            var diag = Path()
            diag.move(to: CGPoint(x: 0, y: size.height))
            diag.addLine(to: CGPoint(x: size.width, y: 0))
            ctx.stroke(diag, with: .color(Color.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            // Black/white clip markers
            let bX = CGFloat(finish.black_clip * 0.01) * size.width
            let wX = CGFloat(min(1.0, finish.white_clip * 0.01)) * size.width
            if finish.black_clip > 0 {
                ctx.fill(Path(CGRect(x: bX, y: 0, width: 1, height: size.height)), with: .color(.cyan.opacity(0.6)))
            }
            if finish.white_clip < 100 {
                ctx.fill(Path(CGRect(x: wX, y: 0, width: 1, height: size.height)), with: .color(.orange.opacity(0.7)))
            }
            // Active scan tone response curve
            var curve = Path()
            let steps = 96
            for i in 0...steps {
                let xIn = Double(i) / Double(steps)
                let yOut = min(1.0, max(0.0, ScanMath.evalToneCurve(xIn, finish)))
                let pt = CGPoint(x: CGFloat(xIn) * size.width, y: (1.0 - CGFloat(yOut)) * size.height)
                if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            ctx.stroke(curve, with: .color(.white), lineWidth: 1.75)
            // 18% gray pivot dot
            let pivY = min(1.0, max(0.0, ScanMath.evalToneCurve(0.18, finish)))
            let pivPt = CGPoint(x: 0.18 * size.width, y: (1.0 - CGFloat(pivY)) * size.height)
            ctx.fill(Path(ellipseIn: CGRect(x: pivPt.x - 3.5, y: pivPt.y - 3.5, width: 7, height: 7)),
                     with: .color(FilmIdentity.signal))
        }
        .overlay(alignment: .topLeading) {
            Text("Finish adjustment curve · 18% pivot")
                .font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.65)).padding(6)
        }
    }

    private var waveformCanvas: some View {
        Canvas { ctx, size in
            guard let s = scopes, s.wfLuma.count == s.wfCols * s.wfRows else { return }
            let cw = size.width / CGFloat(s.wfCols)
            let ch = size.height / CGFloat(s.wfRows)
            for row in 0..<s.wfRows {
                for col in 0..<s.wfCols {
                    let v = s.wfLuma[row * s.wfCols + col]
                    if v > 0.02 {
                        let y = size.height - CGFloat(row + 1) * ch
                        ctx.fill(Path(CGRect(x: CGFloat(col) * cw, y: y, width: cw + 0.5, height: ch + 0.5)),
                                 with: .color(Color.white.opacity(min(0.95, v * 0.9))))
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Text("Luma waveform · L → R").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.6)).padding(6)
        }
    }

    private var paradeCanvas: some View {
        Canvas { ctx, size in
            guard let s = scopes, s.wfR.count == s.wfCols * s.wfRows else { return }
            let third = size.width / 3.0
            let cw = third / CGFloat(s.wfCols)
            let ch = size.height / CGFloat(s.wfRows)
            let channels: [([Double], Color, CGFloat)] = [
                (s.wfR, Color(red: 1, green: 0.32, blue: 0.28), 0),
                (s.wfG, Color(red: 0.28, green: 0.92, blue: 0.42), third),
                (s.wfB, Color(red: 0.34, green: 0.58, blue: 1), third * 2),
            ]
            for (vals, color, xOff) in channels {
                for row in 0..<s.wfRows {
                    for col in 0..<s.wfCols {
                        let v = vals[row * s.wfCols + col]
                        if v > 0.02 {
                            let y = size.height - CGFloat(row + 1) * ch
                            ctx.fill(Path(CGRect(x: xOff + CGFloat(col) * cw, y: y, width: cw + 0.4, height: ch + 0.4)),
                                     with: .color(color.opacity(min(0.95, v * 0.9))))
                        }
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Text("RGB Parade").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.6)).padding(6)
        }
    }

    private var vectorscopeView: some View {
        HStack(spacing: 12) {
            Canvas { ctx, size in
                let d = min(size.width, size.height) - 10
                let ox = (size.width - d) * 0.5, oy = (size.height - d) * 0.5
                let center = CGPoint(x: ox + d * 0.5, y: oy + d * 0.5)
                ctx.stroke(Path(ellipseIn: CGRect(x: ox, y: oy, width: d, height: d)),
                           with: .color(Color.white.opacity(0.20)), lineWidth: 1)
                ctx.stroke(Path(ellipseIn: CGRect(x: ox + d * 0.25, y: oy + d * 0.25, width: d * 0.5, height: d * 0.5)),
                           with: .color(Color.white.opacity(0.10)), lineWidth: 1)
                // Crosshairs
                var cross = Path()
                cross.move(to: CGPoint(x: ox, y: center.y)); cross.addLine(to: CGPoint(x: ox + d, y: center.y))
                cross.move(to: CGPoint(x: center.x, y: oy)); cross.addLine(to: CGPoint(x: center.x, y: oy + d))
                ctx.stroke(cross, with: .color(Color.white.opacity(0.12)), lineWidth: 1)
                if let s = scopes, s.vecGrid.count == s.vecSize * s.vecSize {
                    let cell = d / CGFloat(s.vecSize)
                    for row in 0..<s.vecSize {
                        for col in 0..<s.vecSize {
                            let v = s.vecGrid[row * s.vecSize + col]
                            if v > 0.04 {
                                let px = ox + CGFloat(col) * cell
                                let py = oy + d - CGFloat(row + 1) * cell
                                ctx.fill(Path(CGRect(x: px, y: py, width: cell + 0.5, height: cell + 0.5)),
                                         with: .color(FilmIdentity.signal.opacity(min(0.95, v))))
                            }
                        }
                    }
                }
            }.frame(width: 126)

            // Color by brightness bars (Shadow / Midtone / Highlight casts)
            if let s = scopes {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Color by brightness").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                    castRow("Shadows", cb: s.shadowCast.cb, cr: s.shadowCast.cr)
                    castRow("Midtones", cb: s.midtoneCast.cb, cr: s.midtoneCast.cr)
                    castRow("Highlights", cb: s.highlightCast.cb, cr: s.highlightCast.cr)
                    Spacer(minLength: 0)
                    Text("Centered = neutral gray").font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.45))
                }.padding(.vertical, 8).padding(.trailing, 8)
            }
            Spacer(minLength: 0)
        }
    }

    private func castRow(_ label: String, cb: Double, cr: Double) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 10)).foregroundStyle(Color.white.opacity(0.7)).frame(width: 62, alignment: .leading)
            Text(String(format: "Cb %+.3f  Cr %+.3f", cb, cr))
                .font(.system(size: 10)).monospacedDigit()
                .foregroundStyle(hypot(cb, cr) > 0.025 ? FilmIdentity.signal : Color.white.opacity(0.65))
        }
    }
}
