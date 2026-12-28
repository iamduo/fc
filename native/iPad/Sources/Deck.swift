import SwiftUI

struct Deck<Stages: View>: View {
    @Environment(PhotoLibrary.self) private var library
    let compareOutputs: () -> Void
    let openStockLab: () -> Void
    let session: Session
    let layout: Layout
    @ViewBuilder let stages: Stages
    @State private var films = false
    @State private var lab = false
    @State private var precise: Control?

    var body: some View {
        Group {
            if needsScroll {
                ScrollView { plate }.scrollBounceBehavior(.basedOnSize)
            } else {
                plate
            }
        }
        .frame(width: layout.plateWidth, height: layout.plateHeight)
        .background(InstrumentCase())
        .popover(item: $precise) { axis in
            Precision(session: session, axis: axis)
        }
    }

    // Leave the meter's drag gesture free on normal iPad screens. Only
    // windowed sizes too short to hold the controls need a scroll container.
    private var needsScroll: Bool {
        if layout.sidePlate { return layout.plateHeight < 612 }
        return layout.narrowPlate || layout.plateHeight < 352
    }

    private var plate: some View {
        Group {
            if layout.sidePlate {
                VStack(spacing: 0) {
                    PlateHeader()
                    Spacer(minLength: 6)
                    stages
                    Spacer(minLength: 6)
                    stock
                    Spacer(minLength: 6)
                    meter
                    Spacer(minLength: 6)
                    strip
                    Spacer(minLength: 8)
                    readout
                }
            } else if layout.narrowPlate {
                VStack(spacing: 6) {
                    stages
                    HStack(spacing: 6) { stock; meter }
                    strip
                    readout
                }
            } else {
                HStack(spacing: layout.columnGap) {
                    VStack(spacing: 0) {
                        PlateHeader()
                        Spacer(minLength: 6)
                        stock
                        Spacer(minLength: 6)
                        meter
                    }.frame(width: layout.meterColumn)
                    VStack(spacing: 0) {
                        stages
                        Spacer(minLength: 8)
                        strip
                        Spacer(minLength: 8)
                        readout
                    }
                }
            }
        }
        .padding(.horizontal, layout.plateInset)
        .padding(.top, layout.narrowPlate ? 8 : 16)
        .padding(.bottom, 20)
        .frame(width: layout.plateWidth)
        .frame(minHeight: layout.plateHeight)
    }

    @ViewBuilder private var meter: some View {
        if session.stageControls.isEmpty {
            // Slide Output is a choice of views, with no numeric offset.
            StockDial(name: session.filmName, diameter: layout.meterDiameter)
        } else {
            let axis = session.axis
            let active = session.audition ?? session.current
            GlyphMeter(value: active, domain: axis.domain(at: active), step: axis.step,
                       title: session.title(for: axis), unit: axis.ev ? "EV" : "",
                       diameter: layout.meterDiameter,
                       onBegin: {}, onPreview: { session.preview($0) },
                       onCommit: { value in
                           if session.axis == axis && session.stageControls.contains(axis) {
                               session.commitScale(value)
                           }
                       }, onPress: { precise = axis })
                .id(axis)
                .onDisappear { session.preview(nil) }
        }
    }

    private var strip: some View {
        center
            .frame(width: layout.stripWidth)
            .padding(.horizontal, layout.stripInset)
            .foregroundStyle(.white)
            .background(FilmIdentity.surround, in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private var center: some View {
        if session.editingStage == .output && session.stock.slide {
            let size = layout.slideProofSize
            let port = Viewport(size: size, aspect: session.aspect)
            let fill = max(size.width / port.fitted.width, size.height / port.fitted.height)
            let crop = port.detailCrop(session.point, size: size, power: fill)
            HStack(spacing: 3) {
                slideTile(lightbox: true, crop: crop)
                slideTile(lightbox: false, crop: crop)
            }
            .padding(.bottom, 8)
        } else {
            VisualScale(session: session, layout: layout, precise: $precise)
        }
    }

    private func slideTile(lightbox: Bool, crop: CGRect) -> some View {
        let title = lightbox ? "Lightbox" : "Lab Scan"
        let selected = session.edit.lightbox == lightbox
        let size = layout.slideProofSize
        let trial = session.slidePreview(lightbox: lightbox)
        return Button { session.chooseSlideView(lightbox: lightbox) } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: layout.compact ? 13 : layout.type, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.white : .silver)
                    .frame(height: layout.scaleTitleHeight)
                PrintView(frame: session.frame, edit: trial, crop: crop, secondary: true)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .overlay { if selected { ProofOutline() } }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(lightbox ? "output-lightbox" : "output-lab_scan")
        .accessibilityLabel(title)
        .accessibilityHint(lightbox ? "View the transparency on a D50 lamp" : "Use clear film as white")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var stockDetail: String {
        let review = session.edit.virtual == nil && session.stock.isUnderReview ? "  Under review" : ""
        let lens = session.stock.id != "neutral" ? session.edit.lens.map { "  " + $0.rawValue } ?? "" : ""
        let gate = session.edit.oneLight == true ? "  One-light" : ""
        let output = session.stock.slide && session.editingStage == .develop ? "  " + session.edit.slideViewName : ""
        let scanTag = session.edit.activeScan != nil ? "  Finish" : ""
        if let roll = library.editorRoll {
            return (roll.follows(session) ? "Following roll" : "This frame only") + review + lens + gate + output + scanTag
        }
        if session.stock.id == "neutral" { return "sRGB" + gate }
        return session.stock.family + String(format: "  /  %.0f mm", session.edit.finish.gate_mm) + review + lens + gate + output + scanTag
    }

    private func stockLabel(title: String, detail: String) -> some View {
        MaterialBadge(name: title, detail: detail,
                      diverged: library.editorRoll.map { !$0.follows(session) } == true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 66)
            .contentShape(Rectangle())
    }

    @ViewBuilder private var stock: some View {
        if session.editingStage == .output && session.stock.paper {
            outputMenu
        } else {
            filmPicker
        }
    }

    // One choice occupies the stock position in either stage. Using the
    // native menu leaves the main photograph and proof strip in place.
    private var outputMenu: some View {
        let selection = NegativeOutputCode(rawValue: session.edit.scanOutputID) ?? .endura
        return Menu {
            Picker("Output", selection: Binding(get: { selection }, set: { session.chooseOutput($0) })) {
                ForEach(NegativeOutputCode.allCases) { code in
                    Text(code.title).tag(code)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button(action: compareOutputs) {
                Label("Compare 4", systemImage: "square.grid.2x2")
            }
            .accessibilityIdentifier("output-compare")
        } label: {
            stockLabel(title: selection.title, detail: session.filmName)
        }
        .accessibilityIdentifier("output-menu")
        .accessibilityHint("Choose or compare outputs. Change the film in Develop.")
    }

    private var filmPicker: some View {
        Button { films = true } label: {
            stockLabel(title: session.filmName, detail: stockDetail)
        }
        .accessibilityIdentifier("stocks")
        .accessibilityHint("Opens film stock and settings")
        .popover(isPresented: $films) {
            FilmPanel(session: session, sideBySide: layout.sidePlate && layout.width - layout.plateWidth >= 840,
                      openLab: openStockLab)
        }
    }

    private var labState: String {
        guard session.edit.assisted else { return "Off" }
        switch session.stock.decision?.status {
        case "apply": return "Adjusted"
        case "hold": return "Held"
        case "abstain": return "No recommendation"
        default: return "Reading…"
        }
    }

    private var readout: some View {
        let inline = layout.inlineLab
        let arrangement = inline ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 0))
        return arrangement {
            HStack(spacing: 4) {
                Button { lab = true } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Lab Tech").font(.system(size: inline ? 13 : 17, weight: .medium))
                            if !inline {
                                Image(systemName: "chevron.down").font(.caption2)
                                Spacer(minLength: 0)
                            }
                        }
                        SectionCaption(labState)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("lab")
                .accessibilityLabel("Lab Tech")
                .accessibilityValue(labState)
                Button { session.update { $0.assisted.toggle() } } label: {
                    LabLamp(active: session.edit.assisted, diameter: inline ? 34 : 42)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Toggle Lab Tech")
                .accessibilityValue(session.edit.assisted ? "On" : "Off")
            }
            if !session.stageControls.isEmpty {
                if !inline { Hairline().padding(.vertical, 4) }
                Button { lab = true } label: { figures }
            } else {
                Text(session.edit.slideViewName)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Color.silver)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: inline ? 46 : 99)
        .padding(.horizontal, inline ? 8 : 14)
        .padding(.vertical, 6)
        .foregroundStyle(.white)
        .background(FilmIdentity.panel, in: RoundedRectangle(cornerRadius: 16))
        .popover(isPresented: $lab) { LabPanel(session: session) }
    }

    private var figures: some View {
        let axis = session.axis
        let values = session.live
        return HStack(spacing: 4) {
            figure("Manual", values.offset(axis))
            Spacer(minLength: 2)
            figure("Lab", values.contribution(axis, session.stock))
            Spacer(minLength: 2)
            figure("Total", values.total(axis, session.stock), true)
        }.frame(minHeight: 46).contentShape(Rectangle())
    }

    func figure(_ title: String, _ n: Double, _ total: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: layout.inlineLab ? 9 : 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.silver)
            Text(session.axis.label(n, unit: total && !layout.inlineLab))
                .font(.system(size: layout.inlineLab ? 12 : 15, weight: total ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(total ? .white : Color.silver)
        }
        .lineLimit(1).minimumScaleFactor(0.72)
    }
}

struct LabPanel: View {
    let session: Session
    @Environment(\.dismiss) private var dismiss

    private var source: String {
        if session.edit.subject != nil { return "Selected area" }
        return session.stock.decision?.source == "face" ? "Faces" : "Whole frame"
    }

    var body: some View {
        ToolPanel(width: 410) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    PanelHeading(title: "Lab Tech", caption: session.filmName)
                    PanelSwitch(label: "Lab Tech", enabled: Binding(get: { session.edit.assisted }, set: { enabled in
                        session.update { $0.assisted = enabled }
                    }))
                }
                if session.edit.assisted {
                    Text(session.stock.reason)
                        .font(.system(size: 15)).foregroundStyle(Color.silver)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 0) {
                        SectionCaption("Intent")
                        ForEach(0..<2) { row in
                            HStack(spacing: 0) {
                                ForEach(Intent.allCases.dropFirst(row * 3).prefix(3), id: \.self) { intent in
                                    PanelOption(title: intent.title, selected: session.edit.intent == intent) {
                                        session.update { $0.intent = intent }
                                    }.accessibilityIdentifier("intent-" + intent.rawValue)
                                }
                            }
                        }
                    }
                    HStack {
                        Label(source, systemImage: "viewfinder").foregroundStyle(Color.silver)
                        Spacer()
                        Button(session.edit.subject == nil ? "Spot-meter here" : "Clear selection") {
                            if session.edit.subject == nil { session.selectSubject() }
                            else { session.update { $0.subject = nil } }
                        }.foregroundStyle(Color.marker).frame(minHeight: 44)
                    }.font(.system(size: 15, weight: .medium))
                    if session.canReEvaluateLabTech {
                        HStack(spacing: 10) {
                            Label("Totals held", systemImage: "pin.fill")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Color.silver)
                            Spacer()
                            Button("Re-evaluate Lab Tech") {
                                session.reEvaluateLabTechForCurrentOutput()
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.marker)
                            .frame(minHeight: 36)
                            .accessibilityIdentifier("lab-panel-re-evaluate")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.35), lineWidth: 0.75))
                    }
                } else {
                    Text("Only your manual settings are active.").font(.subheadline).foregroundStyle(Color.silver)
                }
                readings
                Text("Lock a total to keep it when changing film.")
                    .font(.footnote).foregroundStyle(Color.silver)
            }.padding(20)
        }
    }

    private var readings: some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 0) {
            GridRow {
                SectionCaption("Control").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                SectionCaption("Manual")
                SectionCaption("Lab")
                SectionCaption("Total")
                Color.clear.frame(width: 44, height: 24)
            }
            ForEach(session.stock.controls) { c in
                let active = session.stageControls.contains(c) && session.axis == c
                let locked = session.edit.pins.contains(c)
                let reading = session.edit.assisted && session.stock.decision == nil
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Button {
                        let stage = session.editingStage
                        session.activate(c)
                        if session.editingStage != stage { dismiss() }
                    } label: {
                        Text(session.title(for: c)).frame(minHeight: 44)
                    }.foregroundStyle(active ? Color.marker : .white)
                    Text(c.label(session.edit.offset(c)))
                    Text(reading && !locked ? "…" : c.label(session.edit.contribution(c, session.stock)))
                        .foregroundStyle(Color.silver)
                    Text(reading && !locked ? "…" : c.label(session.edit.total(c, session.stock))).bold()
                    Button { session.pin(c) } label: {
                        Image(systemName: locked ? "lock.fill" : "lock.open")
                            .foregroundStyle(locked ? Color.marker : .silver)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.disabled(reading)
                    .accessibilityLabel("\(locked ? "Unlock" : "Lock") \(session.title(for: c)) total")
                }.font(.system(size: 15).monospacedDigit())
            }
        }.lineLimit(1).minimumScaleFactor(0.72).frame(maxWidth: .infinity)
    }
}

private struct FilmPanel: View {
    let session: Session
    let sideBySide: Bool
    let openLab: () -> Void
    @State private var showFinish = false

    private var hasActiveFinish: Bool {
        session.edit.finish != Finish() || session.edit.lens != nil || session.edit.oneLight == true
            || session.edit.stockGrain == true
    }

    var body: some View {
        if sideBySide {
            ToolPanel(width: 792) {
                HStack(alignment: .top, spacing: 0) {
                    StockList(session: session, openLab: openLab, embedded: true)
                        .frame(width: 416)
                    Rectangle().fill(Color.rule).frame(width: 0.5)
                    FinishPanel(session: session, embedded: true)
                        .frame(width: 376)
                }
            }
        } else {
            ToolPanel(width: 416) {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        PanelOption(title: "Film stock", selected: !showFinish, navigation: true) { showFinish = false }
                        PanelOption(title: "Film Settings", selected: showFinish, navigation: true) { showFinish = true }
                            .overlay(alignment: .topTrailing) {
                                if hasActiveFinish && !showFinish {
                                    Circle().fill(Color.marker).frame(width: 6, height: 6)
                                        .offset(x: -10, y: 10)
                                }
                            }
                    }
                    .padding(.horizontal, 20).padding(.top, 10)
                    if showFinish {
                        FinishPanel(session: session, embedded: true, showHeading: false)
                    } else {
                        StockList(session: session, openLab: openLab, embedded: true)
                    }
                }
            }
        }
    }
}

struct StockList: View {
    @Environment(PhotoLibrary.self) private var library
    let session: Session
    var defaultFor: FilmRoll? = nil
    var batch: [Session] = []
    var openLab: (() -> Void)? = nil
    var embedded = false
    var completed: () -> Void = {}
    @State private var applyRoll = false
    private var roll: FilmRoll? { defaultFor ?? library.editorRoll }
    private var changingRoll: Bool { defaultFor != nil || applyRoll }
    private var activeIndex: Int? {
        if let roll, changingRoll { return roll.stockIndex }
        if !batch.allSatisfy({ $0.edit.index == session.edit.index }) { return nil }
        return session.edit.index
    }
    @Environment(\.dismiss) private var dismiss
    @State private var detail = false
    @State private var showUnderReview = false
    @State private var savedStocks: [VirtualStock] = VirtualStock.library(.standard)

    var body: some View {
        if embedded { content }
        else { ToolPanel(width: 436) { content } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
                HStack {
                    PanelHeading(title: changingRoll ? "Roll stock" : batch.isEmpty ? "Film stock" : "Set film",
                                 caption: !changingRoll && batch.isEmpty ? session.filmName : activeIndex.map { session.frame.stocks[$0].name } ?? "Mixed stocks")
                    HStack(spacing: 0) {
                        PanelOption(title: "Frame", selected: !detail, navigation: true) { detail = false }
                        PanelOption(title: "Detail", selected: detail, navigation: true) { detail = true }
                            .accessibilityIdentifier("stock-detail")
                    }.frame(width: 152)
                }
                if let roll, batch.isEmpty {
                    let members = library.members(roll)
                    let linkedCount = members.filter(roll.follows).count
                    let overrides = members.filter { !roll.follows($0) }
                    if defaultFor == nil {
                        HStack(spacing: 0) {
                            PanelOption(title: "This frame", selected: !applyRoll) { applyRoll = false }
                            PanelOption(title: "Roll default", selected: applyRoll) { applyRoll = true }
                        }
                    }
                    if changingRoll {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(linkedCount) linked · \(overrides.count) individual. Each frame keeps its adjustments.")
                                .font(.subheadline).foregroundStyle(Color.silver).fixedSize(horizontal: false, vertical: true)
                            if !overrides.isEmpty {
                                Button {
                                    library.relink(overrides, to: roll)
                                    dismiss()
                                    completed()
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "arrow.counterclockwise")
                                            .font(.subheadline)
                                        Text("Apply \(roll.stockName) to all \(roll.frames.count) frames")
                                            .font(.system(size: 14, weight: .medium))
                                        Spacer(minLength: 0)
                                    }
                                    .foregroundStyle(Color.marker)
                                    .padding(.horizontal, 12).frame(minHeight: 40)
                                    .background(Color.marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.35), lineWidth: 0.75))
                                }
                                .accessibilityIdentifier("relink-all")
                            }
                        }
                    } else if roll.follows(session) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.marker)
                            Text("Following roll stock")
                            Spacer()
                            Text(roll.stockName).foregroundStyle(Color.silver)
                        }
                        .font(.system(size: 14))
                        .frame(minHeight: 34)
                        .accessibilityIdentifier("follow-roll")
                    } else {
                        let otherOverrides = overrides.filter { $0.id != session.id }.count
                        let canPromote = session.edit.canBeRollStock && session.edit.index != roll.stockIndex
                        VStack(spacing: 0) {
                            Button {
                                library.relink([session], to: roll)
                                dismiss()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.uturn.backward").font(.caption.bold()).foregroundStyle(Color.marker)
                                    Text("Use roll stock").font(.system(size: 15, weight: .medium))
                                    Spacer()
                                    Text(roll.stockName).font(.subheadline).foregroundStyle(Color.silver)
                                }
                                .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("follow-roll")
                            if canPromote {
                                Divider().overlay(Color.rule)
                                Button {
                                    library.makeRollDefault(session.edit.index, for: roll, including: session)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "square.stack.3d.up.fill").font(.caption).foregroundStyle(Color.marker)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("Make \(session.stock.name) roll default")
                                                .font(.system(size: 15, weight: .medium))
                                            Text(otherOverrides == 0
                                                 ? "Updates all \(roll.frames.count) frames"
                                                 : "Updates this frame and \(linkedCount) linked · keeps \(otherOverrides) other \(otherOverrides == 1 ? "override" : "overrides")")
                                                .font(.caption).foregroundStyle(Color.silver)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 44).contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("make-roll-default")
                            }
                        }
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.5))
                    }
                } else if !batch.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(batch.count) selected · Set an individual stock on each photograph.")
                            .font(.subheadline).foregroundStyle(Color.silver)
                        if let sheet = library.sheet, batch.contains(where: { !sheet.follows($0) }) {
                            Button {
                                library.relink(batch, to: sheet)
                                dismiss()
                                completed()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.uturn.backward").font(.caption.bold()).foregroundStyle(Color.marker)
                                    Text("Use roll stock").font(.system(size: 15, weight: .medium))
                                    Spacer()
                                    Text(sheet.stockName).font(.subheadline).foregroundStyle(Color.silver)
                                }
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.5))
                            }
                            .accessibilityIdentifier("follow-roll")
                        }
                    }
                }
                let stocks = session.frame.stocks
                if let openLab, !changingRoll {
                    if session.edit.virtual == nil {
                        StockVersionPicker(versions: session.edit.versions, isRaw: session.frame.raw) { version in
                            session.update { $0.selectVersion(version) }
                        }
                    }
                    if session.edit.stockVariant != nil {
                        Text(session.edit.supportsHalation
                             ? "Choose a released version to use Stock Lab."
                             : "Choose a released version to use Stock Lab or halation.")
                            .font(.subheadline).foregroundStyle(Color.silver)
                    } else {
                        Button { dismiss(); openLab() } label: {
                            Label("Open in Stock Lab", systemImage: "square.3.layers.3d")
                                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 44)
                        }.foregroundStyle(Color.marker).disabled(session.stock.axes == nil)
                            .accessibilityIdentifier("open-stock-lab")
                    }
                    let validVirtual = savedStocks.filter { film in stocks.contains { film.valid(for: $0) } }
                    if !validVirtual.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionCaption("My Stocks")
                            ForEach(validVirtual, id: \.self) { film in
                                if let index = stocks.firstIndex(where: { film.valid(for: $0) }) {
                                    HStack(spacing: 8) {
                                        Button {
                                            session.update {
                                                $0.selectStock(index)
                                                $0.virtual = film
                                            }
                                            dismiss()
                                        } label: {
                                            Text(film.name)
                                                .foregroundStyle(session.edit.virtual == film ? Color.marker : .white)
                                                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                                .contentShape(Rectangle())
                                        }
                                        Button {
                                            savedStocks = VirtualStock.remove(film)
                                            if session.edit.virtual == film {
                                                session.update { $0.virtual = nil }
                                            }
                                        } label: {
                                            Image(systemName: "xmark").font(.caption).foregroundStyle(Color.silver)
                                                .frame(width: 36, height: 40).contentShape(Rectangle())
                                        }.accessibilityLabel("Delete \(film.name)")
                                    }
                                }
                            }
                        }
                    }
                    if let virtual = session.edit.virtual {
                        HStack {
                            Text(virtual.name).font(.subheadline).foregroundStyle(Color.marker).lineLimit(1)
                            Spacer()
                            Button("Return to parent") {
                                session.update { $0.virtual = nil }
                            }.font(.subheadline).foregroundStyle(Color.silver).frame(minHeight: 36)
                        }
                    }
                }
                let wide = session.aspect >= 1.55
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: wide ? 2 : 3)
                let sections: [(String, [Int])] = [
                    ("Negative", stocks.indices.filter { stocks[$0].paper && !stocks[$0].isUnderReview }),
                    ("Reversal", stocks.indices.filter { stocks[$0].slide && !stocks[$0].isUnderReview }),
                    ("Instant", stocks.indices.filter { stocks[$0].instant && !stocks[$0].isUnderReview }),
                    ("Original", stocks.indices.filter { stocks[$0].id == "original" }),
                    ("Under Review", stocks.indices.filter { stocks[$0].isUnderReview }),
                ].filter { !$0.1.isEmpty }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(sections, id: \.0) { title, indices in
                            let isReview = title == "Under Review"
                            VStack(alignment: .leading, spacing: 8) {
                                if isReview {
                                    Button { showUnderReview.toggle() } label: {
                                        HStack {
                                            SectionCaption("\(title) (\(indices.count))")
                                            Spacer()
                                            Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                                .font(.caption2).foregroundStyle(Color.silver)
                                        }.frame(minHeight: 36).contentShape(Rectangle())
                                    }
                                } else {
                                    SectionCaption(title)
                                }
                                if !isReview || showUnderReview {
                                    if isReview {
                                        VStack(alignment: .leading, spacing: 14) {
                                            ForEach(Stock.underReviewSubgroups(in: stocks), id: \.0) { category, subIndices in
                                                VStack(alignment: .leading, spacing: 8) {
                                                    Text("\(category.title.uppercased()) (\(subIndices.count))")
                                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                        .tracking(1.1)
                                                        .foregroundStyle(Color.silver.opacity(0.75))
                                                    stockGrid(subIndices, columns: columns, wide: wide, activeIndex: activeIndex)
                                                }
                                            }
                                        }
                                    } else {
                                        stockGrid(indices, columns: columns, wide: wide, activeIndex: activeIndex)
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxHeight: 500)
                .onAppear {
                    savedStocks = VirtualStock.library(.standard)
                    if session.stock.isUnderReview { showUnderReview = true }
                }
                if let index = stocks.firstIndex(where: { $0.id == "neutral" }) {
                    let active = activeIndex == index
                    Divider()
                    Button { choose(index) } label: {
                        HStack(spacing: 14) {
                            thumbnail(stocks[index], size: CGSize(width: 78, height: 48), active: active)
                            Text("Neutral").font(.system(size: 15, weight: .medium))
                            Text("sRGB").font(.caption.monospaced()).foregroundStyle(Color.silver)
                            Spacer()
                            if active { Image(systemName: "checkmark") }
                        }.foregroundStyle(active ? Color.marker : .white).contentShape(Rectangle())
                    }.accessibilityIdentifier("neutral")
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(20)
    }

    private func stockGrid(_ indices: [Int], columns: [GridItem], wide: Bool, activeIndex: Int?) -> some View {
        let stocks = session.frame.stocks
        return LazyVGrid(columns: columns, spacing: 13) {
            ForEach(indices, id: \.self) { index in
                let item = stocks[index]
                let active = activeIndex == index && (changingRoll || session.edit.virtual == nil)
                Button { choose(index) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            thumbnail(item, size: geo.size, active: active)
                        }.frame(height: wide ? 92 : min(148, max(88, 120 / session.aspect)))
                        HStack(spacing: 4) {
                            Text(item.name).font(.system(size: 15, weight: .medium))
                            Spacer(minLength: 0)
                            if active { Image(systemName: "checkmark").font(.caption.bold()) }
                        }
                        .foregroundStyle(active ? Color.marker : .white)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    }.contentShape(Rectangle())
                }
                .accessibilityLabel(item.name + ", " + item.family)
                .accessibilityIdentifier(item.id)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    func thumbnail(_ item: Stock, size: CGSize, active: Bool) -> some View {
        let port = Viewport(size: size, aspect: session.aspect)
        let region = port.crop(point: session.point, tileAspect: size.width / max(1, size.height))
        let print = detail ? session.printView(stock: item, crop: region) : session.printView(stock: item)
        return print.aspectRatio(detail ? size.width / max(1, size.height) : print.aspect, contentMode: .fit)
            .frame(width: size.width, height: size.height).clipped()
            .background(Color.surround)
            .overlay { if active { ProofOutline() } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func choose(_ index: Int) {
        if let roll, changingRoll {
            library.setDefault(index, for: roll)
        } else {
            for s in batch.isEmpty ? [session] : batch {
                s.useStock(index, individual: library.owner(s) != nil)
            }
        }
        dismiss()
        completed()
    }
}
