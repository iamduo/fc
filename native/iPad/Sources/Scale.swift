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

extension Session {
    // The wheel and fine ruler share a preview. Recenter the linked crops
    // only when the committed value leaves their current range.
    func commitScale(_ value: Double) {
        let stops = choices
        preview(value)
        apply(recenter: value < stops[0] - 1e-8 || value > stops[4] + 1e-8)
    }
}

struct VisualScale: View {
    let session: Session
    let layout: Layout
    @Binding var precise: Control?
    @GestureState private var sweeping = false
    @State private var scrubbing = false

    var body: some View {
        VStack(spacing: 0) {
            controls.padding(.horizontal, 2)
            crops
            tape
            rangeIndicator
                .padding(.bottom, 8)
        }
        .frame(width: layout.stripWidth)
        .onDisappear {
            scrubbing = false
            session.preview(nil)
        }
        .onChange(of: sweeping || scrubbing) { _, touching in
            if !touching { session.preview(nil) }
        }
    }

    var controls: some View {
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
                    .foregroundStyle(Color.silver)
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
        let active = c == session.axis
        let stacked = layout.stripWidth < (single ? 400 : 540)
        let arrangement = stacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 9))
        return Button {
            if active { precise = c } else { session.activate(c) }
        } label: {
            arrangement {
                Text(session.title(for: c))
                    .foregroundStyle(active ? Color.white : .silver)
                HStack(spacing: 3) {
                    if session.edit.pins.contains(c) {
                        Image(systemName: "lock.fill").font(.caption2)
                    }
                    Text(c.label(session.live.offset(c), unit: c.ev && (single || layout.stripWidth > 620)))
                        .font(.system(size: layout.type, weight: .medium, design: .monospaced))
                    if c == .exposure && session.frame.raw {
                        if session.edit.autoExposure == true {
                            Text("Auto").font(.caption2.weight(.medium))
                        } else if active {
                            Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
                        }
                    }
                }.foregroundStyle(active ? Color.marker : .silver)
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
        Button { session.openFilmCalibration() } label: {
            HStack(spacing: 7) {
                if session.hasFilmCalibration { Circle().fill(Color.marker).frame(width: 5, height: 5) }
                Text("Advanced Film Calibration").lineLimit(2)
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.system(size: layout.type, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(Color.silver)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("film-calibration")
        .accessibilityLabel("Advanced Film Calibration")
        .accessibilityValue(session.hasFilmCalibration ? "Adjusted" : "Default")
        .accessibilityHint("Adjust the slide film’s warmth and tint")
    }

    private var outputButton: some View {
        Button { session.selectStage(.output) } label: {
            HStack(spacing: 6) {
                Text(NegativeOutputCode(rawValue: session.edit.scanOutputID)?.title ?? "Output")
                Image(systemName: "chevron.right").font(.caption)
            }
            .font(.system(size: layout.type, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(Color.silver)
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
        let canDec = abs(axis.bounded(session.current - axis.step, from: session.current) - session.current) >= 0.00001
        let canInc = abs(axis.bounded(session.current + axis.step, from: session.current) - session.current) >= 0.00001

        return VernierTape(
            value: active,
            domain: domain,
            step: axis.step,
            subdivisions: 10,
            precision: 0.01,
            compact: layout.stripWidth < 390,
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
                session.commitScale(final)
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
            compact: layout.stripWidth < 390
        )
    }
}

struct Precision: View {
    let session: Session
    let axis: Control
    @Environment(\.dismiss) private var dismiss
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
        ToolPanel(width: 360) {
            VStack(spacing: 12) {
                HStack {
                    PanelHeading(title: session.title(for: axis), caption: axis.ev ? "Manual offset in EV" : "Manual offset")
                    Button("Apply") { apply() }
                        .font(.body.weight(.semibold)).foregroundStyle(Color.marker)
                        .frame(minWidth: 56, minHeight: 44)
                        .disabled(numeric == nil)
                }
                HStack {
                    step(-1)
                    TextField("Offset", text: Binding(get: { entry }, set: { entered = true; entry = $0 }))
                        .font(.system(size: 34, weight: .medium, design: .monospaced))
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
                        .font(.footnote).foregroundStyle(Color.marker)
                }
                if axis == .exposure && session.frame.raw { rawExposure }
                HStack {
                    Button { session.pin(axis); dismiss() } label: {
                        let locked = session.edit.pins.contains(axis)
                        Label(locked ? "Unlock total" : "Lock total", systemImage: locked ? "lock.fill" : "lock.open")
                            .frame(minHeight: 44)
                    }
                    .disabled(numeric != session.current || (session.edit.assisted && session.stock.decision == nil))
                    Spacer()
                    if axis == .exposure && session.frame.raw {
                        Button("Reset exposure") {
                            session.resetRAWExposure()
                            dismiss()
                        }.frame(minHeight: 44)
                            .accessibilityHint("Restore Camera Exposure, 0 EV and Auto off. Keep other edits.")
                    } else {
                        Text("Step  0.01").monospacedDigit().foregroundStyle(Color.silver)
                    }
                }.font(.system(size: 14))
                if axis == .exposure {
                    Text("Adjust the light reaching the film before development.").font(.caption).foregroundStyle(Color.silver)
                } else if axis == .paper {
                    Text(EditingStage.outputExposureHelp(session.edit.scanOutputID)).font(.caption).foregroundStyle(Color.silver)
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
                .font(.footnote).foregroundStyle(Color.silver)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("RAW details", isExpanded: $showingRAWDetails) {
                Text(mode.details(auto: automatic, cameraEV: profile.anchor, compensation: compensation,
                                  toneCurve: profile.curve != nil))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .task(id: session.frame.url) {
                        compensation = nil
                        let value = await RAWExposure.compensation(at: session.frame.url)
                        if !Task.isCancelled { compensation = value }
                    }
            }.font(.footnote)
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
        Button {
            set(axis.bounded((numeric ?? 0) + direction * 0.01, from: session.current))
        } label: {
            Image(systemName: direction > 0 ? "plus" : "minus")
                .frame(width: 48, height: 48).background(.white.opacity(0.075), in: Circle())
        }.accessibilityLabel(direction > 0 ? "Add one hundredth" : "Subtract one hundredth")
    }
}
