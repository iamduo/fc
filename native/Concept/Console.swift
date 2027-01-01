import SwiftUI

struct StockBay: View {
    @ObservedObject var m: Studio
    @State private var showing = false
    @State private var showUnderReview = false
    var stock: Stock { .active(m.edit) }

    private func cartridgeGrid(_ items: [Stock]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: 4), spacing: 8) {
            ForEach(items) { item in
                Button {
                    m.edit.setStock(item.id)
                    m.changed()
                } label: {
                    VStack(spacing: 8) {
                        Cartridge(stock: item)
                        Text(item.name).font(.system(size: 11, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.82)
                    }.frame(width: 96, height: 112)
                        .background(stock == item ? Color.black.opacity(0.07) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay {
                            if stock == item {
                                RoundedRectangle(cornerRadius: 8).strokeBorder(Field.ink, lineWidth: 1.5)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(stock == item ? .isSelected : [])
            }
        }
    }

    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 15) {
                Cartridge(stock: stock)
                VStack(alignment: .leading, spacing: 6) {
                    Engraving("Film stock").foregroundStyle(Field.secondary)
                    HStack(spacing: 6) {
                        Text(stock.name).font(Field.title).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.72)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                    }
                    if m.edit.isDigital {
                        Text(m.edit.material == "natural" ? "Natural 2D" : "sRGB").font(Field.data)
                    } else {
                        let review = stock.underReview ? " · Under review" : ""
                        let filter = m.edit.lens
                        let gate = m.edit.one_light == true ? " · One-light" : ""
                        let slide = m.edit.material == "reversal"
                        let process = slide ? (m.edit.outputBadge ?? stock.process) : stock.process
                        let output = slide ? "" : m.edit.outputBadge.map { " · " + $0 } ?? ""
                        Text("\(process) · \(Int(m.edit.finish.gate_mm)) mm" + review + (filter.map { " · " + $0.rawValue } ?? "") + gate + output)
                            .font(.system(size: 12)).foregroundStyle(Field.secondary)
                            .lineLimit(1).minimumScaleFactor(0.84)
                    }
                }
                Spacer(minLength: 0)
            }.frame(height: 94).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Change stock, film format or filter")
        .popover(isPresented: $showing, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Film stock").font(Field.title)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        cartridgeGrid(Stock.released)
                        Divider()
                        Button { showUnderReview.toggle() } label: {
                            HStack {
                                Engraving("Under Review (\(Stock.underReviewList.count))").foregroundStyle(Field.secondary)
                                Spacer()
                                Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Field.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if showUnderReview {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Stock.underReviewSubgroups, id: \.0) { category, items in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Engraving("\(category.title) (\(items.count))").foregroundStyle(Field.secondary.opacity(0.8))
                                        cartridgeGrid(items)
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 356)
                .onAppear {
                    if stock.underReview { showUnderReview = true }
                }
                Divider()
                AutoExposureControl(m: m)
                if !m.edit.isDigital {
                    Picker("Film format", selection: Binding(get: { m.edit.finish.gate_mm }, set: {
                        m.edit.finish.gate_mm = $0
                        m.changed()
                    })) {
                        ForEach([16, 36, 56, 90], id: \.self) { mm in Text("\(mm) mm").tag(Double(mm)) }
                    }.pickerStyle(.segmented)
                        .help("Larger formats make the grain finer and narrow the halos.")
                    HStack {
                        Text("Lab balance").font(.system(size: 12, weight: .medium))
                        Spacer()
                        if !m.isRaw { Text("Requires RAW").font(.caption).foregroundStyle(.secondary) }
                    }
                    Picker("Lab balance", selection: Binding(get: { m.edit.one_light == true }, set: {
                        m.edit.one_light = $0 ? true : nil
                        m.changed()
                    })) {
                        Text("Balanced").tag(false)
                        Text("One-light").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).disabled(!m.isRaw)
                        .help("Balanced uses camera white balance and lab print timing. One-light feeds raw scene light straight to the film (RAW only).")
                    if m.edit.material == "negative" {
                        Text("Output").font(.system(size: 12, weight: .medium))
                        Picker("Output", selection: Binding(get: { m.edit.effectivePaper ?? "endura" }, set: {
                            m.edit.paper = ($0 == m.edit.defaultPaper) ? nil : $0
                            m.changed()
                        })) {
                            ForEach(outputOptions, id: \.0) { code, title in
                                Text(title).tag(code)
                            }
                        }.labelsHidden().pickerStyle(.segmented)
                            .help("Output stage for color negatives: Portra Endura, Fujifilm Crystal Archive Type II, Kodak 2383 theatrical print, or ISO 5-3 Status M lab scan.")
                    } else if m.edit.material == "reversal" {
                        HStack {
                            Text("Slide view").font(.system(size: 12, weight: .medium))
                            Spacer()
                            SlideViewPicker(selection: m.slideViewSelection).frame(width: 220)
                        }
                    }
                    SpectralFilters(
                        mounted: Binding(get: { m.edit.lens }, set: {
                            m.edit.lens = $0
                            m.changed()
                        }),
                        stockID: m.edit.stockID
                    ) {
                        if let photo = m.filterProof {
                            Image(nsImage: photo).resizable().scaledToFill()
                        }
                    }
                    .padding(10).background(Field.glass, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.white).environment(\.colorScheme, .dark)
                }
                HStack {
                    Text(m.edit.outputCaption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { showing = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 448)
        }
    }
}

struct LabControl: View {
    @ObservedObject var m: Studio
    @State private var showing = false
    var state: String {
        guard m.edit.assist else { return "Manual" }
        if m.shadowTradeoff { return "Try test strips" }
        return ["hold": "Held", "apply": "Adjusted", "abstain": "No change"][m.status] ?? "Reading…"
    }
    var assist: Binding<Bool> {
        Binding(get: { m.edit.assist }, set: {
            m.edit.assist = $0
            if !$0 { m.picking = false }
            m.changed()
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showing.toggle() } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("Lab Tech").font(.system(size: 15, weight: .semibold))
                        Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold))
                    }
                    Text(state).font(.system(size: 12)).foregroundStyle(Field.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Read the decision, set intent or mark a subject")
                .popover(isPresented: $showing, arrowEdge: .top) { details }
            Button { assist.wrappedValue.toggle() } label: {
                HStack(spacing: 8) {
                    ZStack(alignment: m.edit.assist ? .trailing : .leading) {
                        Capsule().fill(Field.ink).frame(width: 40, height: 21)
                            .shadow(color: .white.opacity(0.7), radius: 0.5, y: 1)
                        Circle().fill(m.edit.assist ? Field.orange : Field.silver)
                            .frame(width: 17, height: 17).padding(2)
                    }
                    Engraving(m.edit.assist ? "On" : "Off")
                }.frame(height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Lab Tech").accessibilityValue(m.edit.assist ? "On" : "Off")
                .help("Toggle Lab Tech")
        }
    }
    var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Lab Tech", isOn: assist).font(Field.title).toggleStyle(.switch)
            if m.edit.assist {
                Picker("Intent", selection: Binding(get: { m.edit.intent }, set: {
                    m.edit.intent = $0
                    m.changed()
                })) {
                    ForEach(intents, id: \.0) { intent in Text(intent.1).tag(intent.0) }
                }
                HStack {
                    Button(m.edit.subject == nil ? "Mark subject" : "Move subject") {
                        showing = false
                        if m.mode != "current" { m.setMode("current") }
                        m.picking = true
                    }
                    if m.edit.subject != nil {
                        Button("Clear") { m.edit.subject = nil; m.changed() }
                    }
                    Spacer()
                    Text(m.subjectText).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text(state).font(.headline)
                Text(m.decision).fixedSize(horizontal: false, vertical: true)
                if m.status == "apply" {
                    Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
                        GridRow { Text(""); Text("Yours"); Text("Lab"); Text("Total") }.foregroundStyle(.secondary)
                        ForEach(AxisControl.allCases, id: \.self) { axis in
                            if let key = axis.key, axis.available(m.edit.material), let total = m.values[key] {
                                GridRow {
                                    Text(axis.rawValue)
                                    Text(axis.label(axis.read(m.edit)))
                                    Text(axis.label(total - axis.read(m.edit)))
                                    Text(axis.label(total)).bold()
                                }
                            }
                        }
                    }.font(Field.data).opacity(m.waiting ? 0.55 : 1)
                }
                if m.shadowTradeoff {
                    Text("Lifting the subject may cost bright detail.")
                    Button("Compare test strips") { showing = false; m.setMode("strips") }
                }
            } else {
                Text("Only your settings shape this edit.")
            }
        }.padding(20).frame(width: 332)
    }
}

struct Console: View {
    @ObservedObject var m: Studio
    @State private var selected = AxisControl.film
    @State private var finish = false
    var axis: AxisControl { selected.available(m.edit.material) ? selected : .film }
    var value: Binding<Double> {
        let control = axis
        return Binding(get: { control.read(m.edit) }, set: { input in
            var edit = m.edit
            control.write(input, to: &edit)
            guard edit != m.edit else { return }
            m.edit = edit
            m.changed(slow: true)
        })
    }

    func key(_ name: String, active: Bool, menu: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(name).font(Field.label).lineLimit(1).minimumScaleFactor(0.84)
                    .overlay(alignment: .leading) {
                        if active { Pilot().offset(x: -12) }
                    }
                if menu {
                    Image(systemName: "chevron.up").font(.system(size: 9, weight: .semibold))
                }
            }.foregroundStyle(active ? Field.ink : Field.secondary)
                .frame(maxWidth: .infinity, minHeight: Field.key).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
    var selector: some View {
        HStack(spacing: 0) {
            ForEach(AxisControl.allCases, id: \.self) { control in
                if control.key != nil && control.available(m.edit.material) {
                    key(control.rawValue, active: control == axis) { selected = control }
                        .help(control == .paper ? "More paper exposure darkens the print" : "Adjust \(control.rawValue.lowercased())")
                }
            }
            if !m.edit.isDigital {
                key(axis.key == nil ? axis.rawValue : "Finish", active: axis.key == nil, menu: true) {
                    finish.toggle()
                }.popover(isPresented: $finish, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(AxisControl.allCases.filter { $0.key == nil }, id: \.self) { control in
                            Button { selected = control; finish = false } label: {
                                HStack {
                                    Text(control.rawValue)
                                    Spacer()
                                    Text(control.label(control.read(m.edit))).font(Field.data)
                                }.frame(height: 26).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(14).frame(width: 186)
                }
            }
        }
    }
    var display: some View {
        HStack(spacing: 0) {
            Scale(axis: axis, value: value)
            Rectangle().fill(Field.gray(61)).frame(width: 1, height: 36)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(axis.label(value.wrappedValue)).font(Field.figure).tracking(-1.4)
                    .lineLimit(1).minimumScaleFactor(0.78)
                if !axis.unit.isEmpty { Text(axis.unit).font(Field.data).foregroundStyle(Field.silver) }
            }.frame(width: 117, alignment: .center)
                .help("Manual setting. Double-click the dial to restore the default.")
            if let id = axis.key {
                let locked = m.edit.locks.contains(id)
                Button { m.lock(id) } label: {
                    Image(systemName: locked ? "lock.fill" : "lock.open")
                        .frame(width: 27, height: 36).contentShape(Rectangle())
                        .foregroundStyle(locked ? Field.lamp : Field.silver)
                }.buttonStyle(.plain).disabled(m.waiting)
                    .help(locked ? "Allow Lab Tech to change this setting" : "Pin the total across stocks")
                    .accessibilityLabel(locked ? "Unlock \(axis.rawValue)" : "Lock \(axis.rawValue)")
            }
        }.padding(.horizontal, 10).frame(height: 66).foregroundStyle(.white)
            .background(Recess(radius: 10))
    }
    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.width < 1170
            HStack(spacing: tight ? 14 : 26) {
                StockBay(m: m).frame(width: tight ? 208 : 238)
                Seam().frame(height: 86)
                VStack(spacing: 6) { display; selector }
                Dial(axis: axis, value: value).id(axis)
                Seam().frame(height: 86)
                LabControl(m: m).frame(width: tight ? 98 : 120)
            }.padding(.horizontal, tight ? 20 : 36)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 158)
        .onChange(of: m.edit.material) { _, material in
            if !selected.available(material) { selected = .film }
        }
        .background {
            // Keep nudges available after a mouse click moves focus off the dial.
            ForEach([false, true], id: \.self) { fine in
                let step = fine ? 0.01 : axis.step
                Button("Decrease \(axis.rawValue)") { value.wrappedValue -= step }
                    .keyboardShortcut(.leftArrow, modifiers: fine ? [.shift] : [])
                Button("Increase \(axis.rawValue)") { value.wrappedValue += step }
                    .keyboardShortcut(.rightArrow, modifiers: fine ? [.shift] : [])
            }.opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
