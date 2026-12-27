import SwiftUI

let accent = FilmIdentity.signal
let graphite = Color(.sRGB, red: 0.067, green: 0.069, blue: 0.073)
let silver = Color(white: 0.77)
let hairline = Color.white.opacity(0.26)

struct DeckLayout {
    let width: CGFloat
    let height: CGFloat
    var font: CGFloat { min(19.5, max(13, width / 79)) }
    var gap: CGFloat { min(36, max(14, (width - 660) / 24)) }
    var stock: CGFloat { min(276, max(188, width * 0.18)) }
    var lab: CGFloat { min(336, max(244, width * 0.216)) }
    var middle: CGFloat { width - stock - lab - 2 * gap - 2 }
    var strip: CGFloat { min(94, max(54, min(height * 0.086, middle / 9.7))) }
    var aspect: CGFloat { (middle - 8) / (5 * strip) }
    var deck: CGFloat { strip + 78 + font * 2.4 }
}

struct FilmControl: View {
    @ObservedObject var m: Studio
    let layout: DeckLayout
    @ViewState private var show = false

    var name: String { m.edit.versionedName }
    private var diverged: Bool {
        guard let id = m.currentID, let roll = m.currentRoll else { return false }
        return m.library.frames[id]?.follows(roll) == false
    }
    var description: String {
        let review = m.edit.isUnderReview ? " · Under review" : ""
        let lens = m.edit.material != "neutral" ? m.edit.lens.map { " · " + $0.rawValue } ?? "" : ""
        let gate = m.edit.one_light == true ? " · One-light" : ""
        let output = m.edit.outputBadge.map { " · " + $0 } ?? ""
        if m.currentRoll != nil {
            return (diverged ? "This frame only" : "Following roll") + review + lens + gate + output
        }
        if m.edit.material == "neutral" { return "sRGB" + gate }
        let family = ["negative": "Negative", "reversal": "Reversal", "instant": "Instant", "original": "Positive"][m.edit.material] ?? ""
        return "\(family)  /  \(Int(m.edit.finish.gate_mm)) mm" + review + lens + gate + output
    }
    func effect(_ property: WritableKeyPath<Edit.Finish, Double>) -> Binding<Double> {
        Binding(get: { m.edit.finish[keyPath: property] }, set: {
            m.edit.finish[keyPath: property] = $0
            m.changed(slow: true)
        })
    }
    private struct FilmSheetKey: Equatable {
        let source: String?
        let edit: Edit
    }
    @ViewState private var proofs: [NSImage] = []
    @ViewState private var proofsKey: FilmSheetKey?
    @ViewState private var detail = false
    @ViewState private var applyRoll = false
    @ViewState private var problem = ""

    private var filmSheetKey: FilmSheetKey {
        var k = m.edit
        k.material = "negative"
        k.slide_stock = "ektachrome100"
        k.negative_stock = nil
        k.instant_stock = nil
        k.paper = nil
        k.virtual = nil
        return FilmSheetKey(source: m.source?.path, edit: k)
    }

    func choose(_ stock: String) {
        if let roll = m.currentRoll, applyRoll {
            m.setDefault(stock, roll: roll)
        } else if let id = m.currentID, m.currentRoll != nil {
            m.setFilm(stock, ids: [id])
        } else {
            m.edit.setStock(stock)
            m.changed()
        }
    }

    var contact: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(applyRoll && m.currentRoll != nil ? "Roll stock" : "Film stock").font(.headline)
                Spacer()
                Picker("View", selection: $detail) {
                    Text("Frame").tag(false)
                    Text("Detail").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 145)
            }
            if let roll = m.currentRoll {
                let rollStockName = selectableStocks.first { $0.0 == roll.stockID }?.1 ?? roll.stockID
                let overrides = roll.frames.filter { m.library.frames[$0]?.follows(roll) == false }
                let linked = roll.frames.count - overrides.count
                Picker("Scope", selection: $applyRoll) {
                    Text("This frame").tag(false)
                    Text("Roll default").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
                if applyRoll {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(linked) linked · \(overrides.count) individual. Each frame keeps its adjustments.")
                            .font(.caption).foregroundStyle(silver)
                        if !overrides.isEmpty {
                            Button("Apply \(rollStockName) to all \(roll.frames.count) frames") {
                                m.relink(overrides, to: roll)
                            }
                            .buttonStyle(.bordered).controlSize(.small).tint(accent)
                        }
                    }
                } else if let id = m.currentID, diverged {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Button("Use roll stock · \(rollStockName)") {
                                m.relink([id], to: roll)
                            }.buttonStyle(.bordered).controlSize(.small)
                            if m.edit.canBeRollStock && m.edit.stockID != roll.stockID {
                                Button("Make roll default") {
                                    m.makeRollDefault(m.edit.stockID, for: roll, including: id)
                                }.buttonStyle(.bordered).controlSize(.small).tint(accent)
                            }
                        }
                    }
                }
            }
            if m.edit.virtual == nil && (!applyRoll || m.currentRoll == nil) {
                StockVersionPicker(versions: m.edit.versions) { version in
                    m.edit.selectVersion(version)
                    m.changed()
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(stockGroups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.0.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(silver)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(group.1, id: \.0) { choice in
                                    let i = selectableStocks.firstIndex { $0.0 == choice.0 } ?? 0
                                    let active = (applyRoll && m.currentRoll != nil)
                                        ? m.currentRoll?.stockID == choice.0
                                        : (m.edit.virtual == nil && m.edit.stockID == choice.0)
                                    Button { choose(choice.0) } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            ZStack {
                                                Color.white.opacity(0.04)
                                                if proofs.indices.contains(i) {
                                                    if detail { LinkedCrop(image: proofs[i], point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5)) }
                                                    else { Image(nsImage: proofs[i]).resizable().scaledToFit() }
                                                }
                                            }.frame(height: 76)
                                                .overlay { if active { ProofOutline() } }
                                            Text(choice.1).font(.caption).lineLimit(1).minimumScaleFactor(0.82)
                                                .foregroundStyle(active ? accent : .white)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                                }
                            }
                        }
                    }
                }.padding(.trailing, 4)
            }.frame(maxHeight: 460)
            if !problem.isEmpty { Text(problem).foregroundStyle(accent).font(.caption) }
        }.frame(width: 300)
        .task(id: filmSheetKey) {
            let target = filmSheetKey
            if proofsKey == target && proofs.count == selectableStocks.count { return }
            do {
                try await Task.sleep(for: .milliseconds(45))
                let images = try await m.filmFrames()
                if !Task.isCancelled {
                    proofs = images
                    proofsKey = target
                    problem = ""
                }
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    var options: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("Film finish").font(.headline)
                Spacer()
                Button("Reset") {
                    let prevKey = m.edit.scanStorageKey
                    m.edit.finish = Edit.Finish()
                    m.edit.lens = nil
                    m.edit.one_light = nil
                    m.edit.paper = nil
                    if m.edit.material == "reversal" { m.edit.slide_view = "lightbox" }
                    m.edit.stock_grain = nil
                    m.edit.switchScanOutput(from: prevKey)
                    m.changed()
                }
            }
            if m.edit.material != "neutral" {
                SpectralFilters(
                    mounted: Binding(get: { m.edit.lens }, set: {
                        m.edit.lens = $0
                        m.changed()
                    }),
                    stockID: m.edit.stockID
                ) {
                    if let photo = m.filterProof {
                        LinkedCrop(image: photo, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                    }
                }
                Divider()
                HStack {
                    Text("Lab balance")
                    Spacer()
                    if !m.isRaw {
                        Text("Requires RAW").font(.caption).foregroundStyle(silver)
                    }
                }
                Picker("Lab balance", selection: Binding(get: { m.edit.one_light == true }, set: {
                    m.edit.one_light = $0 ? true : nil
                    m.changed()
                })) {
                    Text("Balanced").tag(false)
                    Text("One-light").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(height: 26).disabled(!m.isRaw)
                    .help("Balanced uses camera white balance and lab print timing. One-light feeds raw scene light straight to the film with no balance correction (RAW only).")
                if m.edit.material == "negative" {
                    Text("Output")
                    Picker("Output", selection: Binding(get: { m.edit.effectivePaper ?? "endura" }, set: {
                        let prevKey = m.edit.scanStorageKey
                        m.edit.paper = ($0 == m.edit.defaultPaper) ? nil : $0
                        m.edit.switchScanOutput(from: prevKey)
                        m.changed()
                    })) {
                        ForEach(outputOptions, id: \.0) { code, title in
                            Text(title).tag(code)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 26)
                        .help("Output stage for color negatives: Portra Endura, Fujifilm Crystal Archive Type II, Kodak 2383 theatrical print, or ISO 5-3 Status M lab scan.")
                } else if m.edit.material == "reversal" {
                    HStack {
                        Text("Slide view")
                        Spacer()
                        SlideViewPicker(selection: m.slideViewSelection).frame(width: 230)
                    }
                }
                Picker("Film format", selection: effect(\.gate_mm)) {
                    ForEach(FilmOptions.gates, id: \.self) { mm in Text("\(mm) mm").tag(Double(mm)) }
                }.labelsHidden().pickerStyle(.segmented).frame(height: 26).help("Larger formats give finer grain and narrower halos.")
                MeterSlider(label: "Grain", value: effect(\.grain), range: 0...2, editing: m.groupDrag)
                if m.edit.material == "reversal" && m.edit.virtual == nil && m.edit.stock_variant == nil && m.edit.versions.supportsStockGrain {
                    Toggle("Stock grain · Experimental", isOn: Binding(get: { m.edit.stock_grain == true }, set: {
                        m.edit.stock_grain = $0 ? true : nil
                        m.changed(slow: true)
                    })).help("Try a grain strength fitted to this slide film. New edits already account for pixel area.")
                }
                if m.edit.stock_variant == nil {
                    MeterSlider(label: "Halation", value: effect(\.halation), range: 0...2, editing: m.groupDrag)
                }
                MeterSlider(label: "Diffusion", value: effect(\.diffusion), range: 0...2, editing: m.groupDrag)
            }
            Divider()
            if !m.myStocks.isEmpty {
                Menu("My Stocks") {
                    ForEach(m.myStocks, id: \.name) { stock in
                        Button(stock.name) { m.useStock(stock) }
                    }
                }
            }
            if let stock = m.edit.virtual {
                HStack {
                    Text(stock.name).lineLimit(1)
                    Spacer()
                    Button("Return to parent") { m.select(m.edit.material) }
                }
            }
            if m.edit.stock_variant != nil {
                Text("Choose a released version to use Stock Lab or halation.").font(.caption).foregroundStyle(silver)
            } else if m.edit.material != "neutral" {
                Button {
                    show = false
                    m.inStockLab = true
                } label: {
                    HStack {
                        Label("Open in Stock Lab…", systemImage: "square.3.layers.3d")
                        Spacer()
                        Text("LABS").font(.caption.monospaced()).foregroundStyle(accent)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled((m.waiting && !m.refining) || !m.error.isEmpty)
            }
            HStack {
                Text(m.edit.outputCaption)
                    .foregroundStyle(silver)
                Spacer()
                Button("Done") { show = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 480).onDisappear { m.groupDrag(false) }
    }
    var body: some View {
        Button { show.toggle() } label: {
            HStack(spacing: 12) {
                StockRule(diverged: diverged).frame(height: layout.font * 3.35)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Text(name).font(.system(size: layout.font * 1.4, weight: .semibold)).tracking(-0.45)
                            .lineLimit(1).minimumScaleFactor(0.70)
                        Image(systemName: "chevron.down").font(.system(size: layout.font * 0.75))
                    }
                    Text(description).font(.system(size: layout.font * 0.86, design: .monospaced))
                        .foregroundStyle(diverged ? accent : silver).lineLimit(1).minimumScaleFactor(0.74)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Choose film stock, format, filter and finish")
            .popover(isPresented: $show, arrowEdge: .top) {
                HStack(alignment: .top, spacing: 0) {
                    contact.padding(20)
                    Divider()
                    options
                }.fixedSize().preferredColorScheme(.dark)
            }
            .onChange(of: show) { _, open in if !open { applyRoll = false } }
    }
}

struct LabReadout: View {
    @ObservedObject var m: Studio
    let axis: Adjustment
    let layout: DeckLayout
    @ViewState private var showing = false
    var assist: Binding<Bool> {
        Binding(get: { m.edit.assist }, set: {
            m.edit.assist = $0
            m.picking = false
            m.changed()
        })
    }
    var state: String {
        if !m.edit.assist { return "Off" }
        return ["apply":"Adjusted", "hold":"Held", "abstain":"No recommendation"][m.status] ?? "Reading…"
    }
    var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Lab Tech", isOn: assist).toggleStyle(.switch).font(.headline)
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
                    Text(m.subjectText).foregroundStyle(silver).font(.caption)
                }
                Divider()
                Text(state).font(.headline)
                Text(m.decision).foregroundStyle(silver).fixedSize(horizontal: false, vertical: true)
                if m.shadowTradeoff {
                    Text("The subject is still in deep shadow. More exposure may lose bright detail.")
                    Button("Compare test strips") { showing = false; m.setMode("strips") }
                }
            } else {
                Text("Only your settings are active.").foregroundStyle(silver)
            }
            Divider()
            Text("Pin totals across films").font(.headline)
            ForEach(Adjustment.allCases, id: \.self) { control in
                if control.available(m.edit) {
                    Toggle(control.title, isOn: Binding(get: { m.edit.locks.contains(control.rawValue) },
                        set: { _ in m.lock(control.rawValue) })).disabled(m.waiting && !m.refining)
                }
            }
        }.padding(20).frame(width: 320)
    }
    func column(_ title: String, _ value: String, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: layout.font * 0.88)).foregroundStyle(silver)
            Rectangle().fill(hairline).frame(height: 0.5)
            Text(value).font(.system(size: layout.font, weight: emphasis ? .semibold : .regular, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.82)
        }.fixedSize(horizontal: true, vertical: false)
    }
    var body: some View {
        let manual = axis.read(m.edit)
        let total = m.values[axis.rawValue] ?? manual
        let pending = (m.waiting && !m.refining) || !m.hasImage || !m.error.isEmpty
        VStack(alignment: .leading, spacing: layout.font * 0.94) {
            HStack(spacing: 12) {
                Button { showing.toggle() } label: {
                    Text("Lab Tech").font(.system(size: layout.font * 1.1, weight: .semibold))
                }.buttonStyle(.plain).help("Decision, intent, subject and locks")
                Button { assist.wrappedValue.toggle() } label: {
                    Circle().fill(m.edit.assist ? accent : Color.clear)
                        .overlay(Circle().strokeBorder(m.edit.assist ? .clear : silver, lineWidth: 1.5))
                        .frame(width: 13, height: 13).frame(width: 22, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Toggle Lab Tech").accessibilityValue(state)
                    .help("Turn Lab Tech \(m.edit.assist ? "off" : "on")")
                if m.shadowTradeoff {
                    Button("Test strips") { m.setMode("strips") }.buttonStyle(.plain).foregroundStyle(accent)
                } else if !m.edit.assist { Text("Off").foregroundStyle(silver) }
            }
            Button { showing.toggle() } label: {
                HStack(spacing: 4) {
                    column("Manual", axis.number(manual))
                    Spacer(minLength: 3)
                    column("Lab", pending ? "—" : axis.number(total - manual))
                    Spacer(minLength: 3)
                    column("Total", pending ? "—" : axis.number(total, units: true), emphasis: true)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("\(axis.title) · \(state). Open Lab Tech for details.")
        }.padding(.bottom, layout.font * 1.7)
            .popover(isPresented: $showing, arrowEdge: .top) { details }
    }
}

struct Parameter: View {
    let axis: Adjustment
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let size: Double
    @ViewState private var precise = false
    @ViewState private var entry = ""
    @FocusState private var focused: Bool

    var locked: Bool { m.edit.locks.contains(axis.rawValue) }
    var selected: Bool { scale.key(m).axis == axis }
    var value: Double { axis.read(m.edit) }
    var input: Double? {
        guard let number = Double(entry.replacingOccurrences(of: ",", with: ".")),
              number.isFinite, abs(number) <= axis.bound else { return nil }
        return number
    }
    var editor: some View {
        VStack(alignment: .leading, spacing: 13) {
            if axis == .film && m.isRaw {
                AutoExposureControl(m: m) { precise = false }
                Divider()
            }
            Text(axis.title + " offset").font(.headline)
            HStack {
                TextField("Value", text: $entry).focused($focused).frame(width: 85)
                Text("±\(axis.bound.formatted())" + axis.unit).foregroundStyle(.secondary)
                Spacer()
                Button("Apply") {
                    if let input { axis.set(input, on: m); precise = false }
                }.keyboardShortcut(.defaultAction).disabled(input == nil)
            }
            if axis == .paper { Text("More exposure darkens the paper.").font(.caption) }
            Divider()
            HStack {
                Button(locked ? "Unlock total" : "Lock total") {
                    m.lock(axis.rawValue)
                    precise = false
                }.disabled(m.waiting && !m.refining)
                Spacer()
                Button("Zero") { axis.set(0, on: m); precise = false }
            }
        }.frame(width: 240).padding(16)
            .onAppear { entry = String(format: "%.2f", value); focused = true }
    }
    var body: some View {
        HStack(spacing: size * 0.62) {
            Button { scale.selected = axis } label: {
                Text(axis.title).font(.system(size: size, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : silver).frame(height: 30).contentShape(Rectangle())
            }.help("Preview \(axis.title.lowercased())").accessibilityAddTraits(selected ? .isSelected : [])
            Button { scale.selected = axis; precise = true } label: {
                HStack(spacing: 3) {
                    if axis == .film && m.isRaw && m.edit.autoExposure {
                        Text("Auto").font(.system(size: size * 0.8, weight: .medium)).foregroundStyle(accent)
                    }
                    if locked { Image(systemName: "lock.fill").font(.system(size: 10)) }
                    Text(axis.number(value, units: axis == .film)).monospacedDigit()
                        .font(.system(size: size, weight: selected ? .semibold : .regular))
                    if axis == .film && m.isRaw && !m.edit.autoExposure {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                    }
                }.foregroundStyle(selected ? accent : silver).frame(height: 30).contentShape(Rectangle())
            }.popover(isPresented: $precise, arrowEdge: .top) { editor }
                .accessibilityLabel(axis == .film && m.isRaw ? "Edit exposure offset and Auto exposure" : "Edit \(axis.title) offset")
                .accessibilityValue(axis.number(value, units: true))
                .help(axis == .film && m.isRaw ? "Auto exposure, manual offset and exposure lock" :
                    "Enter a value, reset, or \(locked ? "unlock" : "lock") the total")
        }.buttonStyle(.plain).lineLimit(1).minimumScaleFactor(0.80)
    }
}
