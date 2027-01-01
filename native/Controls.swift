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

/// The stock and output selectors occupy the same place in the control deck.
struct DeckLabel: View {
    let layout: DeckLayout
    let name: String
    let subtitle: String
    var diverged = false

    var body: some View {
        HStack(spacing: 12) {
            StockRule(diverged: diverged).frame(height: layout.font * 3.1)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(name).font(.system(size: layout.font * 1.38, weight: .semibold)).tracking(-0.45)
                        .lineLimit(1).minimumScaleFactor(0.70)
                    Image(systemName: "chevron.down").font(.system(size: layout.font * 0.72))
                }
                Text(subtitle).font(.system(size: layout.font * 0.84, design: .monospaced))
                    .foregroundStyle(diverged ? accent : silver).lineLimit(1).minimumScaleFactor(0.74)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

struct FilmControl: View {
    @ObservedObject var m: Studio
    let layout: DeckLayout
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var show = false
    @ViewState private var showUnderReview = false
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    var name: String { m.edit.versionedName }
    private var diverged: Bool {
        guard let id = m.currentID, let roll = m.currentRoll else { return false }
        return m.library.frames[id]?.follows(roll) == false
    }
    var description: String {
        let review = m.edit.isUnderReview ? " · Under review" : ""
        let lens = !m.edit.isDigital ? m.edit.lens.map { " · " + $0.rawValue } ?? "" : ""
        let gate = m.edit.one_light == true ? " · One-light" : ""
        let output = m.edit.outputBadge.map { " · " + $0 } ?? ""
        if m.currentRoll != nil {
            return (diverged ? "This frame only" : "Following roll") + review + lens + gate + output
        }
        if m.edit.material == "neutral" { return "sRGB" + gate }
        if m.edit.material == "natural" { return "Natural 2D" + gate }
        let family = ["negative": "Negative", "reversal": "Reversal", "instant": "Instant", "bw": "B&W Sheet", "original": "Positive"][m.edit.material] ?? ""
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
                VStack(alignment: .leading, spacing: 1) {
                    Text("01 / EMULSION VAULT")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text(applyRoll && m.currentRoll != nil ? "Roll stock" : "Film stock")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(p.ink)
                }
                Spacer()
                Picker("View", selection: $detail) {
                    Text("Frame").tag(false)
                    Text("Detail").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 132)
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
                            .font(.caption).foregroundStyle(p.inkSecondary)
                        if !overrides.isEmpty {
                            OpticalSecondaryButton(title: "Apply \(rollStockName) to all \(roll.frames.count) frames", active: true, height: 28) {
                                m.relink(overrides, to: roll)
                            }
                        }
                    }
                } else if let id = m.currentID, diverged {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            OpticalSecondaryButton(title: "Use roll stock · \(rollStockName)", height: 26) {
                                m.relink([id], to: roll)
                            }
                            if m.edit.canBeRollStock && m.edit.stockID != roll.stockID {
                                OpticalSecondaryButton(title: "Make roll default", active: true, height: 26) {
                                    m.makeRollDefault(m.edit.stockID, for: roll, including: id)
                                }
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
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .tracking(0.8)
                                            .foregroundStyle(p.inkSecondary)
                                        Spacer()
                                        Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(p.inkSecondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            } else {
                                Text(group.0.uppercased())
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(p.inkSecondary)
                            }
                            if !isReview || showUnderReview {
                                if isReview {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ForEach(underReviewSubgroups, id: \.0) { category, items in
                                            VStack(alignment: .leading, spacing: 6) {
                                                Text("\(category.title.uppercased()) (\(items.count))")
                                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(p.inkTertiary)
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
            if !problem.isEmpty { Text(problem).foregroundStyle(p.signal).font(.caption) }
        }.frame(width: 316)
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
                let meta = ArchivalRebateBadge.parseMetadata(stockID: choice.0, stockName: choice.1, family: "")
                Button { choose(choice.0) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        ZStack {
                            p.photoWell
                            if proofs.indices.contains(i) {
                                if detail { LinkedCrop(image: proofs[i], point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5)) }
                                else { Image(nsImage: proofs[i]).resizable().scaledToFit() }
                            } else if problem.isEmpty {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        .frame(height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            Text(meta.speed)
                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(active ? p.signal : Color.white.opacity(0.85))
                                .padding(.horizontal, 4.5).padding(.vertical, 1.5)
                                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 3))
                                .padding(4)
                        }
                        .overlay {
                            if active {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(p.signal, lineWidth: 1.5)
                            } else {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(p.line, lineWidth: 0.6)
                            }
                        }
                        Text(choice.1).font(.system(size: 11, weight: active ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.82)
                            .foregroundStyle(active ? p.signal : p.ink)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("02 / OPTICS & GATE")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text("Film settings").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.ink)
                }
                Spacer()
                Button("Reset") {
                    m.edit.finish = Edit.Finish()
                    m.edit.lens = nil
                    m.edit.one_light = nil
                    m.edit.stock_grain = nil
                    m.changed()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isFilmDefault ? p.inkTertiary : p.signal)
                .disabled(isFilmDefault)
            }
            if m.edit.material == "bw" {
                BWWrattenBayInline(
                    mounted: Binding(get: { m.edit.bw_filter }, set: {
                        m.edit.bw_filter = $0
                        m.changed()
                    }),
                    stockID: m.edit.stockID
                )
                OpticalHairline()
            } else if m.edit.material == "natural" {
                NaturalColorSpacePicker(m: m)
            } else if !m.edit.isDigital {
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
                OpticalHairline()
                HStack {
                    Text("Lab balance").foregroundStyle(p.ink)
                    Spacer()
                    if !m.isRaw {
                        Text("Requires RAW").font(.caption).foregroundStyle(p.inkSecondary)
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
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Film format").foregroundStyle(p.ink)
                        Spacer()
                        Text("\(Int(m.edit.finish.gate_mm)) mm")
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(p.signal)
                    }
                    Picker("Film format", selection: effect(\.gate_mm)) {
                        ForEach(FilmOptions.gates, id: \.self) { mm in Text("\(mm)").tag(Double(mm)) }
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 26).help("Larger formats give finer grain and narrower halos.")
                }
                MeterSlider(label: "Grain", value: effect(\.grain), range: 0...2, editing: m.groupDrag)
                if m.edit.material == "reversal" && m.edit.virtual == nil && m.edit.stock_variant == nil && m.edit.versions.supportsStockGrain {
                    HStack {
                        Text("Stock grain · Experimental").font(.system(size: 12)).foregroundStyle(p.ink)
                        Spacer()
                        OpticalMeterSwitch(isOn: m.edit.stock_grain == true) {
                            m.edit.stock_grain = (m.edit.stock_grain == true) ? nil : true
                            m.changed(slow: true)
                        }
                    }
                    .help("Try a grain strength fitted to this slide film. New edits already account for pixel area.")
                }
                if m.edit.supportsHalation {
                    MeterSlider(label: "Halation", value: effect(\.halation), range: 0...2, editing: m.groupDrag)
                }
                MeterSlider(label: m.edit.chemical_acutance == true ? "Acutance" : "Diffusion",
                            value: effect(\.diffusion), range: 0...2, editing: m.groupDrag)
                if m.edit.stock_variant == nil {
                    OpticalLabControlsView(m: m)
                }
            }
            OpticalHairline()
            if !m.myStocks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SmallCap("My Stocks")
                    ForEach(m.myStocks, id: \.self) { stock in
                        HStack(spacing: 8) {
                            Button { m.useStock(stock) } label: {
                                HStack {
                                    Text(stock.name).lineLimit(1)
                                        .foregroundStyle(m.edit.virtual == stock ? p.signal : p.ink)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { m.deleteStock(stock) } label: {
                                Image(systemName: "xmark").font(.caption2).foregroundStyle(p.inkSecondary)
                                    .frame(width: 22, height: 22).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Delete \(stock.name)")
                        }
                    }
                }
            }
            if let stock = m.edit.virtual {
                HStack {
                    Text(stock.name).lineLimit(1).foregroundStyle(p.signal)
                    Spacer()
                    OpticalSecondaryButton(title: "Return to parent", height: 26) { m.select(m.edit.material) }
                }
            }
            if m.edit.stock_variant != nil {
                Text(m.edit.supportsHalation
                     ? "Choose a released version to use Stock Lab."
                     : "Choose a released version to use Stock Lab or halation.")
                    .font(.caption).foregroundStyle(p.inkSecondary)
            } else if !m.edit.isDigital {
                Button {
                    show = false
                    m.inStockLab = true
                } label: {
                    HStack {
                        Label("Open in Stock Lab", systemImage: "square.3.layers.3d").foregroundStyle(p.ink)
                        Spacer()
                        OpticalTag(text: "LABS ↗", highlighted: true)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled((m.waiting && !m.refining) || !m.error.isEmpty)
            }
            HStack {
                Text(m.edit.outputCaption)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(p.inkSecondary)
                Spacer()
                OpticalPrimaryButton(title: "Done", height: 28) { show = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 460)
        .foregroundStyle(p.ink)
        .onDisappear { m.groupDrag(false) }
    }
    var body: some View {
        Button { show.toggle() } label: {
            DeckLabel(layout: layout, name: name, subtitle: description, diverged: diverged)
        }.buttonStyle(.plain).help("Choose film stock, format, filters and film settings")
            .popover(isPresented: $show, arrowEdge: .top) {
                FilmControlPopover(m: m, layout: layout) { show = false }
                    .environment(\.opticalLightTable, lightTable)
            }
            .onChange(of: show) { _, open in if !open { applyRoll = false } }
    }
}

/// Properly installed SwiftUI View for the Emulsion Vault & Film Settings popover
/// (keeps @State/@ViewState bindings live inside the view hierarchy).
struct FilmControlPopover: View {
    @ObservedObject var m: Studio
    let layout: DeckLayout
    var onClose: () -> Void = {}
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var showUnderReview = false
    @ViewState private var proofs: [NSImage] = []
    @ViewState private var proofsKey: String?
    @ViewState private var detail = false
    @ViewState private var applyRoll = false
    @ViewState private var problem = ""

    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
    private var diverged: Bool {
        guard let id = m.currentID, let roll = m.currentRoll else { return false }
        return m.library.frames[id]?.follows(roll) == false
    }
    private var isFilmDefault: Bool {
        m.edit.finish == Edit.Finish() && m.edit.lens == nil && m.edit.one_light != true
            && m.edit.stock_grain != true
    }
    private func effect(_ property: WritableKeyPath<Edit.Finish, Double>) -> Binding<Double> {
        Binding(get: { m.edit.finish[keyPath: property] }, set: {
            m.edit.finish[keyPath: property] = $0
            m.changed(slow: true)
        })
    }
    private var filmSheetKey: String {
        "\(m.source?.path ?? "")|\(m.edit.manual["film_ev"] ?? 0)|\(m.edit.assist)|\(m.edit.raw_exposure?.rawValue ?? "auto")|\(m.edit.autoExposure)|\(m.edit.raw_chroma_clean == true ? (m.edit.raw_noise_version ?? 1) : 0)|\(m.edit.rawBradford)|\(Int((m.edit.lensShading * 100).rounded()))"
    }
    private func choose(_ stock: String) {
        if let roll = m.currentRoll, applyRoll {
            m.setDefault(stock, roll: roll)
        } else if let id = m.currentID, m.currentRoll != nil {
            m.setFilm(stock, ids: [id])
        } else {
            m.edit.setStock(stock)
            m.changed()
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            contact.padding(20)
            OpticalHairline(vertical: true)
            options
        }
        .fixedSize()
        .background(p.rail)
        .foregroundStyle(p.ink)
        .tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .onAppear {
            if m.edit.isUnderReview { showUnderReview = true }
        }
        .onDisappear { m.groupDrag(false) }
    }

    private var contact: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("01 / EMULSION VAULT")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text(applyRoll && m.currentRoll != nil ? "Roll stock" : "Film stock")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(p.ink)
                }
                Spacer()
                Picker("View", selection: $detail) {
                    Text("Frame").tag(false)
                    Text("Detail").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 132)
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
                            .font(.caption).foregroundStyle(p.inkSecondary)
                        if !overrides.isEmpty {
                            OpticalSecondaryButton(title: "Apply \(rollStockName) to all \(roll.frames.count) frames", active: true, height: 28) {
                                m.relink(overrides, to: roll)
                            }
                        }
                    }
                } else if let id = m.currentID, diverged {
                    HStack(spacing: 8) {
                        OpticalSecondaryButton(title: "Use roll stock · \(rollStockName)", height: 26) {
                            m.relink([id], to: roll)
                        }
                        if m.edit.canBeRollStock && m.edit.stockID != roll.stockID {
                            OpticalSecondaryButton(title: "Make roll default", active: true, height: 26) {
                                m.makeRollDefault(m.edit.stockID, for: roll, including: id)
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
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .tracking(0.8)
                                            .foregroundStyle(p.inkSecondary)
                                        Spacer()
                                        Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(p.inkSecondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            } else {
                                Text(group.0.uppercased())
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(p.inkSecondary)
                            }
                            if !isReview || showUnderReview {
                                if isReview {
                                    VStack(alignment: .leading, spacing: 12) {
                                        ForEach(underReviewSubgroups, id: \.0) { category, items in
                                            VStack(alignment: .leading, spacing: 6) {
                                                Text("\(category.title.uppercased()) (\(items.count))")
                                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(p.inkTertiary)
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
            if !problem.isEmpty { Text(problem).foregroundStyle(p.signal).font(.caption) }
        }.frame(width: 316)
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
                let meta = ArchivalRebateBadge.parseMetadata(stockID: choice.0, stockName: choice.1, family: "")
                Button { choose(choice.0) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        ZStack {
                            p.photoWell
                            if proofs.indices.contains(i) {
                                if detail { LinkedCrop(image: proofs[i], point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5)) }
                                else { Image(nsImage: proofs[i]).resizable().scaledToFit() }
                            } else if problem.isEmpty {
                                ProgressView().controlSize(.mini)
                            }
                        }
                        .frame(height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            Text(meta.speed)
                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(active ? p.signal : Color.white.opacity(0.85))
                                .padding(.horizontal, 4.5).padding(.vertical, 1.5)
                                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 3))
                                .padding(4)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(active ? p.signal : p.line, lineWidth: active ? 1.5 : 0.6)
                        }
                        Text(choice.1).font(.system(size: 11, weight: active ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.82)
                            .foregroundStyle(active ? p.signal : p.ink)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("02 / OPTICS & GATE")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text("Film settings").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.ink)
                }
                Spacer()
                Button("Reset") {
                    m.edit.finish = Edit.Finish()
                    m.edit.lens = nil
                    m.edit.one_light = nil
                    m.edit.stock_grain = nil
                    m.changed()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isFilmDefault ? p.inkTertiary : p.signal)
                .disabled(isFilmDefault)
            }
            if m.edit.material == "bw" {
                BWWrattenBayInline(
                    mounted: Binding(get: { m.edit.bw_filter }, set: {
                        m.edit.bw_filter = $0
                        m.changed()
                    }),
                    stockID: m.edit.stockID
                )
                OpticalHairline()
            } else if m.edit.material == "natural" {
                NaturalColorSpacePicker(m: m)
            } else if !m.edit.isDigital {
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
                OpticalHairline()
                HStack {
                    Text("Lab balance").foregroundStyle(p.ink)
                    Spacer()
                    if !m.isRaw {
                        Text("Requires RAW").font(.caption).foregroundStyle(p.inkSecondary)
                    }
                }
                Picker("Lab balance", selection: Binding(get: { m.edit.one_light == true }, set: {
                    m.edit.one_light = $0 ? true : nil
                    m.changed()
                })) {
                    Text("Balanced").tag(false)
                    Text("One-light").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(height: 26).disabled(!m.isRaw)
                if let photo = m.filterProof {
                    LinkedCrop(image: photo, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                        .frame(height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Film format").foregroundStyle(p.ink)
                        Spacer()
                        Text("\(Int(m.edit.finish.gate_mm)) mm")
                            .font(.system(.caption, design: .monospaced)).foregroundStyle(p.signal)
                    }
                    Picker("Film format", selection: effect(\.gate_mm)) {
                        ForEach(FilmOptions.gates, id: \.self) { mm in Text("\(mm)").tag(Double(mm)) }
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 26)
                }
                MeterSlider(label: "Grain", value: effect(\.grain), range: 0...2, editing: m.groupDrag)
                if m.edit.material == "reversal" && m.edit.virtual == nil && m.edit.stock_variant == nil && m.edit.versions.supportsStockGrain {
                    HStack {
                        Text("Stock grain · Experimental").font(.system(size: 12)).foregroundStyle(p.ink)
                        Spacer()
                        OpticalMeterSwitch(isOn: m.edit.stock_grain == true) {
                            m.edit.stock_grain = (m.edit.stock_grain == true) ? nil : true
                            m.changed(slow: true)
                        }
                    }
                }
                if m.edit.supportsHalation {
                    MeterSlider(label: "Halation", value: effect(\.halation), range: 0...2, editing: m.groupDrag)
                }
                MeterSlider(label: m.edit.chemical_acutance == true ? "Acutance" : "Diffusion",
                            value: effect(\.diffusion), range: 0...2, editing: m.groupDrag)
                if m.edit.stock_variant == nil {
                    OpticalLabControlsView(m: m)
                }
            }
            OpticalHairline()
            if !m.myStocks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SmallCap("My Stocks")
                    ForEach(m.myStocks, id: \.self) { stock in
                        HStack(spacing: 8) {
                            Button { m.useStock(stock) } label: {
                                HStack {
                                    Text(stock.name).lineLimit(1)
                                        .foregroundStyle(m.edit.virtual == stock ? p.signal : p.ink)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { m.deleteStock(stock) } label: {
                                Image(systemName: "xmark").font(.caption2).foregroundStyle(p.inkSecondary)
                                    .frame(width: 22, height: 22).contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Delete \(stock.name)")
                        }
                    }
                }
            }
            if let stock = m.edit.virtual {
                HStack {
                    Text(stock.name).lineLimit(1).foregroundStyle(p.signal)
                    Spacer()
                    OpticalSecondaryButton(title: "Return to parent", height: 26) { m.select(m.edit.material) }
                }
            }
            if m.edit.stock_variant != nil {
                Text(m.edit.supportsHalation
                     ? "Choose a released version to use Stock Lab."
                     : "Choose a released version to use Stock Lab or halation.")
                    .font(.caption).foregroundStyle(p.inkSecondary)
            } else if !m.edit.isDigital {
                Button {
                    onClose()
                    m.inStockLab = true
                } label: {
                    HStack {
                        Label("Open in Stock Lab", systemImage: "square.3.layers.3d").foregroundStyle(p.ink)
                        Spacer()
                        OpticalTag(text: "LABS ↗", highlighted: true)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled((m.waiting && !m.refining) || !m.error.isEmpty)
            }
            HStack {
                Text(m.edit.outputCaption)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(p.inkSecondary)
                Spacer()
                OpticalPrimaryButton(title: "Done", height: 28, action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 460)
    }
}

struct LabReadoutPopover: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let axis: Adjustment
    var onClose: () -> Void = {}
    @Environment(\.opticalLightTable) private var lightTable
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
    private var state: String {
        if !m.edit.assist { return "Off" }
        return ["apply": "Adjusted", "hold": "Held", "abstain": "No recommendation"][m.status] ?? "Reading…"
    }
    var body: some View {
        let pending = (m.waiting && !m.refining) || !m.hasImage || !m.error.isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("01 / SCENE METERING")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text("Lab Tech · \(m.edit.versionedName)")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                }
                Spacer()
                OpticalMeterSwitch(isOn: m.edit.assist) {
                    m.edit.assist.toggle()
                    m.picking = false
                    m.changed()
                }
            }
            if m.edit.assist {
                Picker("Intent", selection: Binding(get: { m.edit.intent }, set: {
                    m.edit.intent = $0
                    m.changed()
                })) {
                    ForEach(intents, id: \.0) { intent in Text(intent.1).tag(intent.0) }
                }
                HStack(spacing: 8) {
                    OpticalSecondaryButton(title: m.edit.subject == nil ? "Mark subject" : "Move subject", icon: "viewfinder", height: 28) {
                        onClose()
                        if m.mode != "current" { m.setMode("current") }
                        m.picking = true
                    }
                    OpticalSecondaryButton(title: "Spot-meter here", icon: "scope", height: 28) {
                        m.spotMeterScalePoint()
                    }
                    if m.edit.subject != nil {
                        OpticalSecondaryButton(title: "Clear", height: 28) { m.edit.subject = nil; m.changed() }
                    }
                    Spacer()
                }
                OpticalCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(state).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.ink)
                            Spacer()
                            if !m.subjectText.isEmpty { Text(m.subjectText).foregroundStyle(p.inkSecondary).font(.caption) }
                        }
                        Text(m.decision).font(.system(size: 11.5)).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if m.shadowTradeoff {
                    Text("The subject is still in deep shadow. More exposure may lose bright detail.").font(.caption).foregroundStyle(p.ink)
                    Button("Compare test strips") { onClose(); m.setMode("strips") }.foregroundStyle(p.signal)
                }
            } else {
                Text("Only your manual settings are active.").foregroundStyle(p.inkSecondary)
            }
            OpticalHairline()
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
                    OpticalHairline().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        let target: EditingStage = m.edit.material == "negative" && control != .film ? .output : .develop
                        let calibration = m.edit.material == "reversal" && control != .film
                        Button {
                            onClose()
                            m.selectStage(target, filmCalibration: calibration)
                            scale.select(control, on: m)
                        } label: {
                            Text(control.title(for: m.edit))
                                .foregroundStyle(control == axis && m.stageControls.contains(control) ? p.signal : p.ink)
                        }
                        .buttonStyle(.plain)
                        Text(control.number(manual)).foregroundStyle(p.ink)
                        Text(pending && !locked ? "—" : control.number(total - manual)).foregroundStyle(p.inkSecondary)
                        Text(pending && !locked ? "—" : control.number(total)).fontWeight(.semibold).foregroundStyle(p.ink)
                        Button { m.lock(control.rawValue) } label: {
                            Image(systemName: locked ? "lock.fill" : "lock.open")
                                .foregroundStyle(locked ? p.signal : p.inkSecondary)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(m.waiting && !m.refining)
                    }.font(.system(size: 12.5, design: .monospaced).monospacedDigit())
                }
            }
            Text("Lock a total to keep it when changing film.").font(.caption).foregroundStyle(p.inkSecondary)
        }
        .padding(20).frame(width: 420)
        .background(p.rail).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
    }
}

struct ParameterEditorPopover: View {
    let axis: Adjustment
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    var onClose: () -> Void = {}
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var entry = ""
    @ViewState private var entered = false
    @FocusState private var focused: Bool

    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
    private var locked: Bool { m.edit.locks.contains(axis.rawValue) }
    private var value: Double { axis.read(m.edit) }
    private var domain: ClosedRange<Double> { axis.domain(at: value) }
    private var input: Double? {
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
        onClose()
    }
    private func stepButton(_ dir: Double) -> some View {
        Button {
            let next = min(domain.upperBound, max(domain.lowerBound, axis.round2((input ?? value) + dir * 0.01)))
            setEntry(next)
        } label: {
            Image(systemName: dir > 0 ? "plus" : "minus")
                .foregroundStyle(p.ink)
                .frame(width: 36, height: 36)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("EXACT CALIBRATION")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text(axis.title(for: m.edit)).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(p.ink)
                }
                Spacer()
                OpticalPrimaryButton(title: "Apply", disabled: input == nil, height: 28) { commit() }
                    .keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 10) {
                stepButton(-1)
                TextField("Offset", text: Binding(get: { entry }, set: { entered = true; entry = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 28, weight: .light, design: .monospaced))
                    .foregroundStyle(p.ink)
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .onSubmit { commit() }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.lineStrong, lineWidth: 0.75))
                stepButton(1)
            }
            HStack(spacing: 0) {
                ForEach(axis.fullStops(at: value), id: \.self) { stop in
                    let active = input.map { abs($0 - stop) < 0.005 } ?? false
                    Button { setEntry(stop) } label: {
                        Text(axis.shortNumber(stop))
                            .font(.system(size: 11.5, weight: active ? .semibold : .regular, design: .monospaced))
                            .foregroundStyle(active ? p.ink : p.inkSecondary)
                            .frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(active ? p.signal : p.line).frame(height: active ? 2 : 0.5)
                            }
                    }.buttonStyle(.plain)
                }
            }
            if input == nil {
                Text("Enter a value from \(axis.number(domain.lowerBound)) to \(axis.number(domain.upperBound)).")
                    .font(.caption).foregroundStyle(p.signal)
            }
            if axis == .film && m.isRaw {
                OpticalHairline()
                AutoExposureControl(m: m, didReset: onClose)
            }
            OpticalHairline()
            HStack {
                Button {
                    m.lock(axis.rawValue)
                    onClose()
                } label: {
                    Label(locked ? "Unlock total" : "Lock total", systemImage: locked ? "lock.fill" : "lock.open")
                }.buttonStyle(.plain).foregroundStyle(locked ? p.signal : p.ink).disabled(m.waiting && !m.refining)
                Spacer()
                Button("Zero") {
                    axis.set(0, on: m)
                    scale.recenter(axis, around: 0, document: m.document)
                    onClose()
                }.buttonStyle(.plain).foregroundStyle(p.inkSecondary)
            }
            if axis == .paper {
                Text(EditingStage.outputExposureHelp(m.edit.scanOutputID))
                    .font(.caption).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
            } else if m.filmCalibrationOpen {
                Text("Adjusts the slide before development. Both Lightbox and Lab Scan use this calibration.")
                    .font(.caption).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
            } else if axis == .film && !m.edit.isDigital {
                Text("Adjust the light reaching the film before development.")
                    .font(.caption).foregroundStyle(p.inkSecondary)
            }
        }
        .frame(width: 340).padding(18)
        .background(p.rail).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .onAppear {
            entered = false
            entry = String(format: "%.2f", value)
            focused = true
        }
    }
}

struct LabReadout: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let axis: Adjustment
    let layout: DeckLayout
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var showing = false
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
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
                    Text("01 / SCENE METERING")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text("Lab Tech · \(m.edit.versionedName)")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                }
                Spacer()
                OpticalMeterSwitch(isOn: m.edit.assist) { assist.wrappedValue.toggle() }
            }
            if m.edit.assist {
                Picker("Intent", selection: Binding(get: { m.edit.intent }, set: {
                    m.edit.intent = $0
                    m.changed()
                })) {
                    ForEach(intents, id: \.0) { intent in Text(intent.1).tag(intent.0) }
                }
                HStack(spacing: 8) {
                    OpticalSecondaryButton(title: m.edit.subject == nil ? "Mark subject" : "Move subject", icon: "viewfinder", height: 28) {
                        showing = false
                        if m.mode != "current" { m.setMode("current") }
                        m.picking = true
                    }
                    OpticalSecondaryButton(title: "Spot-meter here", icon: "scope", height: 28) {
                        m.spotMeterScalePoint()
                    }.help("Meter at the current inspection brackets")
                    if m.edit.subject != nil {
                        OpticalSecondaryButton(title: "Clear", height: 28) { m.edit.subject = nil; m.changed() }
                    }
                    Spacer()
                }
                OpticalCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(state).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.ink)
                            Spacer()
                            if !m.subjectText.isEmpty { Text(m.subjectText).foregroundStyle(p.inkSecondary).font(.caption) }
                        }
                        Text(m.decision).font(.system(size: 11.5)).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if m.shadowTradeoff {
                    Text("The subject is still in deep shadow. More exposure may lose bright detail.").font(.caption).foregroundStyle(p.ink)
                    Button("Compare test strips") { showing = false; m.setMode("strips") }.foregroundStyle(p.signal)
                }
            } else {
                Text("Only your manual settings are active.").foregroundStyle(p.inkSecondary)
            }
            OpticalHairline()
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
                    OpticalHairline().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        let target: EditingStage = m.edit.material == "negative" && control != .film ? .output : .develop
                        let calibration = m.edit.material == "reversal" && control != .film
                        Button {
                            showing = false
                            m.selectStage(target, filmCalibration: calibration)
                            scale.select(control, on: m)
                        } label: {
                            Text(control.title(for: m.edit))
                                .foregroundStyle(control == axis && m.stageControls.contains(control) ? p.signal : p.ink)
                        }
                        .buttonStyle(.plain)
                        .help(calibration ? "Adjust in Advanced Film Calibration" : "Adjust in \(target.rawValue)")
                        Text(control.number(manual)).foregroundStyle(p.ink)
                        Text(pending && !locked ? "—" : control.number(total - manual)).foregroundStyle(p.inkSecondary)
                        Text(pending && !locked ? "—" : control.number(total)).fontWeight(.semibold).foregroundStyle(p.ink)
                        Button { m.lock(control.rawValue) } label: {
                            Image(systemName: locked ? "lock.fill" : "lock.open")
                                .foregroundStyle(locked ? p.signal : p.inkSecondary)
                                .frame(width: 24, height: 24).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(m.waiting && !m.refining)
                            .help("\(locked ? "Unlock" : "Lock") \(control.title(for: m.edit).lowercased()) total across films")
                    }.font(.system(size: 12.5, design: .monospaced).monospacedDigit())
                }
            }
            Text("Lock a total to keep it when changing film.").font(.caption).foregroundStyle(p.inkSecondary)
        }
        .padding(20).frame(width: 420)
        .background(p.rail).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
    }
    func column(_ title: String, _ value: String, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: layout.font * 0.85)).foregroundStyle(silver)
            Hairline()
            Text(value).font(.system(size: layout.font * 0.96, weight: emphasis ? .semibold : .regular, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.82)
        }.fixedSize(horizontal: true, vertical: false)
    }
    var body: some View {
        let manual = axis.read(m.edit)
        let total = m.values[axis.rawValue] ?? manual
        let pending = (m.waiting && !m.refining) || !m.hasImage || !m.error.isEmpty
        VStack(alignment: .leading, spacing: layout.font * 0.8) {
            HStack(spacing: 12) {
                Button { showing.toggle() } label: {
                    Text("Lab Tech").font(.system(size: layout.font * 1.08, weight: .semibold))
                }.buttonStyle(.plain).help("Decision, intent, subject and locks")
                Button { assist.wrappedValue.toggle() } label: {
                    Circle().fill(m.edit.assist ? accent : Color.clear)
                        .overlay(Circle().strokeBorder(m.edit.assist ? .clear : silver, lineWidth: 1.5))
                        .frame(width: 12, height: 12).frame(width: 22, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Toggle Lab Tech").accessibilityValue(state)
                    .help("Turn Lab Tech \(m.edit.assist ? "off" : "on")")
                if m.shadowTradeoff {
                    Button("Test strips") { m.setMode("strips") }.buttonStyle(.plain).foregroundStyle(accent)
                } else if !m.edit.assist { Text("Off").font(.callout).foregroundStyle(silver) }
            }
            if m.stageControls.isEmpty {
                Button { showing.toggle() } label: {
                    Label("Film metering", systemImage: "scope")
                        .font(.system(size: layout.font * 0.88)).foregroundStyle(silver)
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
        }
        .popover(isPresented: $showing, arrowEdge: .top) { details }
    }
}

struct Parameter: View {
    let axis: Adjustment
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let size: Double
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var precise = false
    @ViewState private var entry = ""
    @ViewState private var entered = false
    @FocusState private var focused: Bool
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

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
                .foregroundStyle(p.ink)
                .frame(width: 36, height: 36)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(dir > 0 ? "Add one hundredth" : "Subtract one hundredth")
    }
    var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("EXACT CALIBRATION")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.signal)
                    Text(axis.title(for: m.edit)).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(p.ink)
                }
                Spacer()
                OpticalPrimaryButton(title: "Apply", disabled: input == nil, height: 28) { commit() }
                    .keyboardShortcut(.defaultAction)
            }
            HStack(spacing: 10) {
                stepButton(-1)
                TextField("Offset", text: Binding(get: { entry }, set: { entered = true; entry = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 28, weight: .light, design: .monospaced))
                    .foregroundStyle(p.ink)
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .onSubmit { commit() }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.lineStrong, lineWidth: 0.75))
                stepButton(1)
            }
            HStack(spacing: 0) {
                ForEach(axis.fullStops(at: value), id: \.self) { stop in
                    let active = input.map { abs($0 - stop) < 0.005 } ?? false
                    Button { setEntry(stop) } label: {
                        Text(axis.shortNumber(stop))
                            .font(.system(size: 11.5, weight: active ? .semibold : .regular, design: .monospaced))
                            .foregroundStyle(active ? p.ink : p.inkSecondary)
                            .frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(active ? p.signal : p.line).frame(height: active ? 2 : 0.5)
                            }
                    }.buttonStyle(.plain)
                }
            }
            if input == nil {
                Text("Enter a value from \(axis.number(domain.lowerBound)) to \(axis.number(domain.upperBound)).")
                    .font(.caption).foregroundStyle(p.signal)
            }
            if axis == .film && m.isRaw {
                OpticalHairline()
                AutoExposureControl(m: m) { precise = false }
            }
            OpticalHairline()
            HStack {
                Button {
                    m.lock(axis.rawValue)
                    precise = false
                } label: {
                    Label(locked ? "Unlock total" : "Lock total", systemImage: locked ? "lock.fill" : "lock.open")
                }.buttonStyle(.plain).foregroundStyle(locked ? p.signal : p.ink).disabled(m.waiting && !m.refining)
                Spacer()
                Button("Zero") {
                    axis.set(0, on: m)
                    scale.recenter(axis, around: 0, document: m.document)
                    precise = false
                }.buttonStyle(.plain).foregroundStyle(p.inkSecondary)
            }
            if axis == .paper {
                Text(EditingStage.outputExposureHelp(m.edit.scanOutputID))
                    .font(.caption).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
            } else if m.filmCalibrationOpen {
                Text("Adjusts the slide before development. Both Lightbox and Lab Scan use this calibration.")
                    .font(.caption).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
            } else if axis == .film && !m.edit.isDigital {
                Text("Adjust the light reaching the film before development.")
                    .font(.caption).foregroundStyle(p.inkSecondary)
            }
        }
        .frame(width: 340).padding(18)
        .background(p.rail).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .onAppear {
            entered = false
            entry = String(format: "%.2f", value)
            focused = true
        }
    }
    var body: some View {
        Button {
            if selected { precise = true }
            else { scale.select(axis, on: m) }
        } label: {
            HStack(spacing: size * 0.55) {
                Text(axis.title(for: m.edit)).font(.system(size: size, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : silver)
                HStack(spacing: 3) {
                    if axis == .film && m.isRaw && m.edit.autoExposure {
                        Text("Auto").font(.system(size: size * 0.78, weight: .medium)).foregroundStyle(accent)
                    }
                    if locked { Image(systemName: "lock.fill").font(.system(size: 10)) }
                    Text(axis.number(value, units: true)).monospacedDigit()
                        .font(.system(size: size, weight: selected ? .semibold : .regular))
                    if axis == .film && m.isRaw && !m.edit.autoExposure && selected {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                    }
                }.foregroundStyle(selected ? accent : silver)
            }
            .frame(height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).lineLimit(1).minimumScaleFactor(0.80)
        .popover(isPresented: $precise, arrowEdge: .top) { editor }
        .accessibilityLabel(axis == .film && m.isRaw ? "Film Exposure offset and Auto exposure" : axis.title(for: m.edit))
        .accessibilityValue(axis.number(value, units: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(selected
              ? (axis == .film && m.isRaw ? "Click to enter a value, set RAW exposure, or toggle Auto" : "Click to enter a precise value, zero, or lock total")
              : "Select \(axis.title(for: m.edit).lowercased()) scale")
    }
}

private struct NaturalColorSpacePicker: View {
    @ObservedObject var m: Studio
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(alignment: .leading, spacing: 6) {
            OpticalSectionHeader(title: "NATURAL COLOR SPACE", detail: m.edit.output_space?.title ?? "sRGB")
            Picker("Color space", selection: Binding<String>(
                get: { m.edit.output_space?.rawValue ?? "srgb" },
                set: { next in
                    m.edit.output_space = next == "srgb" ? nil : OutputColorSpace(rawValue: next)
                    m.changed()
                }
            )) {
                Text("sRGB").tag("srgb")
                Text("P3").tag(OutputColorSpace.displayP3.rawValue)
                Text("EDR 2.5×").tag(OutputColorSpace.edr25.rawValue)
                Text("EDR 4×").tag(OutputColorSpace.edr40.rawValue)
            }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
            Text("BT.2020 2D chromaticity remap with exposure-scaled shadow desaturation and luminous highlight headroom.")
                .font(.caption).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct OpticalLabControlsView: View {
    @ObservedObject var m: Studio
    @Environment(\.opticalLightTable) private var lightTable

    private var active: Bool {
        m.edit.chemical_acutance == true || m.edit.lens_glass != nil ||
        m.edit.dev_process != nil || m.edit.scene_light != nil ||
        m.edit.output_space != nil || m.edit.enlarger_burn?.isActive == true ||
        m.edit.bw_filter != nil || m.edit.bw_tone != nil || m.edit.isBWSplitGrade ||
        (m.edit.bw_grade != nil && abs((m.edit.bw_grade ?? 2.0) - 2.0) > 0.01)
    }

    private func burnBinding(_ path: WritableKeyPath<EnlargerBurn, Double>) -> Binding<Double> {
        Binding(
            get: { (m.edit.enlarger_burn ?? .off)[keyPath: path] },
            set: { next in
                let wasActive = m.edit.enlarger_burn?.isActive == true
                var b = m.edit.enlarger_burn ?? .off
                b[keyPath: path] = next
                m.edit.enlarger_burn = b.isActive ? b : nil
                if !wasActive && b.isActive { m.showBurnGuides = true }
                if !b.isActive { m.showBurnGuides = false }
                m.changed(slow: true)
            }
        )
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(alignment: .leading, spacing: 9) {
            OpticalHairline()
            OpticalSectionHeader(title: "LAB / OPTICS & CHEMISTRY", detail: active ? "ACTIVE" : "OPTIONAL")
            HStack {
                Text("Chemical acutance").font(.system(size: 12)).foregroundStyle(p.ink)
                Spacer()
                OpticalMeterSwitch(isOn: m.edit.chemical_acutance == true) {
                    m.edit.chemical_acutance = (m.edit.chemical_acutance == true) ? nil : true
                    m.changed()
                }
            }
            .help("Decoupled 4–36 µm density-space developer-exhaustion micro-contrast with zero pre-development optical blur.")

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Development").font(.system(size: 12)).foregroundStyle(p.ink)
                    Spacer()
                    Text(m.edit.dev_process?.title ?? "Normal")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(m.edit.dev_process != nil ? p.signal : p.inkSecondary)
                }
                Picker("Development", selection: Binding<String>(
                    get: { m.edit.dev_process?.rawValue ?? "normal" },
                    set: { next in
                        m.edit.dev_process = next == "normal" ? nil : DevProcessMode(rawValue: next)
                        m.changed(slow: true)
                    }
                )) {
                    Text("N−1").tag(DevProcessMode.pull1.rawValue)
                    Text("Normal").tag("normal")
                    Text("+1").tag(DevProcessMode.push1.rawValue)
                    Text("+2").tag(DevProcessMode.push2.rawValue)
                }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                    .help("Zone System N−1 pull (+1.6 stops latitude) or +1/+2 push chemistry.")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Scene light prior").font(.system(size: 12)).foregroundStyle(p.ink)
                    Spacer()
                    Text(m.edit.scene_light?.title ?? "D55")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(m.edit.scene_light != nil ? p.signal : p.inkSecondary)
                }
                Picker("Scene light prior", selection: Binding<String>(
                    get: { m.edit.scene_light?.rawValue ?? "daylight" },
                    set: { next in
                        m.edit.scene_light = next == "daylight" ? nil : SceneLightPrior(rawValue: next)
                        m.changed(slow: true)
                    }
                )) {
                    Text("D55").tag("daylight")
                    Text("3200K").tag(SceneLightPrior.tungsten.rawValue)
                    Text("FL11").tag(SceneLightPrior.fluorescent.rawValue)
                    Text("LED").tag(SceneLightPrior.warmLed.rawValue)
                    Text("HP1").tag(SceneLightPrior.sodium.rawValue)
                }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                    .help("Condition 81-band spectral reconstruction on artificial illuminants (optional).")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Classic MF glass").font(.system(size: 12)).foregroundStyle(p.ink)
                    Spacer()
                    Text(m.edit.lens_glass?.title ?? "Off")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(m.edit.lens_glass != nil ? p.signal : p.inkSecondary)
                }
                Picker("Classic MF glass", selection: Binding<String>(
                    get: { m.edit.lens_glass?.rawValue ?? "off" },
                    set: { next in
                        m.edit.lens_glass = next == "off" ? nil : LensGlassMode(rawValue: next)
                        m.changed()
                    }
                )) {
                    Text("Off").tag("off")
                    Text("Subtle").tag(LensGlassMode.subtle.rawValue)
                    Text("Vintage").tag(LensGlassMode.vintage.rawValue)
                }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                    .help("Pre-emulsion linear veiling glare and spherical highlight bloom (optional lens character).")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Color space").font(.system(size: 12)).foregroundStyle(p.ink)
                    Spacer()
                    Text(m.edit.output_space?.title ?? "sRGB")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(m.edit.output_space != nil ? p.signal : p.inkSecondary)
                }
                Picker("Color space", selection: Binding<String>(
                    get: { m.edit.output_space?.rawValue ?? "srgb" },
                    set: { next in
                        m.edit.output_space = next == "srgb" ? nil : OutputColorSpace(rawValue: next)
                        m.changed()
                    }
                )) {
                    Text("sRGB").tag("srgb")
                    Text("P3").tag(OutputColorSpace.displayP3.rawValue)
                    if m.edit.material != "negative" {
                        Text("EDR 2.5×").tag(OutputColorSpace.edr25.rawValue)
                        Text("EDR 4×").tag(OutputColorSpace.edr40.rawValue)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                    .help("Wide-gamut Display P3 output, or Rec.2100 PQ Optical EDR Lightbox for slides on Apple XDR displays.")
            }

            if m.edit.material == "bw" {
                OpticalHairline()
                HStack {
                    OpticalSectionHeader(
                        title: "B&W SHEET · WRATTEN & FIBER",
                        detail: m.edit.isBWSplitGrade ? "SPLIT G0+G5" : String(format: "G%.1f", m.edit.effectiveBWGrade)
                    )
                    Button(m.edit.isBWSplitGrade ? "Single grade" : "Split-grade") {
                        if m.edit.isBWSplitGrade {
                            m.edit.bw_split_soft = nil
                            m.edit.bw_split_hard = nil
                        } else {
                            m.edit.bw_split_soft = 0.0
                            m.edit.bw_split_hard = 0.0
                        }
                        m.changed()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(m.edit.isBWSplitGrade ? p.signal : p.inkSecondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Wratten filter").font(.system(size: 12)).foregroundStyle(p.ink)
                        Spacer()
                        Text(m.edit.bw_filter?.title ?? "Bare Lens")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(m.edit.bw_filter != nil ? p.signal : p.inkSecondary)
                    }
                    Picker("Wratten filter", selection: Binding<String>(
                        get: { m.edit.bw_filter?.rawValue ?? "bare" },
                        set: { next in
                            m.edit.bw_filter = next == "bare" ? nil : BWContrastFilter(rawValue: next)
                            m.changed()
                        }
                    )) {
                        Text("Bare").tag("bare")
                        ForEach(BWContrastFilter.allCases) { flt in
                            Text(flt.shortTitle).tag(flt.rawValue)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                        .help("Physical 81-band Kodak Wratten contrast filters with exact D55 neutral filter-factor compensation.")
                }
                if m.edit.isBWSplitGrade {
                    MeterSlider(
                        label: String(format: "Soft G0 (%+.2f EV)", m.edit.bw_split_soft ?? 0.0),
                        value: Binding<Double>(
                            get: { m.edit.bw_split_soft ?? 0.0 },
                            set: { next in
                                m.edit.bw_split_soft = (next * 20).rounded() / 20
                                if m.edit.bw_split_hard == nil { m.edit.bw_split_hard = 0.0 }
                                m.changed(slow: true)
                            }
                        ),
                        range: -2...2,
                        editing: m.groupDrag
                    )
                    MeterSlider(
                        label: String(format: "Hard G5 (%+.2f EV)", m.edit.bw_split_hard ?? 0.0),
                        value: Binding<Double>(
                            get: { m.edit.bw_split_hard ?? 0.0 },
                            set: { next in
                                m.edit.bw_split_hard = (next * 20).rounded() / 20
                                if m.edit.bw_split_soft == nil { m.edit.bw_split_soft = 0.0 }
                                m.changed(slow: true)
                            }
                        ),
                        range: -2...2,
                        editing: m.groupDrag
                    )
                } else {
                    MeterSlider(
                        label: String(format: "Paper grade (G%.1f)", m.edit.effectiveBWGrade),
                        value: Binding<Double>(
                            get: { m.edit.effectiveBWGrade },
                            set: { next in
                                let r = (next * 10).rounded() / 10
                                m.edit.bw_grade = abs(r - 2.0) < 0.01 ? nil : r
                                m.changed(slow: true)
                            }
                        ),
                        range: 0...5,
                        editing: m.groupDrag
                    )
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Baryta fiber tone").font(.system(size: 12)).foregroundStyle(p.ink)
                        Spacer()
                        Text((m.edit.bw_tone ?? .neutralFB).title)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(m.edit.bw_tone != nil ? p.signal : p.inkSecondary)
                    }
                    Picker("Baryta fiber tone", selection: Binding<String>(
                        get: { (m.edit.bw_tone ?? .neutralFB).rawValue },
                        set: { next in
                            let t = BWPaperTone(rawValue: next) ?? .neutralFB
                            m.edit.bw_tone = t == .neutralFB ? nil : t
                            m.changed()
                        }
                    )) {
                        ForEach(BWPaperTone.allCases) { tone in
                            Text(tone.shortTitle).tag(tone.rawValue)
                        }
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                        .help("81-band Beer–Lambert baryta paper reflectance: Neutral, Warmtone, or Warmtone Selenium Ag₂Se split-tone.")
                }
            }

            if m.edit.material == "negative" || m.edit.material == "bw" {
                OpticalHairline()
                HStack(spacing: 10) {
                    OpticalSectionHeader(title: "ENLARGER DODGE & BURN",
                                         detail: m.edit.enlarger_burn?.isActive == true ? "ACTIVE" : "OPTIONAL")
                    if m.edit.enlarger_burn?.isActive == true {
                        Button(m.showBurnGuides ? "Hide guides" : "Guides") {
                            m.showBurnGuides.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(m.showBurnGuides ? p.signal : p.inkSecondary)
                        Button("Reset") {
                            m.edit.enlarger_burn = nil
                            m.showBurnGuides = false
                            m.changed()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(p.signal)
                    }
                }
                MeterSlider(label: "Sky / Edge burn", value: burnBinding(\.grad_ev), range: -2...2, editing: m.groupDrag)
                if abs((m.edit.enlarger_burn ?? .off).grad_ev) > 1e-4 {
                    MeterSlider(label: "Horizon", value: burnBinding(\.grad_y), range: 0.05...0.95, editing: m.groupDrag)
                    MeterSlider(label: "Feather", value: burnBinding(\.grad_feather), range: 0.05...0.80, editing: m.groupDrag)
                }
                MeterSlider(label: "Radial dodge/burn", value: burnBinding(\.rad_ev), range: -2...2, editing: m.groupDrag)
                if abs((m.edit.enlarger_burn ?? .off).rad_ev) > 1e-4 {
                    MeterSlider(label: "Radius", value: burnBinding(\.rad_radius), range: 0.08...0.90, editing: m.groupDrag)
                    Picker("Radial mode", selection: Binding<Bool>(
                        get: { (m.edit.enlarger_burn ?? .off).rad_invert },
                        set: { inv in
                            var b = m.edit.enlarger_burn ?? .off
                            b.rad_invert = inv
                            m.edit.enlarger_burn = b.isActive ? b : nil
                            m.changed()
                        }
                    )) {
                        Text("Center").tag(false)
                        Text("Edge burn").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(height: 24)
                }
            }
        }
    }
}
