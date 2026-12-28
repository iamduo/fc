import SwiftUI

let accent = FilmIdentity.signal
let graphite = FilmIdentity.surround
let silver = FilmIdentity.silver
let hairline = FilmIdentity.rule

struct DeckLayout {
    let width: CGFloat
    let height: CGFloat
    var font: CGFloat { min(19.5, max(13, width / 79)) }
    var gap: CGFloat { min(36, max(14, (width - 660) / 24)) }
    var stock: CGFloat { min(276, max(204, width * 0.185)) }
    var lab: CGFloat { min(336, max(244, width * 0.216)) }
    var middle: CGFloat { width - stock - lab - 2 * gap - 2 }
    var strip: CGFloat { min(94, max(54, min(height * 0.086, middle / 9.7))) }
    var aspect: CGFloat { (middle - 8) / (5 * strip) }
    var deck: CGFloat { strip + 68 + font * 2.4 }
}

extension DeckLayout {
    var plate: CGFloat { min(408, max(320, width * 0.27)) }
    var proofHeight: CGFloat { min(78, max(48, height * 0.077)) }
    var proofAspect: CGFloat { (plate - 56 - 8) / (5 * proofHeight) }
    var meterSize: CGFloat { min(plate - 48, max(176, height - proofHeight - 423)) }
}

struct FilmControl: View {
    @ObservedObject var m: Studio
    let layout: DeckLayout
    @ViewState private var show = false
    @ViewState private var showUnderReview = false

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
    private var isFilmDefault: Bool {
        m.edit.finish == Edit.Finish() && m.edit.lens == nil && m.edit.one_light != true
            && m.edit.stock_grain != true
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
                StockVersionPicker(versions: m.edit.versions, isRaw: m.isRaw) { version in
                    m.edit.selectVersion(version)
                    m.changed()
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(stockGroups, id: \.0) { group in
                        let isReview = group.0 == "Under Review"
                        VStack(alignment: .leading, spacing: 6) {
                            if isReview {
                                Button { showUnderReview.toggle() } label: {
                                    HStack {
                                        Text("\(group.0.uppercased()) (\(group.1.count))")
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(silver)
                                        Spacer()
                                        Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(silver)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            } else {
                                Text(group.0.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(silver)
                            }
                            if !isReview || showUnderReview {
                                if isReview {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ForEach(underReviewSubgroups, id: \.0) { category, items in
                                            VStack(alignment: .leading, spacing: 6) {
                                                Text("\(category.title.uppercased()) (\(items.count))")
                                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(silver.opacity(0.75))
                                                    .padding(.top, 2)
                                                stockGrid(items)
                                            }
                                        }
                                    }
                                } else {
                                    stockGrid(group.1)
                                }
                            }
                        }
                    }
                }.padding(.trailing, 4)
            }.frame(maxHeight: 460)
            if !problem.isEmpty { Text(problem).foregroundStyle(accent).font(.caption) }
        }.frame(width: 300)
        .onAppear {
            if m.edit.isUnderReview { showUnderReview = true }
        }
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

    private func stockGrid(_ items: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(items, id: \.0) { choice in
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
                            } else if problem.isEmpty {
                                ProgressView().controlSize(.mini)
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

    var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Film settings").font(.headline)
                Spacer()
                Button("Reset") {
                    m.edit.finish = Edit.Finish()
                    m.edit.lens = nil
                    m.edit.one_light = nil
                    m.edit.stock_grain = nil
                    m.changed()
                }
                .buttonStyle(.plain)
                .foregroundStyle(isFilmDefault ? silver.opacity(0.4) : accent)
                .disabled(isFilmDefault)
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
                Hairline()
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
                if let photo = m.filterProof {
                    LinkedCrop(image: photo, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                        .frame(height: 82)
                        .overlay(Rectangle().strokeBorder(hairline, lineWidth: 0.5))
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Film format")
                        Spacer()
                        Text("\(Int(m.edit.finish.gate_mm)) mm")
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(accent)
                    }
                    Picker("Film format", selection: effect(\.gate_mm)) {
                        ForEach(FilmOptions.gates, id: \.self) { mm in Text("\(mm)").tag(Double(mm)) }
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 26).help("Larger formats give finer grain and narrower halos.")
                }
                MeterSlider(label: "Grain", value: effect(\.grain), range: 0...2, editing: m.groupDrag)
                if m.edit.material == "reversal" && m.edit.virtual == nil && m.edit.stock_variant == nil && m.edit.versions.supportsStockGrain {
                    Toggle("Stock grain · Experimental", isOn: Binding(get: { m.edit.stock_grain == true }, set: {
                        m.edit.stock_grain = $0 ? true : nil
                        m.changed(slow: true)
                    })).help("Try a grain strength fitted to this slide film. New edits already account for pixel area.")
                }
                if m.edit.supportsHalation {
                    MeterSlider(label: "Halation", value: effect(\.halation), range: 0...2, editing: m.groupDrag)
                }
                MeterSlider(label: "Diffusion", value: effect(\.diffusion), range: 0...2, editing: m.groupDrag)
            }
            Hairline()
            if !m.myStocks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SmallCap("My Stocks")
                    ForEach(m.myStocks, id: \.self) { stock in
                        HStack(spacing: 8) {
                            Button { m.useStock(stock) } label: {
                                HStack {
                                    Text(stock.name).lineLimit(1)
                                        .foregroundStyle(m.edit.virtual == stock ? accent : .white)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { m.deleteStock(stock) } label: {
                                Image(systemName: "xmark").font(.caption2).foregroundStyle(silver)
                                    .frame(width: 22, height: 22).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Delete \(stock.name)")
                        }
                    }
                }
            }
            if let stock = m.edit.virtual {
                HStack {
                    Text(stock.name).lineLimit(1).foregroundStyle(accent)
                    Spacer()
                    Button("Return to parent") { m.select(m.edit.material) }
                }
            }
            if m.edit.stock_variant != nil {
                Text(m.edit.supportsHalation
                     ? "Choose a released version to use Stock Lab."
                     : "Choose a released version to use Stock Lab or halation.")
                    .font(.caption).foregroundStyle(silver)
            } else if m.edit.material != "neutral" {
                Button {
                    show = false
                    m.inStockLab = true
                } label: {
                    HStack {
                        Label("Open in Stock Lab", systemImage: "square.3.layers.3d")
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
        }.padding(20).frame(width: 460).onDisappear { m.groupDrag(false) }
    }
    var body: some View {
        Button { show.toggle() } label: {
            MaterialBadge(name: name, detail: description, diverged: diverged)
        }.buttonStyle(.plain).help("Choose film stock, format, filters and film settings")
            .popover(isPresented: $show, arrowEdge: .top) {
                HStack(alignment: .top, spacing: 0) {
                    contact.padding(20)
                    Hairline(vertical: true)
                    options
                }.fixedSize().background(FilmIdentity.panel).preferredColorScheme(.dark)
            }
            .onChange(of: show) { _, open in if !open { applyRoll = false } }
    }
}

struct LabReadout: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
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
        return ["apply": "Adjusted", "hold": "Held", "abstain": "No recommendation"][m.status] ?? "Reading…"
    }
    var details: some View {
        let pending = (m.waiting && !m.refining) || !m.hasImage || !m.error.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lab Tech").font(.headline)
                    Text(m.edit.versionedName).font(.caption).foregroundStyle(silver)
                }
                Spacer()
                Toggle("Lab Tech", isOn: assist).labelsHidden().toggleStyle(.switch)
            }
            if m.edit.assist {
                Picker("Intent", selection: Binding(get: { m.edit.intent }, set: {
                    m.edit.intent = $0
                    m.changed()
                })) {
                    ForEach(intents, id: \.0) { intent in Text(intent.1).tag(intent.0) }
                }
                HStack(spacing: 8) {
                    Button(m.edit.subject == nil ? "Mark subject" : "Move subject") {
                        showing = false
                        if m.mode != "current" { m.setMode("current") }
                        m.picking = true
                    }
                    Button("Spot-meter here") {
                        m.spotMeterScalePoint()
                    }.help("Meter at the current inspection brackets")
                    if m.edit.subject != nil {
                        Button("Clear") { m.edit.subject = nil; m.changed() }
                    }
                    Spacer()
                }
                HStack {
                    Text(state).font(.subheadline.weight(.semibold))
                    Spacer()
                    if !m.subjectText.isEmpty { Text(m.subjectText).foregroundStyle(silver).font(.caption) }
                }
                Text(m.decision).font(.callout).foregroundStyle(silver).fixedSize(horizontal: false, vertical: true)
                if m.shadowTradeoff {
                    Text("The subject is still in deep shadow. More exposure may lose bright detail.").font(.caption)
                    Button("Compare test strips") { showing = false; m.setMode("strips") }.foregroundStyle(accent)
                }
            } else {
                Text("Only your manual settings are active.").foregroundStyle(silver)
            }
            Hairline()
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    SmallCap("Control").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                    SmallCap("Manual")
                    SmallCap("Lab")
                    SmallCap("Total")
                    Color.clear.frame(width: 24, height: 14)
                }
                ForEach(Adjustment.allCases.filter { $0.available(m.edit) }, id: \.self) { control in
                    let manual = control.read(m.edit)
                    let total = m.values[control.rawValue] ?? manual
                    let locked = m.edit.locks.contains(control.rawValue)
                    Hairline().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        let target: EditingStage = m.edit.material == "negative" && control != .film ? .output : .develop
                        let calibration = m.edit.material == "reversal" && control != .film
                        Button {
                            showing = false
                            m.selectStage(target, filmCalibration: calibration)
                            scale.select(control, on: m)
                        } label: {
                            Text(control.title(for: m.edit))
                                .foregroundStyle(control == axis && m.stageControls.contains(control) ? accent : .white)
                        }
                        .buttonStyle(.plain)
                        .help(calibration ? "Adjust in Advanced Film Calibration" : "Adjust in \(target.rawValue)")
                        Text(control.number(manual))
                        Text(pending && !locked ? "—" : control.number(total - manual)).foregroundStyle(silver)
                        Text(pending && !locked ? "—" : control.number(total)).fontWeight(.semibold)
                        Button { m.lock(control.rawValue) } label: {
                            Image(systemName: locked ? "lock.fill" : "lock.open")
                                .foregroundStyle(locked ? accent : silver)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(m.waiting && !m.refining)
                            .help("\(locked ? "Unlock" : "Lock") \(control.title(for: m.edit).lowercased()) total across films")
                    }.font(.system(size: 13).monospacedDigit())
                }
            }
            Text("Lock a total to keep it when changing film.").font(.caption).foregroundStyle(silver)
        }.padding(20).frame(width: 420).background(FilmIdentity.panel).preferredColorScheme(.dark)
    }
    func column(_ title: String, _ value: String, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1).foregroundStyle(.black.opacity(0.68))
            Text(value).font(.system(size: 15, weight: emphasis ? .semibold : .regular, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.76)
        }
    }
    var body: some View {
        let manual = axis.read(m.edit)
        let total = m.values[axis.rawValue] ?? manual
        let pending = (m.waiting && !m.refining) || !m.hasImage || !m.error.isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { showing.toggle() } label: {
                    HStack(spacing: 7) {
                        Text("Lab Tech").font(.system(size: 20, weight: .medium)).tracking(-0.6)
                        Image(systemName: "chevron.down").font(.caption)
                        Spacer(minLength: 4)
                        Text(state).font(.system(size: 12)).foregroundStyle(.black.opacity(0.72))
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(height: 38).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Decision, intent, subject and locks")
                if m.shadowTradeoff {
                    Button { m.setMode("strips") } label: { Image(systemName: "exclamationmark.triangle") }
                        .buttonStyle(.plain).accessibilityLabel("Test strips").help("Compare test strips")
                }
                Button { assist.wrappedValue.toggle() } label: {
                    LabLamp(active: m.edit.assist, diameter: 40).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("Toggle Lab Tech").accessibilityValue(state)
                    .help("Turn Lab Tech \(m.edit.assist ? "off" : "on")")
            }
            Rectangle().fill(.black.opacity(0.2)).frame(height: 1)
            if m.stageControls.isEmpty {
                Button { showing.toggle() } label: {
                    Label("Film metering", systemImage: "scope").frame(height: 34)
                }.buttonStyle(.plain).help("Both views use the same film exposure and calibration.")
            } else {
                Button { showing.toggle() } label: {
                    HStack(spacing: 4) {
                        column("Manual", axis.number(manual))
                        Spacer(minLength: 3)
                        column("Lab", pending ? "—" : axis.number(total - manual))
                        Spacer(minLength: 3)
                        column("Total", pending ? "—" : axis.number(total, units: true), emphasis: true)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("\(axis.title(for: m.edit)) · \(state). Open Lab Tech for details.")
            }
        }.foregroundStyle(.black)
        .popover(isPresented: $showing, arrowEdge: .top) { details }
    }
}

struct Parameter: View {
    let axis: Adjustment
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let size: Double
    var meterDiameter: CGFloat? = nil
    @ViewState private var precise = false
    @ViewState private var entry = ""
    @ViewState private var entered = false
    @FocusState private var focused: Bool

    var locked: Bool { m.edit.locks.contains(axis.rawValue) }
    var selected: Bool { scale.key(m).axis == axis }
    var value: Double { axis.read(m.edit) }
    var domain: ClosedRange<Double> { axis.domain(at: value) }
    var input: Double? {
        guard let number = Double(entry.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        if !entered { return value }
        guard number >= domain.lowerBound - 1e-8 && number <= domain.upperBound + 1e-8 else { return nil }
        return number
    }
    private func setEntry(_ n: Double) {
        entered = true
        entry = String(format: "%.2f", n)
    }
    private func commit() {
        guard let input else { return }
        if abs(input - value) > 1e-10 {
            axis.set(input, on: m, exact: !entered)
            scale.recenter(axis, around: axis.read(m.edit), document: m.document)
        }
        precise = false
    }
    private func stepButton(_ dir: Double) -> some View {
        Button {
            let next = min(domain.upperBound, max(domain.lowerBound, axis.round2((input ?? value) + dir * 0.01)))
            setEntry(next)
        } label: {
            Image(systemName: dir > 0 ? "plus" : "minus")
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(dir > 0 ? "Add one hundredth" : "Subtract one hundredth")
    }
    var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(axis.title(for: m.edit)).font(.headline)
                    Text(axis.unit.isEmpty ? "Manual offset" : "Manual offset in EV")
                        .font(.caption).foregroundStyle(silver)
                }
                Spacer()
                Button("Apply") { commit() }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .foregroundStyle(input == nil ? silver.opacity(0.4) : accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(input == nil)
            }
            HStack(spacing: 10) {
                stepButton(-1)
                TextField("Offset", text: Binding(get: { entry }, set: { entered = true; entry = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 28, weight: .medium, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .onSubmit { commit() }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                stepButton(1)
            }
            HStack(spacing: 0) {
                ForEach(axis.fullStops(at: value), id: \.self) { stop in
                    let active = input.map { abs($0 - stop) < 0.005 } ?? false
                    Button { setEntry(stop) } label: {
                        Text(axis.shortNumber(stop))
                            .font(.system(size: 12, weight: active ? .semibold : .regular, design: .monospaced))
                            .foregroundStyle(active ? .white : silver)
                            .frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(active ? accent : hairline).frame(height: active ? 2 : 0.5)
                            }
                    }.buttonStyle(.plain)
                }
            }
            if input == nil {
                Text("Enter a value from \(axis.number(domain.lowerBound)) to \(axis.number(domain.upperBound)).")
                    .font(.caption).foregroundStyle(accent)
            }
            if axis == .film && m.isRaw {
                Hairline()
                AutoExposureControl(m: m) { precise = false }
            }
            Hairline()
            HStack {
                Button {
                    m.lock(axis.rawValue)
                    precise = false
                } label: {
                    Label(locked ? "Unlock total" : "Lock total", systemImage: locked ? "lock.fill" : "lock.open")
                }.buttonStyle(.plain).foregroundStyle(locked ? accent : .white).disabled(m.waiting && !m.refining)
                Spacer()
                Button("Zero") {
                    axis.set(0, on: m)
                    scale.recenter(axis, around: 0, document: m.document)
                    precise = false
                }.buttonStyle(.plain).foregroundStyle(silver)
            }
            if axis == .paper {
                Text(EditingStage.outputExposureHelp(m.edit.scanOutputID))
                    .font(.caption).foregroundStyle(silver).fixedSize(horizontal: false, vertical: true)
            } else if m.filmCalibrationOpen {
                Text("Adjusts the slide before development. Both Lightbox and Lab Scan use this calibration.")
                    .font(.caption).foregroundStyle(silver).fixedSize(horizontal: false, vertical: true)
            } else if axis == .film && m.edit.material != "neutral" {
                Text("Adjust the light reaching the film before development.")
                    .font(.caption).foregroundStyle(silver)
            }
        }
        .frame(width: 340).padding(18)
        .background(FilmIdentity.panel)
        .preferredColorScheme(.dark)
        .onAppear {
            entered = false
            entry = String(format: "%.2f", value)
            focused = true
        }
    }
    var body: some View {
        if let meterDiameter {
            let display = scale.audition(m)?.metadata["value"] ?? value
            GlyphMeter(value: display, domain: domain, step: axis.step, title: axis.title(for: m.edit),
                       unit: axis.unit.trimmingCharacters(in: .whitespaces), diameter: meterDiameter,
                       onBegin: { scale.hover = nil; m.groupDrag(true) },
                       onPreview: { axis.set($0, on: m) },
                       onCommit: { _ in m.groupDrag(false) },
                       onPress: { precise = true })
                .popover(isPresented: $precise, arrowEdge: .trailing) { editor }
        } else {
            key
        }
    }

    private var key: some View {
        Button {
            if selected { precise = true }
            else { scale.select(axis, on: m) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if selected { Circle().fill(accent).frame(width: 6, height: 6) }
                    Text(axis.title(for: m.edit)).font(.system(size: size, weight: selected ? .medium : .regular))
                    if locked { Image(systemName: "lock.fill").font(.system(size: 10)) }
                }
                HStack(spacing: 3) {
                    if axis == .film && m.isRaw && m.edit.autoExposure {
                        Text("Auto").font(.system(size: size * 0.78, weight: .medium))
                    }
                    Text(axis.number(value, units: true))
                        .font(.system(size: size - 1, design: .monospaced))
                    if axis == .film && m.isRaw {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                    }
                }
            }
            .foregroundStyle(selected ? .white : silver).frame(height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).lineLimit(1).minimumScaleFactor(0.72)
        .popover(isPresented: $precise, arrowEdge: .top) { editor }
        .accessibilityLabel(axis == .film && m.isRaw ? "Film Exposure offset and Auto exposure" : axis.title(for: m.edit))
        .accessibilityValue(axis.number(value, units: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(selected
              ? (axis == .film && m.isRaw ? "Click to enter a value, set RAW exposure, or toggle Auto" : "Click to enter a precise value, zero, or lock total")
              : "Select \(axis.title(for: m.edit).lowercased()) scale")
    }
}
