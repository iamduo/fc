import SwiftUI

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
                .presentationCompactAdaptation(.popover)
        }
    }

    var controls: some View {
        HStack(spacing: 0) {
            ForEach(session.stock.controls) { c in
                let active = c == session.axis
                let stacked = layout.stripWidth < 535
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
                            Text(c.label(session.live.offset(c), unit: c == .exposure && layout.stripWidth > 612))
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
        }
    }

    func tile(_ p: CGPoint) -> Int? {
        guard p.x >= 0, p.x <= layout.stripWidth, p.y >= -8, p.y <= layout.tileHeight + 8 else { return nil }
        return min(4, Int(p.x * 5 / layout.stripWidth))
    }

    var crops: some View {
        let choices = session.choices
        let port = Viewport(size: .zero, aspect: session.printView().aspect)
        let crop = port.crop(point: session.point, tileAspect: layout.tileAspect)
        return HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                let trial = session.variant(choices[i], axis: session.axis)
                PrintView(frame: trial.frame, stock: trial.stock, edit: trial.edit, crop: crop)
                    .frame(width: layout.tileWidth, height: layout.tileHeight)
                    .clipped()
                    .overlay {
                        if let value = session.audition, abs(value - choices[i]) < 0.005 {
                            Rectangle().strokeBorder(Color.marker, lineWidth: 2)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("proof-\(i)")
                    .accessibilityLabel("\(session.axis.name) \(session.axis.label(choices[i], unit: true))")
                    .accessibilityAddTraits(.isButton)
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

    func caption(_ delta: Double, end: Bool) -> String {
        if abs(delta) < 0.001 { return layout.compact ? "Now" : "Current" }
        let text = String(format: "%+.2f", delta).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return text + (end && session.axis.ev && !layout.compact ? " EV" : "")
    }

    var ruler: some View {
        let choices = session.choices
        let left = layout.tileWidth / 2
        let travel = layout.stripWidth - left * 2
        let span = choices[4] - choices[0]
        let current = session.current
        let active = session.audition ?? current
        let x = left + travel * ((active - choices[0]) / span)
        func value(_ gesture: DragGesture.Value) -> Double {
            let fraction = min(1, max(0, (gesture.location.x - left) / travel))
            return choices[0] + fraction * span
        }
        return Canvas { ctx, _ in
            for i in -3...35 {
                let position = left + travel * CGFloat(i) / 32
                let major = i.isMultiple(of: 8)
                let h: CGFloat = major ? 13 : (i.isMultiple(of: 4) ? 9 : 6)
                ctx.fill(Path(CGRect(x: position - 0.5, y: 9, width: 1, height: h)),
                         with: .color(.white.opacity(major ? 0.94 : 0.5)))
                if major {
                    let delta = choices[i / 8] - current
                    let text = Text(caption(delta, end: i == 32))
                        .font(.system(size: layout.compact ? 11 : 13, weight: abs(delta) < 0.001 ? .medium : .regular))
                        .foregroundStyle(abs(delta) < 0.001 ? Color.white : .silver)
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
        .accessibilityLabel(session.axis.name + " ruler")
        .accessibilityValue(session.axis.label(active, unit: true))
        .accessibilityAdjustableAction { direction in session.nudge(direction == .increment ? 0.01 : -0.01) }
    }
}

private struct Precision: View {
    let session: Session
    let axis: Control
    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""

    var numeric: Double? {
        guard let n = Double(entry.replacingOccurrences(of: ",", with: ".")),
              n.isFinite, abs(n) <= axis.limit else { return nil }
        return n
    }
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(axis.name).font(.headline)
                Spacer()
                Button("Apply") {
                    guard let numeric else { return }
                    session.activate(axis)
                    session.preview(numeric)
                    session.apply()
                    dismiss()
                }.disabled(numeric == nil)
            }
            HStack {
                step(-1)
                TextField("Offset", text: $entry)
                    .font(.title2.monospacedDigit()).multilineTextAlignment(.center)
                    .keyboardType(.numbersAndPunctuation)
                step(1)
            }
            if axis == .paper { Text("More exposure darkens the print.").font(.caption) }
            Divider()
            HStack {
                Button("Zero") { entry = "0.00" }
                Spacer()
                Button(session.edit.pins.contains(axis) ? "Unlock total" : "Lock total") {
                    session.pin(axis)
                    dismiss()
                }
            }
        }.frame(width: 248).padding(22)
            .onAppear { entry = String(format: "%.2f", session.edit.offset(axis)) }
    }
    func step(_ direction: Double) -> some View {
        Button {
            let next = axis.bounded((numeric ?? 0) + direction * 0.01, from: session.edit.offset(axis))
            entry = String(format: "%.2f", next)
        } label: {
            Image(systemName: direction > 0 ? "plus" : "minus").frame(width: 44, height: 44)
        }.accessibilityLabel(direction > 0 ? "Add one hundredth" : "Subtract one hundredth")
    }
}
