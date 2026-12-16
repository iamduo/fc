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

    var body: some View {
        VStack(spacing: 0) {
            controls
            crops
            ruler
        }
        .frame(width: layout.stripWidth)
        .onDisappear { session.preview(nil) }
        .onChange(of: sweeping || adjusting) { _, touching in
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
                let stacked = layout.stripWidth < 626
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
                            Text(c.label(session.live.offset(c), unit: c == .exposure && layout.stripWidth > 720))
                                .monospacedDigit()
                        }.foregroundStyle(active ? Color.marker : .silver)
                    }
                    .font(.system(size: layout.compact ? 13 : layout.type, weight: active ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity).frame(height: stacked ? 56 : 48).contentShape(Rectangle())
                }
                .accessibilityIdentifier(c.id)
                .accessibilityHint(active ? "Enter a precise value" : "Select this scale")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Rectangle().fill(Color.rule).frame(width: 1, height: 22).padding(.horizontal, layout.compact ? 2 : 6)
            let narrow = layout.stripWidth < 500
            if narrow {
                Button { session.setFine(!session.fine) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: session.fine ? "minus.magnifyingglass" : "plus.magnifyingglass")
                        Text(session.fine ? "Fine" : "Full").font(.caption.weight(.medium))
                    }.frame(width: 48, height: 52).contentShape(Rectangle())
                }.accessibilityHint(session.fine ? "Show full range" : "Show fine steps")
            } else {
                HStack(spacing: 0) {
                    ForEach([false, true], id: \.self) { fine in
                        PanelOption(title: fine ? "Fine" : "Full", selected: session.fine == fine) {
                            session.setFine(fine)
                        }.accessibilityLabel(fine ? "Fine range" : "Full range")
                    }
                }.frame(width: 96).padding(.bottom, 5)
            }
        }
    }

    func tile(_ p: CGPoint) -> Int? {
        guard p.x >= 0, p.x <= layout.stripWidth, p.y >= -8, p.y <= layout.tileHeight + 8 else { return nil }
        return min(4, Int(p.x * 5 / layout.stripWidth))
    }

    var crops: some View {
        let choices = session.choices
        let port = Viewport(size: .zero, aspect: session.frame.aspect)
        let crop = port.crop(point: session.point, tileAspect: layout.tileAspect)
        return HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                let trial = session.variant(choices[i], axis: session.axis)
                let selected = abs((session.audition ?? session.current) - choices[i]) < 0.005
                PrintView(frame: trial.frame, edit: trial.edit, crop: crop, secondary: true)
                    .frame(width: layout.tileWidth, height: layout.tileHeight)
                    .clipped()
                    .overlay {
                        if selected {
                            Rectangle().strokeBorder(Color.marker, lineWidth: 2)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("proof-\(i)")
                    .accessibilityLabel("\(session.axis.name) \(session.axis.label(choices[i], unit: true))")
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction {
                        session.preview(choices[i])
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
        return Button {
            session.nudge(direction * axis.step)
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color.silver)
                .frame(width: min(44, layout.tileWidth * 0.37), height: 50)
                .contentShape(Rectangle())
        }
        .accessibilityLabel((direction > 0 ? "Increase " : "Decrease ") + axis.name)
        .disabled(abs(next - session.current) < 0.00001)
    }

    var ruler: some View {
        let choices = session.choices
        let left = layout.tileWidth / 2
        let travel = layout.stripWidth - left * 2
        let scale = Ruler(stops: choices)
        let active = session.audition ?? session.current
        let x = left + travel * scale.position(of: active)
        func value(_ gesture: DragGesture.Value) -> Double {
            let fraction = min(1, max(0, (gesture.location.x - left) / travel))
            return scale.value(at: fraction)
        }
        return Canvas { ctx, _ in
            for i in 0...40 {
                let position = left + travel * CGFloat(i) / 40
                let major = i.isMultiple(of: 10)
                let h: CGFloat = major ? 13 : (i.isMultiple(of: 5) ? 9 : 5)
                ctx.fill(Path(CGRect(x: position - 0.5, y: 9, width: 1, height: h)),
                         with: .color(.white.opacity(major ? 0.94 : 0.45)))
                if major {
                    let n = choices[i / 10]
                    let selected = abs(n - active) < 0.005
                    let label = session.axis.label(n)
                    let text = Text(label)
                        .font(.system(size: layout.compact ? 11 : 13, weight: selected ? .semibold : .regular,
                                      design: .monospaced))
                        .foregroundStyle(selected ? Color.marker : .silver)
                    ctx.draw(text, at: CGPoint(x: position, y: 37))
                }
            }
            var diamond = Path()
            diamond.addLines([CGPoint(x: x, y: 0), CGPoint(x: x + 5.5, y: 10),
                              CGPoint(x: x, y: 20), CGPoint(x: x - 5.5, y: 10)])
            diamond.closeSubpath()
            ctx.fill(diamond, with: .color(.marker))
        }
        .frame(height: 52)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($adjusting) { _, state, _ in state = true }
            .onChanged { session.preview(value($0)) }
            .onEnded { session.preview(value($0)); session.apply() })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("ruler")
        .accessibilityLabel(session.axis.name + " ruler")
        .accessibilityValue(session.axis.label(active, unit: true))
        .accessibilityAdjustableAction { direction in session.nudge(direction == .increment ? 0.01 : -0.01) }
        .overlay(alignment: .leading) { step(-1) }
        .overlay(alignment: .trailing) { step(1) }
    }
}

private struct Precision: View {
    let session: Session
    let axis: Control
    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""

    var numeric: Double? {
        guard let n = Double(entry.replacingOccurrences(of: ",", with: ".")), n.isFinite else { return nil }
        // Opening a locked reading must not round the underlying Lab total.
        if n == Double(String(format: "%.2f", session.current)) { return session.current }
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
                    TextField("Offset", text: $entry)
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
                HStack {
                    Button { session.pin(axis); dismiss() } label: {
                        let locked = session.edit.pins.contains(axis)
                        Label(locked ? "Unlock total" : "Lock total", systemImage: locked ? "lock.fill" : "lock.open")
                            .frame(minHeight: 44)
                    }
                    .disabled(numeric != session.current || (session.edit.assisted && session.stock.decision == nil))
                    Spacer()
                    Text("Step  0.01").monospacedDigit().foregroundStyle(Color.silver)
                }.font(.system(size: 14))
                if axis == .paper {
                    Text("More exposure darkens the print.").font(.caption).foregroundStyle(Color.silver)
                }
            }.padding(20)
        }
        .onAppear { set(session.current) }
        .onChange(of: entry) { _, _ in
            session.preview(numeric == session.current ? nil : numeric)
        }
        .onDisappear { session.preview(nil) }
    }

    private func set(_ n: Double) { entry = String(format: "%.2f", n) }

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
