import SwiftUI

// Interpolate stop by stop so that every proof sits on its actual tick,
// including half-cent rounding in Tint and out-of-range locked totals.
struct Ruler {
    let stops: [Double]

    func value(at fraction: Double) -> Double {
        let x = min(1, max(0, fraction)) * Double(stops.count - 1)
        let index = min(Int(x), stops.count - 2)
        return stops[index] + (stops[index + 1] - stops[index]) * (x - Double(index))
    }

    func position(of value: Double) -> Double {
        guard let i = stops.firstIndex(where: { $0 >= value }) else { return 1 }
        if i == 0 { return 0 }
        let fraction = (value - stops[i - 1]) / (stops[i] - stops[i - 1])
        return (Double(i - 1) + fraction) / Double(stops.count - 1)
    }
}

struct VisualScale: View {
    let session: Session
    let layout: Layout
    @Environment(\.opticalLightTable) private var lightTable
    @State private var precise: Control?
    @GestureState private var sweeping = false
    @State private var scrubbing = false

    var body: some View {
        VStack(spacing: 0) {
            controls
            crops
            tape
            rangeIndicator
        }
        .frame(width: layout.stripWidth)
        .onDisappear {
            scrubbing = false
            session.preview(nil)
        }
        .onChange(of: sweeping || scrubbing) { _, touching in
            if !touching { session.preview(nil) }
        }
        .popover(item: $precise) { axis in
            Precision(session: session, axis: axis)
                .environment(\.opticalLightTable, lightTable)
        }
    }

    var controls: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let calibrating = session.calibratingFilm
        let single = session.stageControls.count == 1
        return HStack(spacing: 0) {
            if calibrating {
                Button { session.activate(.exposure) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.caption)
                        Text("Film Exposure")
                    }
                    .font(.system(size: layout.compact ? 13 : layout.type, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .foregroundStyle(p.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("back-to-exposure")
                .accessibilityHint("Return to the exposure scale and keep the film calibration")
            }
            ForEach(session.stageControls) { c in
                axisButton(c, single: single)
            }
            if single {
                Spacer(minLength: 10)
                if session.stock.slide { calibrationButton }
                else if session.stock.paper { outputButton }
            }
        }
        .frame(height: layout.scaleTitleHeight)
    }

    private func axisButton(_ c: Control, single: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let active = c == session.axis
        let stacked = layout.stripWidth < 540 && !single
        let arrangement = stacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 9))
        return Button {
            if active { precise = c } else { session.activate(c) }
        } label: {
            arrangement {
                Text(session.title(for: c))
                    .foregroundStyle(active ? p.ink : p.inkSecondary)
                HStack(spacing: 3) {
                    if session.edit.pins.contains(c) {
                        Image(systemName: "lock.fill").font(.caption2)
                    }
                    Text(c.label(session.live.offset(c), unit: c.ev && (single || layout.stripWidth > 620)))
                        .monospacedDigit()
                    if c == .exposure && session.frame.raw {
                        if session.edit.autoExposure == true {
                            Text("Auto").font(.caption2.weight(.medium))
                        } else if active {
                            Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
                        }
                    }
                }.foregroundStyle(active ? p.coral : p.inkSecondary)
            }
            .font(.system(size: layout.compact ? 13 : layout.type, weight: active ? .semibold : .regular))
            .lineLimit(1).minimumScaleFactor(0.72)
            .frame(maxWidth: single ? nil : .infinity)
            .frame(height: layout.scaleTitleHeight)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(c.id)
        .accessibilityHint(active && c == .exposure && session.frame.raw
            ? "Set the offset, RAW exposure or Auto exposure" : active ? "Enter a precise value" : "Select this scale")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var calibrationButton: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return Button { session.openFilmCalibration() } label: {
            HStack(spacing: 7) {
                if session.hasFilmCalibration { Circle().fill(p.coral).frame(width: 5, height: 5) }
                Text("Advanced Film Calibration")
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.system(size: layout.compact ? 13 : 15, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(p.inkSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("film-calibration")
        .accessibilityLabel("Advanced Film Calibration")
        .accessibilityValue(session.hasFilmCalibration ? "Adjusted" : "Default")
        .accessibilityHint("Adjust the slide film’s warmth and tint")
    }

    private var outputButton: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return Button { session.selectStage(.output) } label: {
            HStack(spacing: 6) {
                Text(NegativeOutputCode(rawValue: session.edit.scanOutputID)?.title ?? "Output")
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.system(size: layout.compact ? 13 : 15, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(p.inkSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("current-output")
        .accessibilityHint("Choose an output and change its balance")
    }

    func tile(_ p: CGPoint) -> Int? {
        guard p.x >= 0, p.x <= layout.stripWidth, p.y >= -8, p.y <= layout.tileHeight + 8 else { return nil }
        return min(4, Int(p.x * 5 / layout.stripWidth))
    }

    var crops: some View {
        let choices = session.choices
        let port = Viewport(size: .zero, aspect: session.aspect)
        let crop = port.crop(point: session.point, tileAspect: layout.tileAspect)
        return HStack(spacing: 3) {
            ForEach(Array(choices.enumerated()), id: \.offset) { i, stop in
                let trial = session.variant(stop, axis: session.axis)
                let selected = abs((session.audition ?? session.current) - stop) < 0.005
                PrintView(frame: trial.frame, edit: trial.edit, crop: crop, secondary: true)
                    .id("\(session.axis.id)-\(stop)")
                    .frame(width: layout.tileWidth, height: layout.tileHeight)
                    .clipped()
                    .overlay {
                        if selected { ProofOutline() }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("proof-\(i)")
                    .accessibilityLabel("\(session.title(for: session.axis)) \(session.axis.label(stop, unit: true))")
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction {
                        session.preview(stop)
                        session.apply()
                    }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($sweeping) { _, state, _ in state = true }
            .onChanged { value in session.preview(tile(value.location).map { choices[$0] }) }
            .onEnded { value in
                session.preview(tile(value.location).map { choices[$0] })
                session.apply()
            })
    }

    var tape: some View {
        let axis = session.axis
        let active = session.audition ?? session.current
        let domain = axis.domain(at: active)
        let choices = session.choices
        let canDec = abs(axis.bounded(session.current - axis.step, from: session.current) - session.current) >= 0.00001
        let canInc = abs(axis.bounded(session.current + axis.step, from: session.current) - session.current) >= 0.00001

        return VernierTape(
            value: active,
            domain: domain,
            step: axis.step,
            subdivisions: 10,
            precision: 0.01,
            compact: layout.compact,
            height: layout.tapeHeight,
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
    }

    var rangeIndicator: some View {
        let axis = session.axis
        let active = session.audition ?? session.current
        let domain = axis.domain(at: active)
        let choices = session.choices
        let window = (choices.first ?? domain.lowerBound)...(choices.last ?? domain.upperBound)
        return VernierRangeBar(
            value: active,
            domain: domain,
            window: window,
            leftLabel: axis.shortLabel(domain.lowerBound, unit: false),
            rightLabel: axis.shortLabel(domain.upperBound, unit: true),
            compact: layout.compact
        )
    }
}

/// 5-frame Linked-Crop Audition Strip & Slide Output Strip for the Landscape Optical Instrument stage.
/// Maintains an invariant tray height across Develop, Output, and Slide Calibration so photo and proof frames never shift.
struct OpticalStageStrip: View {
    let session: Session
    let layout: Layout
    @GestureState private var sweeping = false

    private func tile(_ p: CGPoint) -> Int? {
        guard p.x >= 0, p.x <= layout.stripWidth, p.y >= -8, p.y <= layout.tileHeight + 8 else { return nil }
        return min(4, Int(p.x * 5 / layout.stripWidth))
    }

    var body: some View {
        Group {
            if session.editingStage == .output && session.stock.slide {
                let size = layout.opticalSlideProofSize
                let port = Viewport(size: size, aspect: session.aspect)
                let fill = max(size.width / port.fitted.width, size.height / port.fitted.height)
                let crop = port.detailCrop(session.point, size: size, power: fill)
                HStack(spacing: 6) {
                    slideTile(lightbox: true, crop: crop, size: size)
                    slideTile(lightbox: false, crop: crop, size: size)
                }
                .frame(width: layout.stripWidth, height: layout.tileHeight)
            } else {
                let choices = session.choices
                let port = Viewport(size: .zero, aspect: session.aspect)
                let crop = port.crop(point: session.point, tileAspect: layout.tileAspect)
                HStack(spacing: 3) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { i, stop in
                        let trial = session.variant(stop, axis: session.axis)
                        let selected = abs((session.audition ?? session.current) - stop) < 0.005
                        PrintView(frame: trial.frame, edit: trial.edit, crop: crop, secondary: true)
                            .id("\(session.axis.id)-\(stop)")
                            .frame(width: layout.tileWidth, height: layout.tileHeight)
                            .clipped()
                            .overlay {
                                if selected {
                                    ProofOutline()
                                } else {
                                    Rectangle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                }
                            }
                            .overlay(alignment: .bottomLeading) {
                                HStack(spacing: 3) {
                                    if selected {
                                        Circle().fill(FilmIdentity.signal).frame(width: 4.5, height: 4.5)
                                    }
                                    Text(session.axis.shortLabel(stop, unit: session.axis.ev))
                                        .font(.system(size: 9, weight: selected ? .semibold : .medium, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(Color.white.opacity(selected ? 0.96 : 0.80))
                                }
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
                                .padding(4)
                                .allowsHitTesting(false)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityIdentifier("proof-\(i)")
                            .accessibilityLabel("\(session.title(for: session.axis)) \(session.axis.label(stop, unit: true))")
                            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction {
                                session.preview(stop)
                                session.apply()
                            }
                    }
                }
                .frame(width: layout.stripWidth, height: layout.tileHeight)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($sweeping) { _, state, _ in state = true }
                    .onChanged { value in session.preview(tile(value.location).map { choices[$0] }) }
                    .onEnded { value in
                        session.preview(tile(value.location).map { choices[$0] })
                        session.apply()
                    })
                .onChange(of: sweeping) { _, active in
                    if !active { session.preview(nil) }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func slideTile(lightbox: Bool, crop: CGRect, size: CGSize) -> some View {
        let title = lightbox ? "Lightbox" : "Lab Scan"
        let selected = session.edit.lightbox == lightbox
        let trial = session.slidePreview(lightbox: lightbox)
        return Button { session.chooseSlideView(lightbox: lightbox) } label: {
            PrintView(frame: session.frame, edit: trial, crop: crop, secondary: true)
                .frame(width: size.width, height: size.height)
                .clipped()
                .overlay {
                    if selected { ProofOutline() }
                    else { Rectangle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75) }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 5) {
                        if selected { Circle().fill(FilmIdentity.signal).frame(width: 5, height: 5) }
                        Text(title.uppercased())
                            .font(.system(size: 9.5, weight: selected ? .semibold : .medium, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 4))
                    .padding(6)
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(lightbox ? "output-lightbox" : "output-lab_scan")
        .accessibilityLabel(title)
        .accessibilityHint(lightbox ? "View the transparency on a D50 lamp" : "Use clear film as white")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Precision: View {
    let session: Session
    let axis: Control
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    @State private var entry = ""
    @State private var entered = false
    @State private var compensation: Double?
    // ToolPanel can move the controls into a scroll view as details expand.
    // Keep the disclosure open across that layout change.
    @State private var showingRAWDetails = false

    var numeric: Double? {
        guard let n = Double(entry.replacingOccurrences(of: ",", with: ".")), n.isFinite else { return nil }
        // Keep a precise pinned value on open, but honor an explicit Zero.
        if !entered { return session.current }
        guard n >= min(-axis.limit, session.current), n <= max(axis.limit, session.current) else { return nil }
        return n
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        ToolPanel(width: 360) {
            VStack(spacing: 12) {
                HStack {
                    PanelHeading(title: session.title(for: axis), caption: axis.ev ? "Manual offset in EV" : "Manual offset")
                    OpticalPrimaryButton(title: "Apply", disabled: numeric == nil, height: 34) { apply() }
                }
                HStack {
                    step(-1)
                    TextField("Offset", text: Binding(get: { entry }, set: { entered = true; entry = $0 }))
                        .font(.system(size: 34, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.ink)
                        .multilineTextAlignment(.center)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done).onSubmit { apply() }
                    step(1)
                }.padding(.vertical, 4)
                HStack(spacing: 0) {
                    let stops = axis.fullStops(at: session.current)
                    ForEach(stops, id: \.self) { n in
                        PanelOption(title: axis.label(n), selected: numeric == n) { set(n) }
                            .accessibilityLabel(n == 0 ? "Zero" : axis.label(n, unit: true))
                    }
                }
                if numeric == nil {
                    Text("Enter a value from \(axis.label(-axis.limit)) to \(axis.label(axis.limit)).")
                        .font(.footnote).foregroundStyle(p.coral)
                }
                if axis == .exposure && session.frame.raw { rawExposure }
                HStack {
                    Button { session.pin(axis); dismiss() } label: {
                        let locked = session.edit.pins.contains(axis)
                        Label(locked ? "Unlock total" : "Lock total", systemImage: locked ? "lock.fill" : "lock.open")
                            .foregroundStyle(locked ? p.coral : p.ink)
                            .frame(minHeight: 44)
                    }
                    .disabled(numeric != session.current || (session.edit.assisted && session.stock.decision == nil))
                    Spacer()
                    if axis == .exposure && session.frame.raw {
                        Button("Reset exposure") {
                            session.resetRAWExposure()
                            dismiss()
                        }
                        .foregroundStyle(p.ink)
                        .frame(minHeight: 44)
                            .accessibilityHint("Restore Camera Exposure, 0 EV and Auto off. Keep other edits.")
                    } else {
                        Text("Step  0.01").monospacedDigit().foregroundStyle(p.inkSecondary)
                    }
                }.font(.system(size: 14))
                if axis == .exposure {
                    Text("Adjust the light reaching the film before development.").font(.caption).foregroundStyle(p.inkSecondary)
                } else if axis == .paper {
                    Text(EditingStage.outputExposureHelp(session.edit.scanOutputID)).font(.caption).foregroundStyle(p.inkSecondary)
                }
            }.padding(20)
        }
        .onAppear { entry = String(format: "%.2f", session.current) }
        .onChange(of: numeric) { _, _ in
            session.preview(numeric == session.current ? nil : numeric)
        }
        .onDisappear { session.preview(nil) }
    }

    private var rawExposure: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let automatic = session.edit.autoExposure == true
        let mode = session.edit.rawExposure ?? .camera
        let profile = session.edit.cameraExposure(session.frame)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                ForEach(RAWExposure.allCases, id: \.self) { option in
                    PanelOption(title: option.title, selected: mode == option) {
                        session.update { $0.selectRAWExposure(option) }
                        session.preview(numeric == session.current ? nil : numeric)
                    }
                }
            }
            .disabled(automatic)
            .opacity(automatic ? 0.5 : 1)
            HStack {
                PanelHeading(title: "Auto exposure")
                PanelSwitch(label: "Auto exposure", enabled: Binding(get: {
                    session.edit.autoExposure == true
                }, set: { enabled in
                    session.update { $0.autoExposure = enabled }
                    session.preview(numeric == session.current ? nil : numeric)
                }))
            }
            Text(mode.caption(auto: automatic, cameraEV: profile.anchor, toneCurve: profile.curve != nil))
                .font(.footnote).foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("RAW details", isExpanded: $showingRAWDetails) {
                Text(mode.details(auto: automatic, cameraEV: profile.anchor, compensation: compensation,
                                  toneCurve: profile.curve != nil))
                    .foregroundStyle(p.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: session.frame.url) {
                        compensation = nil
                        let value = await RAWExposure.compensation(at: session.frame.url)
                        if !Task.isCancelled { compensation = value }
                    }
            }.font(.footnote).foregroundStyle(p.ink)
            OpticalHairline().padding(.vertical, 2)
            HStack {
                PanelHeading(title: "DNG Bradford color")
                PanelSwitch(label: "DNG Bradford color", enabled: Binding(get: {
                    session.edit.useRawBradford
                }, set: { enabled in
                    session.update { $0.rawBradford = enabled ? true : nil }
                    session.preview(numeric == session.current ? nil : numeric)
                }))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Lens shading").font(.subheadline).foregroundStyle(p.ink)
                    Spacer()
                    Text("\(Int((session.edit.lensShadingStrength * 100).rounded()))%")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(session.edit.lensShadingStrength > 1e-4 ? p.signal : p.inkSecondary)
                }
                Slider(value: Binding(
                    get: { session.edit.lensShadingStrength },
                    set: { val in
                        let clamped = (max(0.0, min(1.0, val)) * 100).rounded() / 100
                        session.update { $0.lensShading = clamped > 1e-4 ? clamped : nil }
                    }
                ), in: 0...1, step: 0.05)
                .tint(p.signal)
            }
        }
    }

    private func set(_ n: Double) {
        entered = true
        entry = String(format: "%.2f", n)
    }

    private func apply() {
        guard let numeric else { return }
        if numeric != session.current {
            session.preview(numeric)
            session.apply()
        }
        dismiss()
    }

    private func step(_ direction: Double) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return Button {
            set(axis.bounded((numeric ?? 0) + direction * 0.01, from: session.current))
        } label: {
            Image(systemName: direction > 0 ? "plus" : "minus")
                .foregroundStyle(p.ink)
                .frame(width: 48, height: 48)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
        }.accessibilityLabel(direction > 0 ? "Add one hundredth" : "Subtract one hundredth")
    }
}
