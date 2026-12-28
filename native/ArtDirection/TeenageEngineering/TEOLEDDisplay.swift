import SwiftUI

// MARK: - Iconic OP-1 / OP-XY Black OLED Vector Instrument Display
// Crisp high-contrast modernist vector graphics inside a recessed #08090B OLED window,
// strictly color-coded to the 4 physical encoders beside it:
//   ORANGE (#F25422) · BLUE (#3E9AD6) · GREEN (#6AB76B) · BONE (#EBE9E3)

enum TEOLEDMode {
    case develop(filmEV: Double, grain: Double, halation: Double, diffusion: Double, stock: ArtStock, gateMM: Double)
    case outputNegative(printEV: Double, warmth: Double, tint: Double, output: NegativeOutputCode, stock: ArtStock)
    case outputSlide(slideView: String, filmEV: Double, warmth: Double, tint: Double, stock: ArtStock)
    case finish(draft: ScanFinish, scopes: ScanScopesData?, clipping: ScanClippingStats, page: Int, bypass: Bool)
}

struct TEOLEDDisplay: View {
    let mode: TEOLEDMode
    let theme: TETheme
    var isBusy: Bool = false

    var body: some View {
        TEOLEDFrame(theme: theme, cornerRadius: 12) {
            VStack(spacing: 0) {
                // Top OLED micro status header
                oledTopBar
                // Main animated modernist vector schematic
                Canvas { ctx, size in
                    drawGrid(ctx: ctx, size: size)
                    switch mode {
                    case .develop(let ev, let grain, let hal, let dif, let stock, let gate):
                        drawDevelopSchematic(ctx: ctx, size: size, ev: ev, grain: grain, halation: hal, diffusion: dif, stock: stock, gateMM: gate)
                    case .outputNegative(let pev, let warm, let tint, let out, _):
                        drawEnlargerSchematic(ctx: ctx, size: size, printEV: pev, warmth: warm, tint: tint, output: out)
                    case .outputSlide(let view, let ev, let warm, let tint, _):
                        drawSlideLightboxSchematic(ctx: ctx, size: size, slideView: view, ev: ev, warmth: warm, tint: tint)
                    case .finish(let draft, let scopes, _, let page, let bypass):
                        drawFinishOscilloscope(ctx: ctx, size: size, draft: draft, scopes: scopes, page: page, bypass: bypass)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom 4-column color-coded encoder readout strip
                oledTelemetryStrip
            }
        }
    }

    private var oledTopBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isBusy ? TEColors.orange : TEColors.green)
                .frame(width: 5, height: 5)
            Text(topBarTitle)
                .font(TEType.data(9.5, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(TEColors.oledInk)
            Spacer()
            Text(topBarRight)
                .font(TEType.data(9, weight: .medium))
                .foregroundStyle(TEColors.oledDim)
        }
        .padding(.horizontal, 11)
        .padding(.top, 7)
        .padding(.bottom, 3)
    }

    private var topBarTitle: String {
        switch mode {
        case .develop(_, _, _, _, let stock, _): return "EMULSION // \(stock.shortName)"
        case .outputNegative(_, _, _, let out, _): return "OPTICAL // \(out.title.uppercased())"
        case .outputSlide(let view, _, _, _, let stock): return "\(stock.shortName) // \(view == "lightbox" ? "D50 LIGHTBOX" : "LAB SCAN")"
        case .finish(_, _, _, let page, let bypass): return bypass ? "FINISH // BYPASS" : (page == 0 ? "FINISH // TONE SCOPE" : "FINISH // COLOR & DETAIL")
        }
    }

    private var topBarRight: String {
        switch mode {
        case .develop(_, _, _, _, let stock, let gate): return "\(stock.chemistry) · \(Int(gate))MM"
        case .outputNegative(_, _, _, let out, _): return out == .labScanM ? "STATUS M" : "3200K ENLARGER"
        case .outputSlide: return "E-6 / D50"
        case .finish(_, _, let clip, _, _): return String(format: "CLIP %.1f/%.1f%%", clip.output_low_pct, clip.output_high_pct)
        }
    }

    // Bottom 4-column telemetry pills color-matched 1:1 to the 4 physical encoders!
    private var oledTelemetryStrip: some View {
        let cells: [(Color, String, String)] = {
            switch mode {
            case .develop(let ev, let g, let h, let d, _, _):
                return [
                    (TEColors.orange, "EV", ArtFormat.signed(ev)),
                    (TEColors.blue, "GRN", ArtFormat.unsigned(g, unit: "×")),
                    (TEColors.green, "HAL", ArtFormat.unsigned(h, unit: "×")),
                    (TEColors.bone, "DIF", ArtFormat.unsigned(d, unit: "×"))
                ]
            case .outputNegative(let pev, let w, let t, let out, _):
                let tag: String = {
                    switch out {
                    case .endura: return "ENDR"
                    case .crystalArchive: return "CAII"
                    case .kodak2383: return "2383"
                    case .labScanM: return "SCNM"
                    }
                }()
                return [
                    (TEColors.orange, "PRT", ArtFormat.signed(pev)),
                    (TEColors.blue, "WRM", ArtFormat.signed(w)),
                    (TEColors.green, "TNT", ArtFormat.signed(t)),
                    (TEColors.bone, "OUT", tag)
                ]
            case .outputSlide(let view, let ev, let w, let t, _):
                return [
                    (TEColors.orange, "EV", ArtFormat.signed(ev)),
                    (TEColors.blue, "WRM", ArtFormat.signed(w)),
                    (TEColors.green, "TNT", ArtFormat.signed(t)),
                    (TEColors.bone, "VIEW", view == "lightbox" ? "LITE" : "SCAN")
                ]
            case .finish(let draft, _, _, let page, _):
                if page == 0 {
                    return [
                        (TEColors.orange, "EV", ArtFormat.signed(draft.exposure)),
                        (TEColors.blue, "CON", ArtFormat.signed(draft.contrast, places: 0)),
                        (TEColors.green, "SHD", ArtFormat.signed(draft.shadows, places: 0)),
                        (TEColors.bone, "HLT", ArtFormat.signed(draft.highlights, places: 0))
                    ]
                } else {
                    return [
                        (TEColors.orange, "WRM", ArtFormat.signed(draft.warmth, places: 0)),
                        (TEColors.blue, "TNT", ArtFormat.signed(draft.tint, places: 0)),
                        (TEColors.green, "SAT", "\(Int(draft.saturation))%"),
                        (TEColors.bone, "SHP", "\(Int(draft.sharpen_amount))")
                    ]
                }
            }
        }()

        return HStack(spacing: 0) {
            ForEach(0..<cells.count, id: \.self) { i in
                let c = cells[i]
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(c.0).frame(width: 3, height: 10)
                    Text(c.1).font(TEType.data(8.5, weight: .bold)).foregroundStyle(c.0)
                    Text(c.2).font(TEType.data(9.5, weight: .semibold)).foregroundStyle(TEColors.oledInk)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.035))
    }

    // MARK: - OLED Vector Renderers

    private func drawGrid(ctx: GraphicsContext, size: CGSize) {
        let cols = 12, rows = 4
        for c in 1..<cols {
            let x = size.width * CGFloat(c) / CGFloat(cols)
            ctx.fill(Path(CGRect(x: x, y: 4, width: 0.5, height: size.height - 8)), with: .color(TEColors.oledGrid))
        }
        for r in 1..<rows {
            let y = size.height * CGFloat(r) / CGFloat(rows)
            ctx.fill(Path(CGRect(x: 8, y: y, width: size.width - 16, height: 0.5)), with: .color(TEColors.oledGrid))
        }
    }

    /// MODE 1: Live 3-Layer H&D Characteristic Emulsion Curve + Grain / Halation / Diffusion Micro-Meters
    private func drawDevelopSchematic(
        ctx: GraphicsContext, size: CGSize,
        ev: Double, grain: Double, halation: Double, diffusion: Double,
        stock: ArtStock, gateMM: Double
    ) {
        let padL: CGFloat = 14
        let padY: CGFloat = 10
        let plotW = size.width * 0.58
        let plotH = size.height - padY * 2

        // Plot bounding ticks
        ctx.stroke(Path(CGRect(x: padL, y: padY, width: plotW, height: plotH)),
                   with: .color(Color.white.opacity(0.14)), lineWidth: 0.75)

        // Draw R / G / B characteristic H&D curves shifting with Film EV
        let isSlide = stock.material == "reversal"
        let shift = ev / 6.0 // normalized exposure shift
        let curves: [(Color, Double, Double)] = [
            (TEColors.blue, -0.045, 7.2),
            (TEColors.green, 0.0, 7.6),
            (TEColors.orange, 0.045, 8.0)
        ]

        for (color, chOffset, slope) in curves {
            var path = Path()
            let steps = 44
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let x = padL + CGFloat(t) * plotW
                let arg = slope * (t - 0.5 + chOffset - shift * 0.45)
                let sig = 1.0 / (1.0 + exp(-arg))
                let d = isSlide ? (1.0 - sig) : sig
                let y = padY + plotH - CGFloat(0.10 + d * 0.80) * plotH
                if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(path, with: .color(color.opacity(0.92)),
                       style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }

        // Operating exposure meter cursor line (Orange)
        let cursorNorm = min(0.94, max(0.06, 0.5 + ev / 6.2))
        let cx = padL + CGFloat(cursorNorm) * plotW
        ctx.fill(Path(CGRect(x: cx - 0.6, y: padY, width: 1.2, height: plotH)),
                 with: .color(TEColors.orange.opacity(0.75)))
        let midArg = 7.6 * (cursorNorm - 0.5 - shift * 0.45)
        let midSig = 1.0 / (1.0 + exp(-midArg))
        let cy = padY + plotH - CGFloat(0.10 + (isSlide ? (1.0 - midSig) : midSig) * 0.80) * plotH
        ctx.fill(Path(ellipseIn: CGRect(x: cx - 3.5, y: cy - 3.5, width: 7, height: 7)),
                 with: .color(TEColors.orange))
        ctx.stroke(Path(ellipseIn: CGRect(x: cx - 6, y: cy - 6, width: 12, height: 12)),
                   with: .color(TEColors.orange.opacity(0.45)), lineWidth: 1)

        // Right Side (38%): 3 Iconic TE Playful Optical Micro-Graphics (Grain · Halation · Diffusion)
        let rx0 = padL + plotW + 12
        let rw = size.width - rx0 - 12
        let cellH = (plotH - 8) / 3.0

        // 1. BLUE — Silver Halide Grain Crystal Field
        let gBox = CGRect(x: rx0, y: padY, width: rw, height: cellH)
        ctx.stroke(Path(roundedRect: gBox, cornerRadius: 4), with: .color(TEColors.blue.opacity(0.38)), lineWidth: 0.75)
        ctx.draw(Text("GRN").font(TEType.data(7, weight: .bold)).foregroundStyle(TEColors.blue.opacity(0.85)),
                 at: CGPoint(x: gBox.minX + 14, y: gBox.minY + 7))
        let grainCount = Int(6 + grain * 18)
        let gateScale = max(0.7, min(1.5, 36.0 / max(16.0, gateMM)))
        var seed: UInt32 = 9187
        for _ in 0..<grainCount {
            seed = seed &* 1664525 &+ 1013904223
            let ux = CGFloat(seed & 0xFFFF) / 65535.0
            seed = seed &* 1664525 &+ 1013904223
            let uy = CGFloat(seed & 0xFFFF) / 65535.0
            let gx = gBox.minX + 26 + ux * max(1, gBox.width - 32)
            let gy = gBox.minY + 4 + uy * max(1, gBox.height - 8)
            let r = CGFloat(0.8 + 0.75 * gateScale)
            ctx.fill(Path(ellipseIn: CGRect(x: gx - r, y: gy - r, width: r * 2, height: r * 2)),
                     with: .color(TEColors.blue.opacity(grain < 0.05 ? 0.15 : 0.92)))
        }

        // 2. GREEN — Concentric Optical Halation Bounce Ring
        let hBox = CGRect(x: rx0, y: padY + cellH + 4, width: rw, height: cellH)
        ctx.stroke(Path(roundedRect: hBox, cornerRadius: 4), with: .color(TEColors.green.opacity(0.38)), lineWidth: 0.75)
        ctx.draw(Text("HAL").font(TEType.data(7, weight: .bold)).foregroundStyle(TEColors.green.opacity(0.85)),
                 at: CGPoint(x: hBox.minX + 14, y: hBox.minY + 7))
        let hcx = hBox.midX + 6, hcy = hBox.midY
        let maxR = min(hBox.height * 0.44, 13) * CGFloat(0.28 + halation * 0.45)
        if halation > 0.04 {
            ctx.stroke(Path(ellipseIn: CGRect(x: hcx - maxR, y: hcy - maxR, width: maxR * 2, height: maxR * 2)),
                       with: .color(TEColors.orange.opacity(min(0.95, 0.3 + halation * 0.35))), lineWidth: 1.6)
            let midR = maxR * 0.62
            ctx.stroke(Path(ellipseIn: CGRect(x: hcx - midR, y: hcy - midR, width: midR * 2, height: midR * 2)),
                       with: .color(TEColors.green.opacity(0.75)), lineWidth: 1.0)
        }
        ctx.fill(Path(ellipseIn: CGRect(x: hcx - 2.4, y: hcy - 2.4, width: 4.8, height: 4.8)), with: .color(.white))

        // 3. BONE WHITE — Optical Diffusion / MTF Edge-Spread Curve
        let dBox = CGRect(x: rx0, y: padY + (cellH + 4) * 2, width: rw, height: cellH)
        ctx.stroke(Path(roundedRect: dBox, cornerRadius: 4), with: .color(TEColors.bone.opacity(0.32)), lineWidth: 0.75)
        ctx.draw(Text("MTF").font(TEType.data(7, weight: .bold)).foregroundStyle(TEColors.bone.opacity(0.80)),
                 at: CGPoint(x: dBox.minX + 14, y: dBox.minY + 7))
        var mtf = Path()
        let sigma = max(0.08, 0.08 + diffusion * 0.14)
        for i in 0...28 {
            let t = Double(i) / 28.0
            let u = (t - 0.5) / sigma
            let bell = exp(-0.5 * u * u)
            let dx = dBox.minX + 24 + CGFloat(t) * max(1, dBox.width - 30)
            let dy = dBox.maxY - 4 - CGFloat(bell) * max(1, dBox.height - 9)
            if i == 0 { mtf.move(to: CGPoint(x: dx, y: dy)) }
            else { mtf.addLine(to: CGPoint(x: dx, y: dy)) }
        }
        ctx.stroke(mtf, with: .color(TEColors.bone), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }

    /// MODE 2A: Playful OP-1 Color Enlarger / Densitometer Optical Path Schematic
    private func drawEnlargerSchematic(
        ctx: GraphicsContext, size: CGSize,
        printEV: Double, warmth: Double, tint: Double, output: NegativeOutputCode
    ) {
        let cx = size.width * 0.5
        let topY: CGFloat = 10
        let botY = size.height - 10

        // Enlarger lamp housing
        let head = CGRect(x: cx - 34, y: topY, width: 68, height: 18)
        ctx.stroke(Path(roundedRect: head, cornerRadius: 3), with: .color(TEColors.bone), lineWidth: 1.3)
        // Lamp filament dot glowing with Print EV
        let lampIntensity = min(1.0, max(0.25, 0.6 + printEV * 0.22))
        ctx.fill(Path(ellipseIn: CGRect(x: cx - 4, y: topY + 5, width: 8, height: 8)),
                 with: .color(TEColors.orange.opacity(lampIntensity)))

        // Projection light beam cone (widens slightly with exposure; shifts subtly with warmth/tint)
        let coneSpread = CGFloat(54 + printEV * 12)
        let beamShift = CGFloat(warmth * 26)
        var cone = Path()
        cone.move(to: CGPoint(x: cx - 16, y: topY + 18))
        cone.addLine(to: CGPoint(x: cx + 16, y: topY + 18))
        cone.addLine(to: CGPoint(x: cx + coneSpread + beamShift, y: botY - 12))
        cone.addLine(to: CGPoint(x: cx - coneSpread + beamShift, y: botY - 12))
        cone.closeSubpath()
        ctx.fill(cone, with: .color(TEColors.orange.opacity(0.14 + lampIntensity * 0.14)))
        ctx.stroke(cone, with: .color(TEColors.orange.opacity(0.72)), lineWidth: 1.0)

        // Dichroic Filter Stage (Blue Warmth + Green Tint discs flanking the beam)
        let filterY = topY + 34
        let blueX = cx - 64
        let greenX = cx + 64
        // Blue filter dial
        ctx.stroke(Path(ellipseIn: CGRect(x: blueX - 13, y: filterY - 13, width: 26, height: 26)),
                   with: .color(TEColors.blue), lineWidth: 1.4)
        let bAng = warmth * 2.2 - Double.pi / 2
        var bHand = Path()
        bHand.move(to: CGPoint(x: blueX, y: filterY))
        bHand.addLine(to: CGPoint(x: blueX + CGFloat(cos(bAng)) * 10, y: filterY + CGFloat(sin(bAng)) * 10))
        ctx.stroke(bHand, with: .color(TEColors.blue), lineWidth: 1.6)

        // Green tint dial
        ctx.stroke(Path(ellipseIn: CGRect(x: greenX - 13, y: filterY - 13, width: 26, height: 26)),
                   with: .color(TEColors.green), lineWidth: 1.4)
        let gAng = tint * 2.8 - Double.pi / 2
        var gHand = Path()
        gHand.move(to: CGPoint(x: greenX, y: filterY))
        gHand.addLine(to: CGPoint(x: greenX + CGFloat(cos(gAng)) * 10, y: filterY + CGFloat(sin(gAng)) * 10))
        ctx.stroke(gHand, with: .color(TEColors.green), lineWidth: 1.6)

        // 35mm Negative Gate carrier in middle of beam
        let gateY = topY + (botY - topY) * 0.54
        ctx.fill(Path(CGRect(x: cx - 44, y: gateY - 2, width: 88, height: 4)), with: .color(TEColors.bone))
        for p in stride(from: -36, through: 36, by: 12) {
            ctx.fill(Path(CGRect(x: cx + CGFloat(p) - 2, y: gateY - 1.2, width: 4, height: 2.4)),
                     with: .color(TEColors.oledVoid))
        }

        // Paper Easel / Status M Sensor plane at bottom (clean 14 pt badge)
        let easelW: CGFloat = 160
        let easelRect = CGRect(x: cx - easelW / 2, y: botY - 15, width: easelW, height: 14)
        ctx.fill(Path(roundedRect: easelRect, cornerRadius: 3), with: .color(TEColors.bone))
        let outBadge = Text(output.title.uppercased())
            .font(TEType.data(8.5, weight: .bold))
            .foregroundStyle(TEColors.oledVoid)
        ctx.draw(outBadge, at: CGPoint(x: cx, y: easelRect.midY))
    }

    /// MODE 2B: Slide D50 Lightbox / Lab Scan Schematic
    private func drawSlideLightboxSchematic(
        ctx: GraphicsContext, size: CGSize,
        slideView: String, ev: Double, warmth: Double, tint: Double
    ) {
        let cx = size.width * 0.5, cy = size.height * 0.5
        let mount = CGRect(x: cx - 54, y: cy - 30, width: 108, height: 60)
        let isLight = slideView == "lightbox"
        if isLight {
            ctx.fill(Path(roundedRect: mount.insetBy(dx: -8, dy: -6), cornerRadius: 8),
                     with: .color(TEColors.bone.opacity(0.14)))
        }
        ctx.stroke(Path(roundedRect: mount, cornerRadius: 5),
                   with: .color(isLight ? TEColors.bone : TEColors.blue), lineWidth: 1.8)
        let window = mount.insetBy(dx: 14, dy: 10)
        ctx.fill(Path(window), with: .color(isLight ? TEColors.orange.opacity(0.24) : TEColors.blue.opacity(0.20)))
        ctx.stroke(Path(window), with: .color(TEColors.oledInk.opacity(0.75)), lineWidth: 1)

        // Warmth / Tint color balance crosshair inside slide gate
        let tx = window.midX + CGFloat(warmth / 0.6) * (window.width * 0.35)
        let ty = window.midY - CGFloat(tint / 0.45) * (window.height * 0.35)
        ctx.fill(Path(ellipseIn: CGRect(x: tx - 3.5, y: ty - 3.5, width: 7, height: 7)), with: .color(TEColors.orange))
    }

    /// MODE 3: Real Metal RGB Histogram + Tone Curve TE Oscilloscope
    private func drawFinishOscilloscope(
        ctx: GraphicsContext, size: CGSize,
        draft: ScanFinish, scopes: ScanScopesData?, page: Int, bypass: Bool
    ) {
        let padX: CGFloat = 12, padY: CGFloat = 8
        let w = size.width - padX * 2
        let h = size.height - padY * 2

        let rHist = scopes?.histR ?? []
        let gHist = scopes?.histG ?? []
        let bHist = scopes?.histB ?? []
        let allBins = (rHist + gHist + bHist).sorted()
        let p96 = allBins.isEmpty ? 1.0 : max(0.001, allBins[Int(Double(allBins.count - 1) * 0.96)])

        let channels: [([Double], Color)] = [
            (bHist, TEColors.blue),
            (gHist, TEColors.green),
            (rHist, TEColors.orange)
        ]

        for (arr, color) in channels where arr.count > 2 {
            var line = Path()
            var fill = Path()
            for i in 0..<arr.count {
                let x = padX + w * CGFloat(i) / CGFloat(arr.count - 1)
                let scaled = min(1.0, pow(max(0.0, arr[i] / p96), 0.55))
                let y = padY + h - CGFloat(scaled) * h * 0.90
                if i == 0 {
                    line.move(to: CGPoint(x: x, y: y))
                    fill.move(to: CGPoint(x: x, y: padY + h))
                    fill.addLine(to: CGPoint(x: x, y: y))
                } else {
                    line.addLine(to: CGPoint(x: x, y: y))
                    fill.addLine(to: CGPoint(x: x, y: y))
                }
            }
            fill.addLine(to: CGPoint(x: padX + w, y: padY + h))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(color.opacity(bypass ? 0.06 : 0.16)))
            ctx.stroke(line, with: .color(color.opacity(bypass ? 0.35 : 0.92)),
                       style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }

        // Overlay crisp Bone White Tone Curve
        var curve = Path()
        for i in 0...32 {
            let xNorm = Double(i) / 32.0
            let evGain = pow(2.0, draft.exposure * 0.42)
            var y = min(1.0, max(0.0, xNorm * evGain))
            let c = draft.contrast / 100.0
            let s = y - 0.5
            y = min(1.0, max(0.0, y + c * s * (1.0 - 4.0 * s * s) * 0.62))
            y = min(1.0, max(0.0, y + (draft.shadows / 260.0) * pow(1.0 - xNorm, 2.2)
                                      + (draft.highlights / 260.0) * pow(xNorm, 2.2)))
            let px = padX + CGFloat(xNorm) * w
            let py = padY + CGFloat(1.0 - y) * h
            if i == 0 { curve.move(to: CGPoint(x: px, y: py)) }
            else { curve.addLine(to: CGPoint(x: px, y: py)) }
        }
        ctx.stroke(curve, with: .color(TEColors.bone.opacity(bypass ? 0.35 : 0.95)),
                   style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }
}
