import SwiftUI

// MARK: - Landscape Asymmetric 384pt Optical Instrument Rail (v3)

struct OpticalInstrumentRail: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.opticalLightTable) private var lightTable
    let session: Session
    let layout: Layout
    let compareOutputs: () -> Void

    @State private var precise: Control?
    @State private var films = false
    @State private var editingStock = false
    @State private var lab = false
    @State private var scrubbing = false
    @State private var reticleDragOrigin: Double?
    @State private var pendingColor: (warmth: Double, tint: Double)?

    private var diverged: Bool {
        library.editorRoll.map { !$0.follows(session) } == true
    }

    private var stockDetail: String {
        let review = session.edit.virtual == nil && session.stock.isUnderReview ? "  Under review" : ""
        let lens = !session.stock.isDigital ? session.edit.lens.map { "  " + $0.rawValue } ?? "" : ""
        let gate = session.edit.oneLight == true ? "  One-light" : ""
        let output = session.stock.slide && session.editingStage == .develop ? "  " + session.edit.slideViewName : ""
        let scanTag = session.edit.activeScan != nil ? "  Finish" : ""
        if let roll = library.editorRoll {
            return (roll.follows(session) ? "Following roll" : "This frame only") + review + lens + gate + output + scanTag
        }
        if session.stock.id == "neutral" { return "sRGB" + gate }
        if session.stock.id == "natural" { return "Natural 2D" + gate }
        return session.stock.family + String(format: "  /  %.0f mm", session.edit.finish.gate_mm) + review + lens + gate + output + scanTag
    }

    private var activeValue: Double { session.audition ?? session.current }

    private var cell01Title: String {
        if session.editingStage == .output && session.stock.slide {
            return "01 / SLIDE VIEWING"
        }
        if session.calibratingFilm {
            return "01 / FILM CALIBRATION"
        }
        if session.editingStage == .output {
            return "01 / " + session.title(for: session.axis).uppercased()
        }
        return "01 / FILM EXPOSURE"
    }

    private var cell01Range: String {
        if session.editingStage == .output && session.stock.slide {
            return session.edit.lightbox ? "D50 LAMP" : "CLEAR BASE"
        }
        let dom = session.axis.domain(at: activeValue)
        return "\(session.axis.shortLabel(dom.lowerBound)) … \(session.axis.shortLabel(dom.upperBound, unit: true))"
    }

    private var reticleMode: OpticalReticleMode {
        let live = session.live
        if (session.editingStage == .output && session.stock.paper) || session.calibratingFilm {
            let w = pendingColor?.warmth ?? live.offset(.warmth)
            let t = pendingColor?.tint ?? live.offset(.tint)
            return .colorHead(
                warmth: w,
                tint: t,
                value: activeValue,
                domain: session.axis.domain(at: activeValue)
            )
        }
        if session.editingStage == .output && session.stock.slide {
            let ev = live.offset(.exposure)
            return .sensitometer(ev: ev, domain: Control.exposure.domain(at: ev), slide: true)
        }
        return .sensitometer(
            ev: activeValue,
            domain: session.axis.domain(at: activeValue),
            slide: session.stock.slide
        )
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        ViewThatFits(in: .vertical) {
            railStack(p)
            ScrollView(.vertical, showsIndicators: false) {
                railStack(p)
            }
        }
        .frame(width: layout.railWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(p.rail)
        .popover(item: $precise) { axis in
            Precision(session: session, axis: axis)
                .environment(\.opticalLightTable, lightTable)
        }
        .popover(isPresented: $films) {
            FilmPanel(session: session, sideBySide: true, openLab: { editingStock = true })
                .environment(\.opticalLightTable, lightTable)
        }
        .fullScreenCover(isPresented: $editingStock) {
            PadStockLab(session: session)
                .environment(\.opticalLightTable, lightTable)
        }
        .popover(isPresented: $lab) {
            LabPanel(session: session)
                .environment(\.opticalLightTable, lightTable)
        }
        .onDisappear {
            scrubbing = false
            reticleDragOrigin = nil
            pendingColor = nil
            session.preview(nil)
        }
    }

    private func railStack(_ p: OpticalPalette) -> some View {
        VStack(spacing: 0) {
            cell01(p)
            OpticalHairline()
            cell02(p)
            OpticalHairline()
            cell03(p)
            OpticalHairline()
            cell04(p)
            Spacer(minLength: 0)
        }
    }

    // MARK: Cell 01 — Monumental Readout, Stage Axis Pills & Live Optical Reticle

    private func cell01(_ p: OpticalPalette) -> some View {
        let compactHeight = layout.size.height < 780
        let reticleSize: CGFloat = compactHeight ? 108 : 122
        return VStack(alignment: .leading, spacing: compactHeight ? 8 : 11) {
            OpticalSectionHeader(title: cell01Title, detail: cell01Range)

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: compactHeight ? 7 : 10) {
                    if session.stageControls.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.edit.lightbox ? "D50" : "BASE")
                                .font(.system(size: compactHeight ? 34 : 40, weight: .light).monospacedDigit())
                                .tracking(-1.4)
                                .foregroundStyle(p.ink)
                            Text(session.edit.lightbox ? "TRANSPARENCY · LIGHTBOX" : "NORMALIZED · LAB SCAN")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .tracking(0.9)
                                .foregroundStyle(p.inkSecondary)
                        }
                    } else {
                        Button {
                            precise = session.axis
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(session.axis.label(activeValue, unit: false))
                                    .font(.system(size: compactHeight ? 34 : 40, weight: .light).monospacedDigit())
                                    .tracking(-1.6)
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1).minimumScaleFactor(0.72)
                                Text(session.axis.ev ? "EV" : "CC")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .tracking(1.0)
                                    .foregroundStyle(p.inkSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityHidden(true)

                        // Axis pills & calibration back button
                        VStack(alignment: .leading, spacing: 6) {
                            if session.calibratingFilm {
                                Button { session.activate(.exposure) } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "chevron.left").font(.system(size: 9.5, weight: .semibold))
                                        Text("FILM EXPOSURE")
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .tracking(0.8)
                                    }
                                    .foregroundStyle(p.inkSecondary)
                                    .frame(minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("back-to-exposure")
                                .accessibilityHint("Return to the exposure scale and keep the film calibration")
                            }

                            HStack(spacing: 5) {
                                ForEach(session.stageControls) { c in
                                    railAxisPill(c, palette: p)
                                }
                            }

                            if session.stageControls.count == 1 {
                                if session.stock.slide {
                                    Button { session.openFilmCalibration() } label: {
                                        HStack(spacing: 5) {
                                            if session.hasFilmCalibration {
                                                Circle().fill(p.coral).frame(width: 5, height: 5)
                                            }
                                            Text("CALIBRATION")
                                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                                .tracking(0.9)
                                            Image(systemName: "chevron.right").font(.system(size: 9))
                                        }
                                        .foregroundStyle(p.inkSecondary)
                                        .frame(minHeight: 28, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .accessibilityIdentifier("film-calibration")
                                    .accessibilityLabel("Advanced Film Calibration")
                                    .accessibilityValue(session.hasFilmCalibration ? "Adjusted" : "Default")
                                    .accessibilityHint("Adjust the slide film’s warmth and tint")
                                } else if session.stock.paper {
                                    Button { session.selectStage(.output) } label: {
                                        HStack(spacing: 5) {
                                            Text("OUTPUT · \((NegativeOutputCode(rawValue: session.edit.scanOutputID)?.title ?? "Endura").uppercased())")
                                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                                .tracking(0.8)
                                                .lineLimit(1).minimumScaleFactor(0.8)
                                            Image(systemName: "chevron.right").font(.system(size: 9))
                                        }
                                        .foregroundStyle(p.inkSecondary)
                                        .frame(minHeight: 28, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .accessibilityIdentifier("current-output")
                                    .accessibilityHint("Choose an output and change its balance")
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                OpticalReticleView(
                    mode: reticleMode,
                    size: reticleSize,
                    onValueDelta: { delta in
                        guard !session.stageControls.isEmpty else { return }
                        let base = reticleDragOrigin ?? session.current
                        if reticleDragOrigin == nil { reticleDragOrigin = base }
                        let next = session.axis.bounded(base + delta * session.axis.limit * 0.55, from: session.current)
                        reticleDragOrigin = next
                        session.preview(next)
                    },
                    onColorDrag: { warmth, tint in
                        let w = Control.warmth.bounded(warmth, from: session.edit.offset(.warmth))
                        let t = Control.tint.bounded(tint, from: session.edit.offset(.tint))
                        pendingColor = (w, t)
                        if session.axis == .warmth { session.preview(w) }
                        else if session.axis == .tint { session.preview(t) }
                    },
                    onCommit: {
                        if let color = pendingColor {
                            pendingColor = nil
                            session.preview(nil)
                            session.update(historyLabel: "Color balance", coalesceKey: "develop:colorhead") {
                                $0.manual[.warmth] = color.warmth
                                $0.manual[.tint] = color.tint
                            }
                        } else if reticleDragOrigin != nil {
                            reticleDragOrigin = nil
                            session.apply()
                        }
                    }
                )
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, compactHeight ? 11 : 14)
    }

    private func railAxisPill(_ c: Control, palette p: OpticalPalette) -> some View {
        let active = c == session.axis
        let single = session.stageControls.count == 1
        let shortName: String = {
            switch c {
            case .exposure: return "Film EV"
            case .paper:
                switch session.edit.scanOutputID {
                case "kodak_2383": return "Printer"
                case "lab_scan_m", "drum_scan": return "Scan"
                default: return "Print EV"
                }
            case .warmth: return "Warmth"
            case .tint: return "Tint"
            }
        }()
        let valText = c.label(session.live.offset(c), unit: c.ev && single)
        let fullA11yLabel = "\(session.title(for: c)) \(c.label(session.live.offset(c), unit: c.ev))"
            + (session.edit.pins.contains(c) ? ", locked" : "")
            + (c == .exposure && session.frame.raw && session.edit.autoExposure == true ? ", Auto" : "")

        return Button {
            if active { precise = c } else { session.activate(c) }
        } label: {
            HStack(spacing: 4) {
                if session.edit.pins.contains(c) {
                    Image(systemName: "lock.fill").font(.system(size: 8.5))
                }
                Text(single ? "\(shortName)  \(valText)" : shortName)
                    .font(.system(size: 10, weight: active ? .semibold : .medium, design: .monospaced).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.78)
                if c == .exposure && session.frame.raw && session.edit.autoExposure == true {
                    Text("AUTO").font(.system(size: 8, weight: .bold, design: .monospaced))
                }
            }
            .foregroundStyle(active ? p.invInk : p.inkSecondary)
            .padding(.horizontal, single ? 10 : 8)
            .frame(height: 30)
            .background(active ? p.invBg : p.elevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(active ? p.invBg : p.line, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(c.id)
        .accessibilityLabel(fullA11yLabel)
        .accessibilityHint(active && c == .exposure && session.frame.raw
            ? "Set the offset, RAW exposure or Auto exposure" : active ? "Enter a precise value" : "Select this scale")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: Cell 02 — Etched Vernier Tape + Range Bar (+ Output Bar in Negative Output)

    private func cell02(_ p: OpticalPalette) -> some View {
        let compactHeight = layout.size.height < 780
        return VStack(spacing: compactHeight ? 6 : 8) {
            if session.editingStage == .output && session.stock.paper {
                outputSelectorBlock(p)
                    .padding(.horizontal, 18)
            } else if session.editingStage == .output && session.stock.isBW {
                bwOutputBlock(p)
                    .padding(.horizontal, 18)
            }

            if !session.stageControls.isEmpty {
                let axis = session.axis
                let active = activeValue
                let domain = axis.domain(at: active)
                let choices = session.choices
                let canDec = abs(axis.bounded(session.current - axis.step, from: session.current) - session.current) >= 0.00001
                let canInc = abs(axis.bounded(session.current + axis.step, from: session.current) - session.current) >= 0.00001
                let window = (choices.first ?? domain.lowerBound)...(choices.last ?? domain.upperBound)

                VernierTape(
                    value: active,
                    domain: domain,
                    step: axis.step,
                    subdivisions: 10,
                    precision: 0.01,
                    compact: true,
                    height: compactHeight ? 40 : 44,
                    canDecrement: canDec,
                    canIncrement: canInc,
                    decrementLabel: "Decrease " + session.title(for: axis),
                    incrementLabel: "Increase " + session.title(for: axis),
                    accessibilityLabel: session.title(for: axis) + " ruler",
                    accessibilityValue: axis.label(active, unit: true),
                    accessibilityId: "ruler",
                    label: { axis.shortLabel($0) },
                    onBegin: { scrubbing = true },
                    onChange: { session.preview($0) },
                    onCommit: { final in
                        let outside = final < choices[0] - 1e-8 || final > choices[4] + 1e-8
                        session.preview(final)
                        session.apply(recenter: outside)
                        scrubbing = false
                    },
                    onStep: { dir in session.nudge(Double(dir) * axis.step) },
                    onAdjust: { dir in session.nudge(Double(dir) * 0.01) }
                )
                .padding(.horizontal, 4)

                VernierRangeBar(
                    value: active,
                    domain: domain,
                    window: window,
                    leftLabel: axis.shortLabel(domain.lowerBound, unit: false),
                    rightLabel: axis.shortLabel(domain.upperBound, unit: true),
                    compact: true
                )
                .padding(.horizontal, 16)
            } else if session.editingStage == .output && session.stock.slide {
                VStack(alignment: .leading, spacing: 8) {
                    OpticalSectionHeader(title: "02 / TRANSPARENCY VIEW", detail: "E-6 POSITIVE")
                    HStack(spacing: 0) {
                        slideSegment("LIGHTBOX · D50", lightbox: true, palette: p)
                        OpticalHairline(vertical: true).frame(height: 30)
                        slideSegment("LAB SCAN", lightbox: false, palette: p)
                    }
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    Text(session.edit.lightbox
                         ? "Viewed over calibrated D50 illumination. Clear film base retains its optical cast."
                         : "Clear film base balanced to white. Ready for digital Finish refinements.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
            }
        }
        .padding(.vertical, compactHeight ? 8 : 11)
    }

    private func slideSegment(_ title: String, lightbox: Bool, palette p: OpticalPalette) -> some View {
        let selected = session.edit.lightbox == lightbox
        return Button { session.chooseSlideView(lightbox: lightbox) } label: {
            Text(title)
                .font(.system(size: 9.5, weight: selected ? .semibold : .medium, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(selected ? p.invInk : p.inkSecondary)
                .frame(maxWidth: .infinity).frame(height: 32)
                .background(selected ? p.invBg : Color.clear)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(lightbox ? "rail-slide-lightbox" : "rail-slide-labscan")
        .accessibilityLabel(lightbox ? "Switch to D50 Lightbox" : "Switch to Lab Scan")
    }

    private func outputSelectorBlock(_ p: OpticalPalette) -> some View {
        let selection = NegativeOutputCode(rawValue: session.edit.scanOutputID) ?? .endura
        let shortNames: [NegativeOutputCode: String] = [
            .endura: "Endura",
            .crystalArchive: "CA II",
            .kodak2383: "2383",
            .labScanM: "Scan M",
            .drumScan: "Drum",
        ]
        return VStack(spacing: 7) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Output", selection: Binding(get: { selection }, set: { session.chooseOutput($0) })) {
                        ForEach(NegativeOutputCode.allCases) { code in
                            Text(code.title).tag(code)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button(action: compareOutputs) {
                        Label("Compare 5", systemImage: "square.grid.2x2")
                    }
                    .accessibilityIdentifier("output-compare")
                } label: {
                    HStack(spacing: 6) {
                        Text("02 / OUTPUT")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .tracking(1.0)
                            .foregroundStyle(p.inkSecondary)
                        Text(selection.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5))
                            .foregroundStyle(p.inkSecondary)
                    }
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("output-menu")
                .accessibilityHint("Choose or compare outputs. Change the film in Develop.")

                Spacer(minLength: 4)

                Button(action: compareOutputs) {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.2x2").font(.system(size: 10))
                        Text("4×").font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(p.ink)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(p.elevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                }
                .accessibilityIdentifier("output-compare-rail")
                .accessibilityLabel("Compare five outputs")
            }

            // Crisp 4-segment Endura | CA II | 2383 | Scan M bar
            HStack(spacing: 0) {
                ForEach(Array(NegativeOutputCode.allCases.enumerated()), id: \.element) { idx, code in
                    if idx > 0 {
                        OpticalHairline(vertical: true).frame(height: 28)
                    }
                    let active = selection == code
                    Button { session.chooseOutput(code) } label: {
                        Text((shortNames[code] ?? code.title).uppercased())
                            .font(.system(size: 9, weight: active ? .semibold : .medium, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(active ? p.invInk : p.inkSecondary)
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(active ? p.invBg : Color.clear)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("quick-output-\(code.rawValue)")
                    .accessibilityLabel("Select output \(code.title)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .background(p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    private func bwOutputBlock(_ p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                OpticalSectionHeader(
                    title: "02 / BARYTA FIBER PAPER",
                    detail: session.edit.isBWSplitGrade ? "SPLIT G0+G5" : String(format: "GRADE %.1f", session.edit.effectiveBWGrade)
                )
                Button {
                    session.update {
                        if $0.isBWSplitGrade {
                            $0.bwSplitSoft = nil
                            $0.bwSplitHard = nil
                        } else {
                            $0.bwSplitSoft = 0.0
                            $0.bwSplitHard = 0.0
                        }
                    }
                } label: {
                    Text(session.edit.isBWSplitGrade ? "SPLIT G0+G5" : "SPLIT")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .tracking(0.6)
                        .foregroundStyle(session.edit.isBWSplitGrade ? p.signal : p.inkSecondary)
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(session.edit.isBWSplitGrade ? p.signal : p.line, lineWidth: 0.8))
                }
            }
            HStack(spacing: 0) {
                ForEach(Array(BWPaperTone.allCases.enumerated()), id: \.element) { idx, tone in
                    if idx > 0 { OpticalHairline(vertical: true).frame(height: 30) }
                    let active = (session.edit.bwTone ?? .neutralFB) == tone
                    Button {
                        session.update { $0.bwTone = tone == .neutralFB ? nil : tone }
                    } label: {
                        Text(tone.shortTitle.uppercased())
                            .font(.system(size: 9.5, weight: active ? .semibold : .medium, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(active ? p.invInk : p.inkSecondary)
                            .frame(maxWidth: .infinity).frame(height: 30)
                            .background(active ? p.invBg : Color.clear)
                            .contentShape(Rectangle())
                    }
                }
            }
            .background(p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            if session.edit.isBWSplitGrade {
                let sSoft = session.edit.bwSplitSoft ?? 0.0
                let sHard = session.edit.bwSplitHard ?? 0.0
                VStack(spacing: -4) {
                    HStack {
                        Text("Soft G0 (Highlights)").font(.caption).foregroundStyle(p.ink)
                        Spacer()
                        Text(String(format: "%+.2f EV", sSoft))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(abs(sSoft) > 0.01 ? p.signal : p.inkSecondary)
                    }
                    CalibratedScale(value: sSoft, range: -2...2, defaultValue: 0, step: 0.05, majorCount: 4, minorPerMajor: 5, height: 34, focused: abs(sSoft) > 0.01,
                                    onPreview: { v in session.update { $0.bwSplitSoft = v; if $0.bwSplitHard == nil { $0.bwSplitHard = 0 } } },
                                    onCommit: {}, onCancel: {})
                }
                VStack(spacing: -4) {
                    HStack {
                        Text("Hard G5 (Shadows)").font(.caption).foregroundStyle(p.ink)
                        Spacer()
                        Text(String(format: "%+.2f EV", sHard))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(abs(sHard) > 0.01 ? p.signal : p.inkSecondary)
                    }
                    CalibratedScale(value: sHard, range: -2...2, defaultValue: 0, step: 0.05, majorCount: 4, minorPerMajor: 5, height: 34, focused: abs(sHard) > 0.01,
                                    onPreview: { v in session.update { $0.bwSplitHard = v; if $0.bwSplitSoft == nil { $0.bwSplitSoft = 0 } } },
                                    onCommit: {}, onCancel: {})
                }
            } else {
                let g = session.edit.effectiveBWGrade
                VStack(spacing: -4) {
                    HStack {
                        Text("Multigrade Contrast").font(.caption).foregroundStyle(p.ink)
                        Spacer()
                        Text(String(format: "G%.1f", g))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(abs(g - 2.0) > 0.05 ? p.signal : p.inkSecondary)
                    }
                    CalibratedScale(value: g, range: 0...5, defaultValue: 2.0, step: 0.1, majorCount: 5, minorPerMajor: 5, height: 34, focused: abs(g - 2.0) > 0.05,
                                    onPreview: { v in let r = (v * 10).rounded() / 10; session.update { $0.bwGrade = abs(r - 2.0) < 0.01 ? nil : r } },
                                    onCommit: {}, onCancel: {})
                }
            }
        }
    }

    // MARK: Cell 03 — Archival Rebate, Format Gates, 81λ Spectral Sensitivity & Optical Filter Bay

    private func cell03(_ p: OpticalPalette) -> some View {
        let compactHeight = layout.size.height < 780
        let meta = ArchivalRebateBadge.parseMetadata(stockID: session.stock.id, family: session.stock.family)
        let gates = FilmOptions.gates
        return VStack(alignment: .leading, spacing: compactHeight ? 8 : 11) {
            OpticalSectionHeader(
                title: "03 / FILM & OPTICS",
                detail: diverged ? "FRAME OVERRIDE" : session.stock.family.uppercased()
            )

            HStack(alignment: .center, spacing: 11) {
                ArchivalRebateBadge(
                    chemistry: meta.chem,
                    balance: meta.bal,
                    speed: meta.speed,
                    diverged: diverged
                )

                VStack(alignment: .leading, spacing: 7) {
                    Button { films = true } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(session.filmName)
                                    .font(.system(size: 16.5, weight: .semibold))
                                    .tracking(-0.35)
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1).minimumScaleFactor(0.78)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(p.inkSecondary)
                                Spacer(minLength: 0)
                            }
                            Text(stockDetail)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(diverged ? p.coral : p.inkSecondary)
                                .lineLimit(1).minimumScaleFactor(0.78)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("stocks")
                    .accessibilityLabel("\(session.filmName), \(stockDetail)")
                    .accessibilityHint("Opens film stock and settings")

                    if !session.stock.isDigital {
                        HStack(spacing: 4) {
                            ForEach(gates, id: \.self) { mm in
                                let active = Double(mm) == session.edit.finish.gate_mm
                                Button {
                                    session.update { $0.finish.gate_mm = Double(mm) }
                                } label: {
                                    Text("\(mm)mm")
                                        .font(.system(size: 9, weight: active ? .semibold : .medium, design: .monospaced))
                                        .foregroundStyle(active ? p.invInk : p.inkSecondary)
                                        .frame(maxWidth: .infinity).frame(height: 24)
                                        .background(active ? p.invBg : p.surface,
                                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .strokeBorder(active ? p.invBg : p.line, lineWidth: 0.7)
                                        )
                                        .contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("rail-gate-\(mm)")
                                .accessibilityLabel("Format \(mm) mm")
                                .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }
                    }
                }
            }

            if !session.stock.isDigital {
                SpectralSensitivityCard(
                    stockID: session.stock.id,
                    mountedFilter: session.edit.lens,
                    mountedBWFilter: session.edit.activeBWFilter,
                    chartHeight: compactHeight ? 42 : 50
                )

                if session.stock.isBW {
                    BWWrattenBayInline(
                        mounted: Binding(
                            get: { session.edit.bwFilter },
                            set: { flt in session.update { $0.bwFilter = flt } }
                        ),
                        stockID: session.stock.id
                    )
                } else {
                    OpticalFilterBayInline(
                        mounted: Binding(
                            get: { session.edit.lens },
                            set: { lens in session.update { $0.lens = lens } }
                        ),
                        stockID: session.stock.id
                    ) {
                        let port = Viewport(size: .zero, aspect: session.aspect)
                        session.printView(crop: port.crop(point: session.point, tileAspect: 1))
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, compactHeight ? 10 : 13)
    }

    // MARK: Cell 04 — Precision Monochrome Meter Switch & 3-Column Optical Ledger

    private func cell04(_ p: OpticalPalette) -> some View {
        let compactHeight = layout.size.height < 780
        let axis = session.axis
        let values = session.live
        let meterCaption: String = {
            if !session.edit.assisted { return "Manual only" }
            let src = session.edit.subject != nil ? "Spot" : (session.stock.decision?.source == "face" ? "Faces" : "Frame")
            return "\(session.edit.intent.title) · \(src)"
        }()
        return VStack(alignment: .leading, spacing: compactHeight ? 7 : 10) {
            HStack(spacing: 10) {
                Button { lab = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("04 / LAB TECH")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .tracking(1.0)
                                .foregroundStyle(p.inkSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(p.inkTertiary)
                        }
                        Text(meterCaption)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("lab")
                .accessibilityLabel("Lab Tech")
                .accessibilityValue(session.edit.assisted ? "On" : "Off")

                OpticalMeterSwitch(isOn: session.edit.assisted) {
                    session.update { $0.assisted.toggle() }
                }
                .accessibilityLabel("Toggle Lab Tech")
                .accessibilityValue(session.edit.assisted ? "On" : "Off")
            }

            if !session.stageControls.isEmpty {
                Button { lab = true } label: {
                    OpticalLedger(items: [
                        OpticalLedgerItem(label: "MANUAL", value: axis.label(values.offset(axis))),
                        OpticalLedgerItem(label: "LAB", value: axis.label(values.contribution(axis, session.stock))),
                        OpticalLedgerItem(label: "TOTAL", value: axis.label(values.total(axis, session.stock), unit: true), tint: p.coral),
                    ])
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, compactHeight ? 10 : 13)
    }
}

// MARK: - Responsive Portrait / Split-View Touch Deck (Optical Instrument v3 Refined)

struct Deck: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.opticalLightTable) private var lightTable
    var showFrames: () -> Void
    let compareOutputs: () -> Void
    @State private var grouping: GroupRequest?
    let session: Session
    let layout: Layout
    @Binding var zoom: Zoom
    let viewport: CGSize
    @State private var films = false
    @State private var editingStock = false
    @State private var lab = false
    @State private var showingBayonet = false
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduce

    @ViewBuilder private var center: some View {
        if session.editingStage == .output && session.stock.slide {
            let size = layout.slideProofSize
            let port = Viewport(size: size, aspect: session.aspect)
            let fill = max(size.width / port.fitted.width, size.height / port.fitted.height)
            let crop = port.detailCrop(session.point, size: size, power: fill)
            HStack(spacing: 3) {
                slideTile(lightbox: true, crop: crop)
                slideTile(lightbox: false, crop: crop)
            }
        } else {
            VisualScale(session: session, layout: layout)
        }
    }

    private func slideTile(lightbox: Bool, crop: CGRect) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let title = lightbox ? "Lightbox" : "Lab Scan"
        let selected = session.edit.lightbox == lightbox
        let size = layout.slideProofSize
        let trial = session.slidePreview(lightbox: lightbox)
        return Button { session.chooseSlideView(lightbox: lightbox) } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: layout.compact ? 13 : layout.type, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? p.ink : p.inkSecondary)
                    .frame(height: layout.scaleTitleHeight)
                PrintView(frame: session.frame, edit: trial, crop: crop, secondary: true)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay { if selected { ProofOutline() } }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(lightbox ? "output-lightbox" : "output-lab_scan")
        .accessibilityLabel(title)
        .accessibilityHint(lightbox ? "View the transparency on a D50 lamp" : "Use clear film as white")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(spacing: 4) {
            center
            OpticalHairline()
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    stock
                    if !layout.compact && !session.stock.isDigital && !(session.editingStage == .output && session.stock.paper) {
                        compactFilterPill(p)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !layout.compact { inspection.padding(.trailing, 12) }
                OpticalHairline(vertical: true).frame(height: 52)
                readout(p).frame(width: layout.compact ? layout.width * 0.48 : min(370, layout.width * 0.46))
            }
            .frame(height: layout.compact ? 84 : 82)
        }
        .padding(.horizontal, layout.margin)
        .background(p.rail)
    }

    private func compactFilterPill(_ p: OpticalPalette) -> some View {
        let mounted = session.edit.lens
        let bwMounted = session.edit.activeBWFilter
        let label = session.stock.isBW ? (bwMounted?.shortTitle ?? "WRATTEN") : (mounted?.rawValue ?? "GLASS")
        let isActive = session.stock.isBW ? (bwMounted != nil) : (mounted != nil)
        return Button { showingBayonet = true } label: {
            HStack(spacing: 5) {
                if !session.stock.isBW, let mounted {
                    FilterRing(lens: mounted, seated: false)
                        .frame(width: 18, height: 18)
                } else {
                    Circle()
                        .strokeBorder(isActive ? p.signal : p.lineStrong, lineWidth: 1.5)
                        .frame(width: 14, height: 14)
                }
                Text(label)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isActive ? p.ink : p.inkSecondary)
            }
            .padding(.horizontal, 8).frame(height: 30)
            .background(p.surface, in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(isActive ? p.lineStrong : p.line, lineWidth: 0.8))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("portrait-filter-pill")
        .accessibilityLabel(isActive ? "Mounted filter \(label)" : "Optical glass filters")
        .popover(isPresented: $showingBayonet) {
            let pop = OpticalPalette(lightTable: lightTable)
            VStack(alignment: .leading, spacing: 12) {
                if session.stock.isBW {
                    OpticalSectionHeader(title: "WRATTEN CONTRAST MOUNT", detail: bwMounted?.title.uppercased() ?? "CLEAR")
                    BWWrattenBayInline(
                        mounted: Binding(get: { session.edit.bwFilter }, set: { flt in session.update { $0.bwFilter = flt } }),
                        stockID: session.stock.id
                    )
                    .frame(width: 344)
                } else {
                    OpticalSectionHeader(title: "OPTICAL BAYONET MOUNT", detail: mounted?.rawValue ?? "CLEAR")
                    SpectralFilters(
                        mounted: Binding(get: { session.edit.lens }, set: { lens in session.update { $0.lens = lens } }),
                        stockID: session.stock.id
                    ) {
                        let port = Viewport(size: .zero, aspect: session.aspect)
                        session.printView(crop: port.crop(point: session.point, tileAspect: 1))
                    }
                    .foregroundStyle(.white)
                    .padding(lightTable ? 10 : 0)
                    .background(lightTable ? pop.reticleWell : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(lightTable ? pop.lineStrong : Color.clear, lineWidth: 0.8)
                    )
                    .frame(width: 344)
                }
            }
            .padding(18)
            .background(pop.rail)
            .foregroundStyle(pop.ink)
            .environment(\.opticalLightTable, lightTable)
            .preferredColorScheme(lightTable ? .light : .dark)
        }
    }

    private var stockDetail: String {
        let review = session.edit.virtual == nil && session.stock.isUnderReview ? "  Under review" : ""
        let lens = !session.stock.isDigital ? session.edit.lens.map { "  " + $0.rawValue } ?? "" : ""
        let gate = session.edit.oneLight == true ? "  One-light" : ""
        let output = session.stock.slide && session.editingStage == .develop ? "  " + session.edit.slideViewName : ""
        let scanTag = session.edit.activeScan != nil ? "  Finish" : ""
        if let roll = library.editorRoll {
            return (roll.follows(session) ? "Following roll" : "This frame only") + review + lens + gate + output + scanTag
        }
        if session.stock.id == "neutral" { return "sRGB" + gate }
        if session.stock.id == "natural" { return "Natural 2D" + gate }
        return session.stock.family + String(format: "  /  %.0f mm", session.edit.finish.gate_mm) + review + lens + gate + output + scanTag
    }

    private func stockLabel(title: String, detail: String) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let diverged = library.editorRoll.map { !$0.follows(session) } == true
        return HStack(spacing: 10) {
            StockRule(diverged: diverged).frame(height: layout.compact ? 42 : 50)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: layout.compact ? 16 : 19, weight: .semibold))
                        .tracking(-0.45)
                        .foregroundStyle(p.ink)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                }
                Text(detail)
                    .font(.system(size: layout.compact ? 10.5 : 12, design: .monospaced))
                    .foregroundStyle(diverged ? p.coral : p.inkSecondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.68)
        .padding(.trailing, 8).frame(minHeight: 56).contentShape(Rectangle())
    }

    @ViewBuilder private var stock: some View {
        if session.editingStage == .output && session.stock.paper {
            outputMenu
        } else {
            filmPicker
        }
    }

    private var outputMenu: some View {
        let selection = NegativeOutputCode(rawValue: session.edit.scanOutputID) ?? .endura
        return Menu {
            Picker("Output", selection: Binding(get: { selection }, set: { session.chooseOutput($0) })) {
                ForEach(NegativeOutputCode.allCases) { code in
                    Text(code.title).tag(code)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button(action: compareOutputs) {
                Label("Compare 4", systemImage: "square.grid.2x2")
            }
            .accessibilityIdentifier("output-compare")
        } label: {
            stockLabel(title: selection.title, detail: session.filmName)
        }
        .accessibilityIdentifier("output-menu")
        .accessibilityHint("Choose or compare outputs. Change the film in Develop.")
    }

    private var filmPicker: some View {
        Button { films = true } label: {
            stockLabel(title: session.filmName, detail: stockDetail)
        }
        .accessibilityIdentifier("stocks")
        .accessibilityHint("Opens film stock and settings")
        .popover(isPresented: $films) {
            FilmPanel(session: session, sideBySide: false, openLab: { editingStock = true })
                .environment(\.opticalLightTable, lightTable)
        }
        .fullScreenCover(isPresented: $editingStock) {
            PadStockLab(session: session)
                .environment(\.opticalLightTable, lightTable)
        }
    }

    var inspection: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let port = Viewport(size: viewport, aspect: session.aspect)
        let space = port.split(session.detailVisible)
        return HStack(spacing: 2) {
            Button {
                withAnimation(reduce ? nil : .easeOut(duration: 0.22)) { zoom = Zoom() }
            } label: {
                Text("Fit").frame(minWidth: 40, minHeight: 44).contentShape(Rectangle())
            }
            .keyboardShortcut("0")
            .foregroundStyle(zoom.factor == 1 && !zoom.showingPixels ? p.ink : p.inkSecondary)
            Button {
                withAnimation(reduce ? nil : .easeOut(duration: 0.22)) {
                    zoom.actual(session.point, port: port.primary(space), pixels: session.printSize.width, scale: scale)
                }
            } label: {
                Text("1:1").frame(minWidth: 40, minHeight: 44).contentShape(Rectangle())
            }
            .keyboardShortcut("1")
            .foregroundStyle(zoom.showingPixels ? p.ink : p.inkSecondary).accessibilityLabel("Actual proof pixels")
            if port.split(true) != .none {
                Button { session.detailVisible = space == .none } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(space == .none ? p.inkSecondary : p.coral)
                .accessibilityLabel("Detail")
                .accessibilityAddTraits(space == .none ? [] : .isSelected)
            }
        }.font(.system(size: 14, weight: .medium, design: .monospaced))
    }

    private func readout(_ p: OpticalPalette) -> some View {
        let axis = session.axis
        let values = session.live
        let inline = !layout.compact
        return Group {
            if inline {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Button { lab = true } label: {
                            HStack(spacing: 6) {
                                Text("Lab Tech")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(p.ink)
                                if !session.edit.assisted {
                                    Text("Off").font(.system(size: 10, design: .monospaced)).foregroundStyle(p.inkSecondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("lab")
                        .accessibilityValue(session.edit.assisted ? "On" : "Off")

                        OpticalMeterSwitch(isOn: session.edit.assisted) {
                            session.update { $0.assisted.toggle() }
                        }
                        .accessibilityLabel("Toggle Lab Tech")
                        .accessibilityValue(session.edit.assisted ? "On" : "Off")
                    }
                    if !session.stageControls.isEmpty {
                        Button { lab = true } label: {
                            OpticalLedger(items: [
                                OpticalLedgerItem(label: "MANUAL", value: axis.label(values.offset(axis))),
                                OpticalLedgerItem(label: "LAB", value: axis.label(values.contribution(axis, session.stock))),
                                OpticalLedgerItem(label: "TOTAL", value: axis.label(values.total(axis, session.stock), unit: true), tint: p.coral),
                            ])
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Button { lab = true } label: {
                            HStack(spacing: 5) {
                                Text("Lab Tech")
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(p.ink)
                                if !session.edit.assisted {
                                    Text("Off").font(.caption2).foregroundStyle(p.inkSecondary)
                                }
                            }
                            .frame(minHeight: 32).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("lab")
                        .accessibilityValue(session.edit.assisted ? "On" : "Off")
                        Spacer(minLength: 4)
                        OpticalMeterSwitch(isOn: session.edit.assisted) {
                            session.update { $0.assisted.toggle() }
                        }
                        .accessibilityLabel("Toggle Lab Tech")
                        .accessibilityValue(session.edit.assisted ? "On" : "Off")
                    }
                    if !session.stageControls.isEmpty {
                        Button { lab = true } label: {
                            HStack(spacing: 6) {
                                compactFigure("MAN", axis.label(values.offset(axis)), p: p)
                                compactFigure("LAB", axis.label(values.contribution(axis, session.stock)), p: p)
                                compactFigure("TOT", axis.label(values.total(axis, session.stock)), total: true, p: p)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.line, lineWidth: 0.7))
                        }
                    }
                }
            }
        }
        .padding(.leading, layout.compact ? 10 : 16)
        .popover(isPresented: $lab) {
            LabPanel(session: session)
                .environment(\.opticalLightTable, lightTable)
        }
    }

    private func compactFigure(_ title: String, _ value: String, total: Bool = false, p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                .foregroundStyle(total ? p.coral : p.inkSecondary)
            Text(value)
                .font(.system(size: 11, weight: total ? .semibold : .regular, design: .monospaced).monospacedDigit())
                .foregroundStyle(p.ink)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LabPanel: View {
    let session: Session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable

    private var source: String {
        if session.edit.subject != nil { return "Selected area" }
        return session.stock.decision?.source == "face" ? "Faces" : "Whole frame"
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        ToolPanel(width: 420) {
            VStack(alignment: .leading, spacing: 14) {
                OpticalSectionHeader(title: "LAB TECH TELEMETRY", detail: session.edit.assisted ? "ACTIVE" : "BYPASSED")
                HStack {
                    PanelHeading(title: "Lab Tech", caption: session.filmName)
                    PanelSwitch(label: "Lab Tech", enabled: Binding(get: { session.edit.assisted }, set: { enabled in
                        session.update { $0.assisted = enabled }
                    }))
                }
                if session.edit.assisted {
                    Text(session.stock.reason)
                        .font(.system(size: 14.5)).foregroundStyle(p.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 2) {
                        SectionCaption("Intent")
                        ForEach(0..<2) { row in
                            HStack(spacing: 0) {
                                ForEach(Intent.allCases.dropFirst(row * 3).prefix(3), id: \.self) { intent in
                                    PanelOption(title: intent.title, selected: session.edit.intent == intent) {
                                        session.update { $0.intent = intent }
                                    }.accessibilityIdentifier("intent-" + intent.rawValue)
                                }
                            }
                        }
                    }
                    HStack {
                        Label(source, systemImage: "viewfinder").foregroundStyle(p.inkSecondary)
                        Spacer()
                        Button(session.edit.subject == nil ? "Spot-meter here" : "Clear selection") {
                            if session.edit.subject == nil { session.selectSubject() }
                            else { session.update { $0.subject = nil } }
                        }.foregroundStyle(p.coral).frame(minHeight: 44)
                    }.font(.system(size: 14.5, weight: .medium))
                    if session.canReEvaluateLabTech {
                        HStack(spacing: 10) {
                            Label("Totals held", systemImage: "pin.fill")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(p.inkSecondary)
                            Spacer()
                            Button("Re-evaluate Lab Tech") {
                                session.reEvaluateLabTechForCurrentOutput()
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(p.coral)
                            .frame(minHeight: 36)
                            .accessibilityIdentifier("lab-panel-re-evaluate")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(p.coral.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.coral.opacity(0.35), lineWidth: 0.75))
                    }
                } else {
                    Text("Only your manual settings are active.").font(.subheadline).foregroundStyle(p.inkSecondary)
                }
                readings(p)
                Text("Lock a total to keep it when changing film.")
                    .font(.footnote).foregroundStyle(p.inkSecondary)
            }.padding(20)
        }
    }

    private func readings(_ p: OpticalPalette) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                SectionCaption("Control").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                SectionCaption("Manual")
                SectionCaption("Lab")
                SectionCaption("Total")
                Color.clear.frame(width: 44, height: 24)
            }
            ForEach(session.stock.controls) { c in
                let active = session.stageControls.contains(c) && session.axis == c
                let locked = session.edit.pins.contains(c)
                let reading = session.edit.assisted && session.stock.decision == nil
                OpticalHairline().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Button {
                        let stage = session.editingStage
                        session.activate(c)
                        if session.editingStage != stage { dismiss() }
                    } label: {
                        Text(session.title(for: c)).frame(minHeight: 44)
                    }.foregroundStyle(active ? p.coral : p.ink)
                    Text(c.label(session.edit.offset(c))).foregroundStyle(p.ink)
                    Text(reading && !locked ? "…" : c.label(session.edit.contribution(c, session.stock)))
                        .foregroundStyle(p.inkSecondary)
                    Text(reading && !locked ? "…" : c.label(session.edit.total(c, session.stock))).bold().foregroundStyle(p.ink)
                    Button { session.pin(c) } label: {
                        Image(systemName: locked ? "lock.fill" : "lock.open")
                            .foregroundStyle(locked ? p.coral : p.inkSecondary)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.disabled(reading)
                    .accessibilityLabel("\(locked ? "Unlock" : "Lock") \(session.title(for: c)) total")
                }.font(.system(size: 14.5, design: .monospaced).monospacedDigit())
            }
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
    }
}

struct FilmPanel: View {
    let session: Session
    let sideBySide: Bool
    let openLab: () -> Void
    @Environment(\.opticalLightTable) private var lightTable
    @State private var showFinish = false

    private var hasActiveFinish: Bool {
        session.edit.finish != Finish() || session.edit.lens != nil || session.edit.oneLight == true
            || session.edit.stockGrain == true
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        if sideBySide {
            ToolPanel(width: 792) {
                HStack(alignment: .top, spacing: 0) {
                    StockList(session: session, openLab: openLab, embedded: true)
                        .frame(width: 416)
                    OpticalHairline(vertical: true)
                    FinishPanel(session: session, embedded: true)
                        .frame(width: 376)
                }
            }
        } else {
            ToolPanel(width: 416) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        PanelOption(title: "Film stock", selected: !showFinish, navigation: true) { showFinish = false }
                        PanelOption(title: "Film Settings", selected: showFinish, navigation: true) { showFinish = true }
                            .overlay(alignment: .topTrailing) {
                                if hasActiveFinish && !showFinish {
                                    Circle().fill(p.coral).frame(width: 6, height: 6)
                                        .offset(x: -10, y: 10)
                                }
                            }
                    }
                    .padding(.horizontal, 20).padding(.top, 10)
                    if showFinish {
                        FinishPanel(session: session, embedded: true, showHeading: false)
                    } else {
                        StockList(session: session, openLab: openLab, embedded: true)
                    }
                }
            }
        }
    }
}

struct StockList: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.opticalLightTable) private var lightTable
    let session: Session
    var defaultFor: FilmRoll? = nil
    var batch: [Session] = []
    var openLab: (() -> Void)? = nil
    var embedded = false
    var completed: () -> Void = {}
    @State private var applyRoll = false
    private var roll: FilmRoll? { defaultFor ?? library.editorRoll }
    private var changingRoll: Bool { defaultFor != nil || applyRoll }
    private var activeIndex: Int? {
        if let roll, changingRoll { return roll.stockIndex }
        if !batch.allSatisfy({ $0.edit.index == session.edit.index }) { return nil }
        return session.edit.index
    }
    @Environment(\.dismiss) private var dismiss
    @State private var detail = false
    @State private var showUnderReview = false
    @State private var savedStocks: [VirtualStock] = VirtualStock.library(.standard)

    var body: some View {
        if embedded { content }
        else { ToolPanel(width: 436) { content } }
    }

    private var content: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return VStack(alignment: .leading, spacing: 12) {
            OpticalSectionHeader(title: changingRoll ? "ROLL EMULSION" : "EMULSION CATALOG", detail: "81λ SPECTRAL")
            HStack {
                PanelHeading(title: changingRoll ? "Roll stock" : batch.isEmpty ? "Film stock" : "Set film",
                             caption: !changingRoll && batch.isEmpty ? session.filmName : activeIndex.map { session.frame.stocks[$0].name } ?? "Mixed stocks")
                HStack(spacing: 0) {
                    PanelOption(title: "Frame", selected: !detail, navigation: true) { detail = false }
                    PanelOption(title: "Detail", selected: detail, navigation: true) { detail = true }
                        .accessibilityIdentifier("stock-detail")
                }.frame(width: 152)
            }
            if let roll, batch.isEmpty {
                let members = library.members(roll)
                let linkedCount = members.filter(roll.follows).count
                let overrides = members.filter { !roll.follows($0) }
                if defaultFor == nil {
                    HStack(spacing: 0) {
                        PanelOption(title: "This frame", selected: !applyRoll) { applyRoll = false }
                        PanelOption(title: "Roll default", selected: applyRoll) { applyRoll = true }
                    }
                }
                if changingRoll {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(linkedCount) linked · \(overrides.count) individual. Each frame keeps its adjustments.")
                            .font(.subheadline).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
                        if !overrides.isEmpty {
                            Button {
                                library.relink(overrides, to: roll)
                                dismiss()
                                completed()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.subheadline)
                                    Text("Apply \(roll.stockName) to all \(roll.frames.count) frames")
                                        .font(.system(size: 14, weight: .medium))
                                    Spacer(minLength: 0)
                                }
                                .foregroundStyle(p.coral)
                                .padding(.horizontal, 12).frame(minHeight: 40)
                                .background(p.coral.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.coral.opacity(0.35), lineWidth: 0.75))
                            }
                            .accessibilityIdentifier("relink-all")
                        }
                    }
                } else if roll.follows(session) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(p.coral)
                        Text("Following roll stock").foregroundStyle(p.ink)
                        Spacer()
                        Text(roll.stockName).foregroundStyle(p.inkSecondary)
                    }
                    .font(.system(size: 14))
                    .frame(minHeight: 34)
                    .accessibilityIdentifier("follow-roll")
                } else {
                    let otherOverrides = overrides.filter { $0.id != session.id }.count
                    let canPromote = session.edit.canBeRollStock && session.edit.index != roll.stockIndex
                    VStack(spacing: 0) {
                        Button {
                            library.relink([session], to: roll)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.uturn.backward").font(.caption.bold()).foregroundStyle(p.coral)
                                Text("Use roll stock").font(.system(size: 15, weight: .medium)).foregroundStyle(p.ink)
                                Spacer()
                                Text(roll.stockName).font(.subheadline).foregroundStyle(p.inkSecondary)
                            }
                            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("follow-roll")
                        if canPromote {
                            OpticalHairline()
                            Button {
                                library.makeRollDefault(session.edit.index, for: roll, including: session)
                                dismiss()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.stack.3d.up.fill").font(.caption).foregroundStyle(p.coral)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Make \(session.stock.name) roll default")
                                            .font(.system(size: 15, weight: .medium)).foregroundStyle(p.ink)
                                        Text(otherOverrides == 0
                                             ? "Updates all \(roll.frames.count) frames"
                                             : "Updates this frame and \(linkedCount) linked · keeps \(otherOverrides) other \(otherOverrides == 1 ? "override" : "overrides")")
                                            .font(.caption).foregroundStyle(p.inkSecondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("make-roll-default")
                        }
                    }
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                }
            } else if !batch.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(batch.count) selected · Set an individual stock on each photograph.")
                        .font(.subheadline).foregroundStyle(p.inkSecondary)
                    if let sheet = library.sheet, batch.contains(where: { !sheet.follows($0) }) {
                        Button {
                            library.relink(batch, to: sheet)
                            dismiss()
                            completed()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.uturn.backward").font(.caption.bold()).foregroundStyle(p.coral)
                                Text("Use roll stock").font(.system(size: 15, weight: .medium)).foregroundStyle(p.ink)
                                Spacer()
                                Text(sheet.stockName).font(.subheadline).foregroundStyle(p.inkSecondary)
                            }
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                        }
                        .accessibilityIdentifier("follow-roll")
                    }
                }
            }
            let stocks = session.frame.stocks
            if let openLab, !changingRoll {
                if session.edit.virtual == nil {
                    StockVersionPicker(versions: session.edit.versions, isRaw: session.frame.raw) { version in
                        session.update { $0.selectVersion(version) }
                    }
                }
                if session.edit.stockVariant != nil {
                    Text(session.edit.supportsHalation
                         ? "Choose a released version to use Stock Lab."
                         : "Choose a released version to use Stock Lab or halation.")
                        .font(.subheadline).foregroundStyle(p.inkSecondary)
                } else {
                    Button { dismiss(); openLab() } label: {
                        Label("Open in Stock Lab", systemImage: "square.3.layers.3d")
                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 44)
                    }.foregroundStyle(p.coral).disabled(session.stock.axes == nil)
                        .accessibilityIdentifier("open-stock-lab")
                }
                let validVirtual = savedStocks.filter { film in stocks.contains { film.valid(for: $0) } }
                if !validVirtual.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionCaption("My Stocks")
                        ForEach(validVirtual, id: \.self) { film in
                            if let index = stocks.firstIndex(where: { film.valid(for: $0) }) {
                                HStack(spacing: 8) {
                                    Button {
                                        session.update {
                                            $0.selectStock(index)
                                            $0.virtual = film
                                        }
                                        dismiss()
                                    } label: {
                                        Text(film.name)
                                            .foregroundStyle(session.edit.virtual == film ? p.coral : p.ink)
                                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }
                                    Button {
                                        savedStocks = VirtualStock.remove(film)
                                        if session.edit.virtual == film {
                                            session.update { $0.virtual = nil }
                                        }
                                    } label: {
                                        Image(systemName: "xmark").font(.caption).foregroundStyle(p.inkSecondary)
                                            .frame(width: 36, height: 40).contentShape(Rectangle())
                                    }.accessibilityLabel("Delete \(film.name)")
                                }
                            }
                        }
                    }
                }
                if let virtual = session.edit.virtual {
                    HStack {
                        Text(virtual.name).font(.subheadline).foregroundStyle(p.coral).lineLimit(1)
                        Spacer()
                        Button("Return to parent") {
                            session.update { $0.virtual = nil }
                        }.font(.subheadline).foregroundStyle(p.inkSecondary).frame(minHeight: 36)
                    }
                }
            }
            let wide = session.aspect >= 1.55
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: wide ? 2 : 3)
            let sections: [(String, [Int])] = [
                ("Negative", stocks.indices.filter { stocks[$0].paper && !stocks[$0].isUnderReview }),
                ("Reversal", stocks.indices.filter { stocks[$0].slide && !stocks[$0].isUnderReview }),
                ("Instant", stocks.indices.filter { stocks[$0].instant && !stocks[$0].isUnderReview }),
                ("Original", stocks.indices.filter { stocks[$0].id == "original" }),
                ("B&W Sheet · Lab", stocks.indices.filter { stocks[$0].isBW }),
                ("Under Review", stocks.indices.filter { stocks[$0].isUnderReview }),
            ].filter { !$0.1.isEmpty }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sections, id: \.0) { title, indices in
                        let isReview = title == "Under Review"
                        VStack(alignment: .leading, spacing: 8) {
                            if isReview {
                                Button { showUnderReview.toggle() } label: {
                                    HStack {
                                        SectionCaption("\(title) (\(indices.count))")
                                        Spacer()
                                        Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                            .font(.caption2).foregroundStyle(p.inkSecondary)
                                    }.frame(minHeight: 36).contentShape(Rectangle())
                                }
                            } else {
                                SectionCaption(title)
                            }
                            if !isReview || showUnderReview {
                                if isReview {
                                    VStack(alignment: .leading, spacing: 14) {
                                        ForEach(Stock.underReviewSubgroups(in: stocks), id: \.0) { category, subIndices in
                                            VStack(alignment: .leading, spacing: 8) {
                                                Text("\(category.title.uppercased()) (\(subIndices.count))")
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    .tracking(1.1)
                                                    .foregroundStyle(p.inkSecondary)
                                                stockGrid(subIndices, columns: columns, wide: wide, activeIndex: activeIndex, palette: p)
                                            }
                                        }
                                    }
                                } else {
                                    stockGrid(indices, columns: columns, wide: wide, activeIndex: activeIndex, palette: p)
                                }
                            }
                        }
                    }
                }
            }.frame(maxHeight: 500)
            .onAppear {
                savedStocks = VirtualStock.library(.standard)
                if session.stock.isUnderReview { showUnderReview = true }
            }
            if let index = stocks.firstIndex(where: { $0.id == "neutral" }) {
                let active = activeIndex == index
                OpticalHairline()
                Button { choose(index) } label: {
                    HStack(spacing: 12) {
                        thumbnail(stocks[index], size: CGSize(width: 72, height: 44), active: active, palette: p)
                        OpticalCompactRebateBadge(chemistry: "RAW", speed: "00", active: active)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Neutral").font(.system(size: 15, weight: .medium))
                            Text("sRGB linear proof").font(.caption.monospaced()).foregroundStyle(p.inkSecondary)
                        }
                        Spacer()
                        if active { Image(systemName: "checkmark").font(.caption.bold()) }
                    }.foregroundStyle(active ? p.signal : p.ink).contentShape(Rectangle())
                }.accessibilityIdentifier("neutral")
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
            if let index = stocks.firstIndex(where: { $0.id == "natural" }) {
                let active = activeIndex == index
                OpticalHairline()
                Button { choose(index) } label: {
                    HStack(spacing: 12) {
                        thumbnail(stocks[index], size: CGSize(width: 72, height: 44), active: active, palette: p)
                        OpticalCompactRebateBadge(chemistry: "NAT", speed: "2D", active: active)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Natural").font(.system(size: 15, weight: .medium))
                            Text("2D chroma · open shadows").font(.caption.monospaced()).foregroundStyle(p.inkSecondary)
                        }
                        Spacer()
                        if active { Image(systemName: "checkmark").font(.caption.bold()) }
                    }.foregroundStyle(active ? p.signal : p.ink).contentShape(Rectangle())
                }.accessibilityIdentifier("natural")
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(20)
    }

    private func stockGrid(_ indices: [Int], columns: [GridItem], wide: Bool, activeIndex: Int?, palette p: OpticalPalette) -> some View {
        let stocks = session.frame.stocks
        return LazyVGrid(columns: columns, spacing: 13) {
            ForEach(indices, id: \.self) { index in
                let item = stocks[index]
                let active = activeIndex == index && (changingRoll || session.edit.virtual == nil)
                let meta = ArchivalRebateBadge.parseMetadata(stockID: item.id, stockName: item.name, family: item.family)
                Button { choose(index) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            thumbnail(item, size: geo.size, active: active, palette: p)
                        }.frame(height: wide ? 92 : min(148, max(88, 120 / session.aspect)))
                        HStack(spacing: 6) {
                            OpticalCompactRebateBadge(chemistry: meta.chem, speed: meta.speed, active: active)
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(item.name).font(.system(size: 13.5, weight: active ? .semibold : .medium))
                                Text(meta.bal)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(p.inkSecondary)
                            }
                            Spacer(minLength: 0)
                            if active { Image(systemName: "checkmark").font(.caption.bold()) }
                        }
                        .foregroundStyle(active ? p.signal : p.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    }.contentShape(Rectangle())
                }
                .accessibilityLabel(item.name + ", " + item.family)
                .accessibilityIdentifier(item.id)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    func thumbnail(_ item: Stock, size: CGSize, active: Bool, palette p: OpticalPalette) -> some View {
        let port = Viewport(size: size, aspect: session.aspect)
        let region = port.crop(point: session.point, tileAspect: size.width / max(1, size.height))
        let print = detail ? session.printView(stock: item, crop: region) : session.printView(stock: item)
        return print.aspectRatio(detail ? size.width / max(1, size.height) : print.aspect, contentMode: .fit)
            .frame(width: size.width, height: size.height).clipped()
            .background(p.photoWell)
            .overlay { if active { ProofOutline() } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func choose(_ index: Int) {
        if let roll, changingRoll {
            library.setDefault(index, for: roll)
        } else {
            for s in batch.isEmpty ? [session] : batch {
                s.useStock(index, individual: library.owner(s) != nil)
            }
        }
        dismiss()
        completed()
    }
}
