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
    @State private var precise: Control?
    @GestureState private var sweeping = false
    @GestureState private var adjusting = false
    @GestureState private var scrubbingRange = false

    var body: some View {
        VStack(spacing: 0) {
            controls
            crops
            ruler
            rangeTrack
        }
        .frame(width: layout.stripWidth)
        .onDisappear { session.preview(nil) }
        .onChange(of: sweeping || adjusting || scrubbingRange) { _, touching in
            if !touching { session.preview(nil) }
        }
        .popover(item: $precise) { axis in
            Precision(session: session, axis: axis)
        }
    }

    var controls: some View {
        HStack(spacing: 0) {
            ForEach(session.stock.controls) { c in
                let active = c == session.axis
                let stacked = layout.stripWidth < 520
                let arrangement = stacked ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 9))
                Button {
                    if active { precise = c } else { session.activate(c) }
                } label: {
                    arrangement {
                        Text(c.name)
                            .foregroundStyle(active ? Color.white : .silver)
                        HStack(spacing: 3) {
                            if session.edit.pins.contains(c) {
                                Image(systemName: "lock.fill").font(.caption2)
                            }
                            Text(c.label(session.live.offset(c), unit: c == .exposure && layout.stripWidth > 620))
                                .monospacedDigit()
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
                    .frame(maxWidth: .infinity).frame(height: stacked ? 54 : 46).contentShape(Rectangle())
                }
                .accessibilityIdentifier(c.id)
                .accessibilityHint(active && c == .exposure && session.frame.raw
                    ? "Set the offset, RAW exposure or Auto exposure" : active ? "Enter a precise value" : "Select this scale")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    func tile(_ p: CGPoint) -> Int? {
        guard p.x >= 0, p.x <= layout.stripWidth, p.y >= -8, p.y <= layout.tileHeight + 8 else { return nil }
        return min(4, Int(p.x * 5 / layout.stripWidth))
    }

    private var visibleChoices: [Double] {
        guard scrubbingRange, let active = session.audition else { return session.choices }
        return session.axis.stops(centeredAt: session.axis.center(around: active), value: active)
    }

    var crops: some View {
        let choices = visibleChoices
        let port = Viewport(size: .zero, aspect: session.aspect)
        let crop = port.crop(point: session.point, tileAspect: layout.tileAspect)
        return HStack(spacing: 3) {
            ForEach(Array(choices.enumerated()), id: \.element) { i, stop in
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
                    .accessibilityLabel("\(session.axis.name) \(session.axis.label(stop, unit: true))")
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

    func step(_ direction: Double) -> some View {
        let axis = session.axis
        let next = axis.bounded(session.current + direction * axis.step, from: session.current)
        let enabled = abs(next - session.current) >= 0.00001
        return Button {
            session.nudge(direction * axis.step)
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? Color.silver : Color.silver.opacity(0.28))
                .frame(width: min(44, layout.tileWidth * 0.37), height: layout.short ? 38 : 42)
                .contentShape(Rectangle())
        }
        .accessibilityLabel((direction > 0 ? "Increase " : "Decrease ") + axis.name)
        .disabled(!enabled)
    }

    var ruler: some View {
        let choices = visibleChoices
        let axis = session.axis
        let left = layout.tileWidth / 2
        let travel = layout.stripWidth - left * 2
        let scale = Ruler(stops: choices)
        let active = session.audition ?? session.current
        let domain = axis.domain(at: active)
        let hasMoreLeft = choices[0] > domain.lowerBound + 1e-8
        let hasMoreRight = choices[4] < domain.upperBound - 1e-8
        let x = left + travel * scale.position(of: active)
        let rulerHeight: CGFloat = layout.short ? 38 : 42
        func value(_ gesture: DragGesture.Value) -> Double {
            let fraction = min(1, max(0, (gesture.location.x - left) / travel))
            return scale.value(at: fraction)
        }
        return Canvas { ctx, _ in
            let minor = travel / 40
            if hasMoreLeft {
                for j in 1...2 {
                    let cx = left - CGFloat(j) * minor * 2
                    if cx > 28 {
                        ctx.fill(Path(CGRect(x: cx - 0.5, y: 8, width: 1, height: 5.5)),
                                 with: .color(.white.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            if hasMoreRight {
                for j in 1...2 {
                    let cx = left + travel + CGFloat(j) * minor * 2
                    if cx < layout.stripWidth - 28 {
                        ctx.fill(Path(CGRect(x: cx - 0.5, y: 8, width: 1, height: 5.5)),
                                 with: .color(.white.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            for i in 0...40 {
                let position = left + travel * CGFloat(i) / 40
                let major = i.isMultiple(of: 10)
                let endStop = (i == 0 && !hasMoreLeft) || (i == 40 && !hasMoreRight)
                let h: CGFloat = major ? 12 : (i.isMultiple(of: 5) ? 8.5 : 5)
                ctx.fill(Path(CGRect(x: position - (endStop ? 1 : 0.5), y: 8, width: endStop ? 2 : 1, height: h)),
                         with: .color(.white.opacity(major ? 0.94 : 0.45)))
                if major {
                    let n = choices[i / 10]
                    let selected = abs(n - active) < 0.005
                    let label = axis.label(n)
                    let text = Text(label)
                        .font(.system(size: layout.compact ? 11 : 12.5, weight: selected ? .semibold : .regular,
                                      design: .monospaced))
                        .foregroundStyle(selected ? Color.white : .silver)
                    ctx.draw(text, at: CGPoint(x: position, y: layout.short ? 30 : 32))
                }
            }
            FilmIdentity.drawIndex(in: &ctx, x: x)
        }
        .frame(height: rulerHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($adjusting) { _, state, _ in state = true }
            .onChanged { session.preview(value($0)) }
            .onEnded { session.preview(value($0)); session.apply() })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("ruler")
        .accessibilityLabel(axis.name + " ruler")
        .accessibilityValue(axis.label(active, unit: true))
        .accessibilityAdjustableAction { direction in session.nudge(direction == .increment ? 0.01 : -0.01) }
        .overlay(alignment: .leading) { step(-1) }
        .overlay(alignment: .trailing) { step(1) }
    }

    var rangeTrack: some View {
        let axis = session.axis
        let active = session.audition ?? session.current
        let domain = axis.domain(at: active)
        let span = max(1e-8, domain.upperBound - domain.lowerBound)
        let windowStops = visibleChoices
        let leftLabel = axis.shortLabel(domain.lowerBound, unit: false)
        let rightLabel = axis.shortLabel(domain.upperBound, unit: true)
        let inset = min(56, max(38, layout.stripWidth * 0.085))
        let railWidth = max(40, layout.stripWidth - 2 * inset)
        let pos: (Double) -> CGFloat = { value in
            inset + CGFloat(min(1, max(0, (value - domain.lowerBound) / span))) * railWidth
        }
        func value(_ gesture: DragGesture.Value) -> Double {
            let fraction = min(1, max(0, (gesture.location.x - inset) / railWidth))
            return domain.lowerBound + fraction * span
        }
        return Canvas { ctx, size in
            let midY = size.height * 0.5
            let endColor = Color.white.opacity(scrubbingRange ? 0.86 : 0.54)
            let labelFont = Font.system(size: layout.compact ? 10 : 11, design: .monospaced)
            ctx.draw(Text(leftLabel).font(labelFont).foregroundStyle(endColor),
                     at: CGPoint(x: inset - 8, y: midY), anchor: .trailing)
            ctx.draw(Text(rightLabel).font(labelFont).foregroundStyle(endColor),
                     at: CGPoint(x: size.width - inset + 8, y: midY), anchor: .leading)

            ctx.fill(Path(CGRect(x: inset, y: midY - 0.5, width: railWidth, height: 1)),
                     with: .color(.white.opacity(scrubbingRange ? 0.30 : 0.18)))

            let count = Int((axis.limit / axis.step).rounded())
            for i in -count...count {
                let v = axis.round2(Double(i) * axis.step)
                let x = pos(v)
                let zero = i == 0
                let tickH: CGFloat = zero ? 9 : 4.5
                ctx.fill(Path(CGRect(x: x - 0.5, y: midY - tickH / 2, width: 1, height: tickH)),
                         with: .color(.white.opacity(zero ? 0.50 : 0.22)))
            }

            let x0 = pos(windowStops[0]), x1 = pos(windowStops[4])
            let rect = CGRect(x: x0, y: midY - 6, width: max(8, x1 - x0), height: 12)
            ctx.fill(Path(rect), with: .color(.white.opacity(scrubbingRange ? 0.18 : 0.11)))
            ctx.stroke(Path(rect), with: .color(.white.opacity(scrubbingRange ? 0.80 : 0.50)), lineWidth: 1)

            let mx = pos(active)
            ctx.fill(Path(CGRect(x: mx - 1.5, y: midY - 7, width: 3, height: 14)),
                     with: .color(.marker))
        }
        .frame(height: layout.short ? 26 : 30)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($scrubbingRange) { _, state, _ in state = true }
            .onChanged { session.preview(value($0)) }
            .onEnded { session.preview(value($0)); session.apply(recenter: true) })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("full-range")
        .accessibilityLabel(axis.name + " full range")
        .accessibilityValue(axis.label(active, unit: true))
        .accessibilityAdjustableAction { direction in
            session.preview(session.current + (direction == .increment ? axis.step : -axis.step))
            session.apply(recenter: true)
        }
    }
}

private struct Precision: View {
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
                    PanelHeading(title: axis.name, caption: axis.ev ? "Manual offset in EV" : "Manual offset")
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
                if axis == .paper {
                    Text("More exposure darkens the print.").font(.caption).foregroundStyle(Color.silver)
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
                .frame(width: 48, height: 48).background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        }.accessibilityLabel(direction > 0 ? "Add one hundredth" : "Subtract one hundredth")
    }
}
