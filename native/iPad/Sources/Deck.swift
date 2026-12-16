import SwiftUI

struct Deck: View {
    let session: Session
    let layout: Layout
    @Binding var zoom: Zoom
    let viewport: CGSize
    @State private var films = false
    @State private var lab = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        if layout.stacked {
            VStack(spacing: 4) {
                VisualScale(session: session, layout: layout)
                Rectangle().fill(Color.rule).frame(height: 0.5)
                HStack(spacing: 0) {
                    stock
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !layout.compact { inspection.padding(.trailing, 20) }
                    divider.frame(height: 52)
                    readout.frame(width: layout.compact ? layout.width * 0.48 : min(425, layout.width * 0.5))
                }
                .frame(height: layout.compact ? 84 : 82)
            }.padding(.horizontal, layout.margin)
        } else {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: layout.short ? 4 : 18) {
                    stock
                    inspection
                }
                .padding(.leading, layout.margin).padding(.trailing, 8)
                .frame(width: layout.stock, alignment: .leading)
                divider
                VisualScale(session: session, layout: layout).padding(.horizontal, layout.gutter)
                divider
                readout.frame(width: layout.lab)
            }.padding(.top, layout.short ? 0 : 3)
        }
    }

    var divider: some View {
        Rectangle().fill(Color.rule).frame(width: 1, height: layout.stacked ? 52 : min(138, layout.tileHeight + 58))
    }

    var stock: some View {
        Button { films = true } label: {
            HStack(spacing: 11) {
                Rectangle().fill(Color.marker).frame(width: 3.5, height: layout.compact ? 43 : 54)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Text(session.stock.name)
                            .font(.system(size: layout.compact ? 17 : max(20, layout.type * 1.35), weight: .semibold))
                            .tracking(-0.55)
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .medium))
                    }
                    Text(session.stock.id == "neutral" ? "sRGB" : session.stock.family + String(format: "  /  %.0f mm", session.edit.finish.gate_mm) + (session.stock.slide && session.edit.filter ? "  81C" : ""))
                        .font(.system(size: layout.compact ? 11 : 13, design: .monospaced))
                        .foregroundStyle(Color.silver)
                }
            }.lineLimit(1).minimumScaleFactor(0.68)
                .padding(.trailing, 9).frame(minHeight: 58).contentShape(Rectangle())
        }
        .accessibilityIdentifier("stocks")
        .popover(isPresented: $films) {
            StockList(session: session)
                .presentationCompactAdaptation(.popover)
        }
    }

    var inspection: some View {
        let port = Viewport(size: viewport, aspect: session.frame.aspect)
        let space = port.split(session.detailVisible)
        return HStack(spacing: 4) {
            Button { zoom = Zoom() } label: {
                Text("Fit").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.foregroundStyle(zoom.factor == 1 && !zoom.showingPixels ? Color.white : .silver)
            Button {
                zoom.actual(session.point, port: port.primary(space), pixels: CGFloat(session.frame.width), scale: scale)
            } label: {
                Text("1:1").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.foregroundStyle(zoom.showingPixels ? Color.white : .silver).accessibilityLabel("Actual proof pixels")
            if port.split(true) != .none {
                Button { session.detailVisible = space == .none } label: {
                    Image(systemName: "rectangle.split.2x1")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(space == .none ? Color.silver : .marker)
                .accessibilityLabel("Detail")
                .accessibilityAddTraits(space == .none ? [] : .isSelected)
            }
            if zoom.factor > 1 && !layout.stacked && layout.stock > 220 {
                Text(String(format: "%.1f×", zoom.factor))
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.silver)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }.font(.system(size: 15, weight: .medium))
    }

    var readout: some View {
        let inline = layout.stacked && !layout.compact
        let arrangement = inline ? AnyLayout(HStackLayout(spacing: 26)) : AnyLayout(VStackLayout(alignment: .leading, spacing: layout.compact ? 0 : 8))
        return arrangement {
            Button { lab = true } label: {
                HStack(spacing: 10) {
                    Text("Lab Tech").font(.system(size: layout.compact ? 14 : max(16, layout.type * 1.1), weight: .semibold))
                    Circle().fill(session.edit.assisted ? Color.marker : .clear)
                        .overlay(Circle().strokeBorder(session.edit.assisted ? Color.clear : .silver, lineWidth: 1))
                        .frame(width: 11, height: 11)
                    if !session.edit.assisted { Text("Off").font(.caption).foregroundStyle(Color.silver) }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("lab")
            .accessibilityValue(session.edit.assisted ? "On" : "Off")
            Button { lab = true } label: {
                let axis = session.axis
                let values = session.live
                HStack(spacing: 4) {
                    figure("Manual", values.offset(axis))
                    Spacer(minLength: 2)
                    figure("Lab", values.contribution(axis, session.stock))
                    Spacer(minLength: 2)
                    figure("Total", values.total(axis, session.stock), true)
                }.frame(minHeight: 46).contentShape(Rectangle())
            }
        }
        .padding(.leading, layout.compact ? 12 : layout.gutter)
        .padding(.trailing, layout.stacked ? 0 : layout.gutter)
        .padding(.bottom, layout.stacked ? 0 : 18)
        .popover(isPresented: $lab) {
            LabPanel(session: session).presentationCompactAdaptation(.popover)
        }
    }

    func figure(_ title: String, _ n: Double, _ total: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: layout.compact ? 4 : 7) {
            Text(title).font(.system(size: layout.compact ? 11 : max(12, layout.type * 0.84))).foregroundStyle(Color.silver)
            Text(session.axis.label(n, unit: total && !layout.compact))
                .font(.system(size: layout.compact ? 12 : max(14, layout.type * 0.99),
                              weight: total ? .semibold : .regular, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.78)
                .overlay(alignment: .bottom) {
                    if total { Rectangle().fill(Color.marker).frame(height: 2.5).offset(y: 7) }
                }
        }
    }
}

struct LabPanel: View {
    let session: Session
    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Lab Tech", isOn: Binding(get: { session.edit.assisted }, set: { enabled in
                session.update { $0.assisted = enabled }
            })).font(.title3.weight(.semibold))
            Text(session.edit.assisted ? session.stock.reason : "Only your manual settings are active.")
                .font(.subheadline).foregroundStyle(Color.silver).fixedSize(horizontal: false, vertical: true)
            Divider()
            Picker("Intent", selection: Binding(get: { session.edit.intent }, set: { intent in
                session.update { $0.intent = intent; $0.assisted = true }
            })) {
                ForEach(Intent.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.menu).labelsHidden()
                .frame(maxWidth: .infinity, alignment: .trailing)
                .overlay(alignment: .leading) { Text("Intent") }
            HStack {
                Text(session.stock.decision?.source == "face" ? "Faces" :
                        (session.edit.subject == nil ? "Scene" : "Selected area"))
                Spacer()
                Button(session.edit.subject == nil ? "Meter at brackets" : "Clear selection") {
                    if session.edit.subject == nil { session.selectSubject() }
                    else { session.update { $0.subject = nil } }
                }.foregroundStyle(Color.marker).frame(minHeight: 40)
            }.disabled(!session.edit.assisted)
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Setting").gridColumnAlignment(.leading)
                    Text("Manual")
                    Text("Lab")
                    Text("Total")
                    Color.clear.frame(width: 44, height: 1)
                }.foregroundStyle(Color.silver).font(.caption)
                ForEach(session.stock.controls) { c in
                    let active = session.axis == c
                    let locked = session.edit.pins.contains(c)
                    GridRow {
                        Text(c.name).foregroundStyle(active ? Color.marker : .white)
                        Text(c.label(session.edit.offset(c)))
                        Text(c.label(session.edit.contribution(c, session.stock)))
                        Text(c.label(session.edit.total(c, session.stock))).bold()
                        Button { session.pin(c) } label: {
                            Image(systemName: locked ? "lock.fill" : "lock.open")
                                .foregroundStyle(locked ? Color.marker : .silver)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.disabled(session.edit.assisted && session.stock.decision == nil)
                        .accessibilityLabel("\(locked ? "Unlock" : "Lock") \(c.name) total")
                    }.font(.system(size: 14).monospacedDigit())
                }
            }.lineLimit(1).minimumScaleFactor(0.72)
            Divider()
            Text("Lock a total to keep it when you change film.").font(.footnote).foregroundStyle(Color.silver)
        }
        .padding(22)
        }.frame(idealWidth: 390, idealHeight: session.stock.paper ? 512 : 470)
        .tint(.marker)
    }
}

private struct StockList: View {
    let session: Session
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Film stock").font(.title3.weight(.semibold)).padding(.bottom, 8)
                ForEach(Array(session.frame.stocks.enumerated()), id: \.offset) { index, item in
                    Button {
                        session.update { $0.index = index }
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            session.printView(stock: item).aspectRatio(session.printView().aspect, contentMode: .fill)
                                .frame(width: 82, height: 56).clipped()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).font(.body.weight(.medium))
                                Text(item.family).font(.caption).foregroundStyle(Color.silver)
                            }
                            Spacer()
                            if session.edit.index == index { Image(systemName: "checkmark").foregroundStyle(Color.marker) }
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier(item.id)
                }
            }.padding(20)
        }.frame(idealWidth: 332, idealHeight: 538)
    }
}
