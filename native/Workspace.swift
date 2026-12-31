import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Wordmark: View {
    let size: CGFloat
    var body: some View {
        HStack(spacing: size * 0.5) {
            FilmMark(width: size * 1.5).accessibilityHidden(true)
            Text("Film Computer").font(.system(size: size, weight: .semibold)).tracking(-0.48)
        }
    }
}

private struct CommandBar: View {
    @ObservedObject var m: Studio
    @Binding var immersive: Bool
    @Binding var lightTable: Bool
    let font: CGFloat
    let inset: CGFloat
    let width: CGFloat
    var compact: Bool { width < 1240 }
    var view: String { m.mode == "detail" ? m.detailOrigin : m.mode }
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    var documents: some View {
        Menu {
            Button("Open photograph…") { m.open() }
            Button("Sample") { m.sample() }
            Button("Load recipe…") { m.loadRecipe() }.disabled(!m.hasImage || m.waiting)
            Divider()
            Button("Without assist") { m.setMode("unassisted") }.disabled(!m.hasImage)
            Button("Final proof") { m.setMode("proof") }.disabled(!m.hasImage)
            Divider()
            Button("Zero manual offsets") {
                m.edit.manual = Edit().manual
                m.changed()
            }.disabled(!m.hasImage)
            Button("Reset edit") {
                m.edit = Edit(material: m.edit.material, slide_stock: m.edit.slide_stock,
                              negative_stock: m.edit.negative_stock, instant_stock: m.edit.instant_stock,
                              virtual: m.edit.virtual, raw: m.isRaw)
                m.picking = false
                m.changed()
            }.disabled(!m.hasImage)
            if m.hasImage {
                Divider()
                Text(m.name)
                Text(m.meta)
                if let exif = m.photoMetadata {
                    if let camera = exif.camera { Text(camera) }
                    if let lens = exif.lens { Text(lens) }
                    if let exposure = exif.exposureLine { Text(exposure) }
                    if let date = exif.captureDate { Text("Captured " + date) }
                }
                Text(m.proofLabel)
                if !m.info.isEmpty { Text(m.info) }
            }
        } label: {
            Image(systemName: "folder").font(.system(size: font - 1))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(silver)
            .accessibilityLabel("Open, recipes and proof modes")
            .help("Open (⌘O), sample, recipe and proof modes\n\(m.name)  \(m.meta)")
    }
    func stage(_ stage: EditingStage) -> some View {
        let active = view == "current" && m.editingStage == stage
        let enabled = m.hasImage && (stage == .develop || m.supportsOutput)
        let hint: String
        switch stage {
        case .develop: hint = "Choose film, exposure, filters and grain"
        case .output: hint = "Choose how to print, scan or view the developed film"
        case .finish: hint = "Adjust the digital image in a draft. Apply to keep or Cancel to return."
        }
        return Button { m.selectStage(stage) } label: {
            Text(stage.rawValue)
                .font(.system(size: 13, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? p.ink : p.inkSecondary)
                .frame(height: 52)
                .overlay(alignment: .trailing) {
                    if stage == .finish, m.edit.activeScan != nil {
                        Circle().fill(p.coral).frame(width: 5, height: 5).offset(x: 10)
                    }
                }
                .overlay(alignment: .bottom) { if active { NavigationRule() } }
                .frame(width: 68).contentShape(Rectangle())
        }
        .accessibilityIdentifier("stage-" + stage.rawValue.lowercased())
        .accessibilityAddTraits(active ? .isSelected : [])
        .disabled(!enabled)
        .help(enabled ? hint : "Open a color negative or slide for this stage.")
    }

    func mode(_ id: String, _ title: String, icon: String) -> some View {
        let active = view == id
        return Button { m.setMode(id) } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? p.ink : p.inkSecondary)
                .frame(width: 24, height: 28).contentShape(Rectangle())
                .overlay(alignment: .bottom) { if active { NavigationRule() } }
        }.accessibilityLabel(title).help(title)
            .accessibilityAddTraits(active ? .isSelected : []).disabled(!m.hasImage)
    }
    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            FrameNavigation(m: m)
            if m.currentRoll == nil && m.currentID == nil { Wordmark(size: 15.5) }
            documents
            if m.hasImage && !compact {
                OpticalHairline(vertical: true).frame(height: 14)
                Text(m.name.uppercased())
                    .font(.system(size: 9.5, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: 165, alignment: .leading)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                stage(.develop)
                stage(.output)
                stage(.finish)
            }.fixedSize()
            Spacer(minLength: 8)
            mode("compare", "Compare", icon: "rectangle.split.2x2")
            mode("strips", "Test strips", icon: "rectangle.split.3x1")
            OpticalHairline(vertical: true).frame(height: 16)
            Button { m.showProofsSheet = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: m.pinnedProof != nil ? "pin.fill" : "clock.arrow.circlepath")
                        .font(.system(size: 12))
                        .foregroundStyle(m.pinnedProof != nil ? p.coral : p.inkSecondary)
                    if !compact {
                        Text("Proofs").font(.system(size: 12.5))
                            .foregroundStyle(m.pinnedProof != nil ? p.ink : p.inkSecondary)
                    }
                }
                .frame(height: 28).contentShape(Rectangle())
            }.accessibilityLabel("Proofs").disabled(!m.hasImage).help("Named proofs, persistent edit history, and Pin & Compare")
            Button { m.undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 22, height: 28).contentShape(Rectangle())
            }.disabled(!m.canUndo).opacity(m.canUndo ? 1 : 0.35).accessibilityLabel("Undo").help("Undo (⌘Z)")
            Button { m.undo(true) } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 22, height: 28).contentShape(Rectangle())
            }.disabled(!m.canRedo).opacity(m.canRedo ? 1 : 0.35).accessibilityLabel("Redo").help("Redo (⇧⌘Z)")
            OpticalHairline(vertical: true).frame(height: 16)
            OpticalModeToggle(lightTable: $lightTable)
            if m.mode == "current" && m.hasImage {
                Button { immersive = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12))
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 22, height: 28).contentShape(Rectangle())
                }.keyboardShortcut("f", modifiers: [.command, .shift])
                    .accessibilityLabel("Hide tools").help("Hide tools (⇧⌘F)")
            }
            Menu {
                Button("JPEG and recipe…") { m.save(accelerated: true, jpeg: true) }
                Button("16-bit PNG and recipe…") { m.save(accelerated: true) }
                Button("16-bit TIFF and recipe…") { m.save(tiff: true, accelerated: true) }
                Divider()
                Button("Batch Export…") { m.showBatchExportSheet = true; m.batchExportRepeatLast = false }
                Button("Repeat last export setup…") { m.showBatchExportSheet = true; m.batchExportRepeatLast = true }
            } label: {
                Text("Export ↗")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.invInk)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(p.invInk)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(p.invBg, in: RoundedRectangle(cornerRadius: 6))
            .disabled(!m.hasImage || m.waiting || !m.error.isEmpty)
            .opacity(!m.hasImage || m.waiting || !m.error.isEmpty ? 0.45 : 1)
            .help("Export the active edit with its recipe")
        }
        .padding(.leading, inset).padding(.trailing, 20)
        .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(p.ink).frame(height: 54).background(p.rail)
    }
}

private struct MagnificationBar: View {
    @ViewState private var cropping = false
    @ObservedObject var m: Studio
    let font: CGFloat

    func zoom(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(label).frame(height: 28).contentShape(Rectangle()) }
    }
    var body: some View {
        let detail = m.mode == "detail"
        HStack(spacing: 7) {
            Button { cropping = true } label: { Image(systemName: "crop") }
                .help("Crop & Straighten").accessibilityLabel("Crop and straighten").disabled(!m.hasImage || m.exporting)
                .foregroundStyle((m.edit.crop == nil && m.edit.geometry == nil) ? silver : accent)
                .sheet(isPresented: $cropping) {
                    CropEditor(size: m.originalSize, current: m.edit.crop, currentGeometry: m.edit.geometry,
                               load: m.cropProof, apply: m.setCrop)
                        .frame(width: 760, height: 630)
                }
            Button { m.splitDetail.toggle() } label: { Image(systemName: "rectangle.split.2x1") }
                .foregroundStyle(m.splitDetail ? accent : silver).help("Split detail").disabled(m.mode != "current")
            zoom("Fit") { m.fitPhoto() }.keyboardShortcut("0").help("Fit (⌘0)")
                .foregroundStyle(!detail ? .white : silver)
            zoom("1:1") {
                if !detail, m.mode == "current", let p = m.scalePoint { m.point = [p.x, p.y] }
                m.magnify(1)
            }.keyboardShortcut("1").help("Actual pixels (⌘1)").accessibilityLabel("Actual pixels")
                .foregroundStyle(detail && abs(m.zoom - 1) < 0.01 ? .white : silver)
            Menu {
                Button("Zoom in") { m.stepZoom(inward: true) }
                Button("Zoom out") { m.stepZoom(inward: false) }
                Divider()
                ForEach(m.inspection.levels, id: \.self) { level in
                    Button("\(Int(level * 100))%") { m.magnify(level) }
                }
            } label: {
                if detail { Text("\(Int(m.zoom * 100))%").monospacedDigit() }
                else { Image(systemName: "magnifyingglass") }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(silver)
                .accessibilityLabel("Zoom level").help("Zoom level and steps (⌘− / ⌘=)")
        }.buttonStyle(.plain).font(.system(size: max(12, font * 0.88))).foregroundStyle(silver)
            .lineLimit(1).minimumScaleFactor(0.8)
            .disabled(!m.canInspect)
    }
}

/// Both views use the same transparency and metering decision. A stored
/// digital finish is visible only on the Lab Scan tile.
private struct SlideOutputs: View {
    @ObservedObject var m: Studio
    let layout: DeckLayout
    @ViewState private var previews: [String: NSImage] = [:]
    @ViewState private var previewIssue = ""

    var body: some View {
        HStack(spacing: 3) {
            tile("lightbox", "Lightbox", "View the transparency against a D50 lamp")
            tile("lab_scan", "Lab Scan", "Use the clear film base as white and include the saved finish")
        }
        .task(id: previewKey) {
            previews = [:]
            previewIssue = ""
            for id in ["lightbox", "lab_scan"] {
                do {
                    try Task.checkCancellation()
                    let finish = id == "lab_scan" ? m.edit.scanForScanWorkspace() : nil
                    let (image, _, _) = try await m.renderScanPreview(
                        scan: finish, slideViewOverride: id, edge: 520)
                    try Task.checkCancellation()
                    previews[id] = image
                } catch {
                    if Task.isCancelled { return }
                    previewIssue = error.localizedDescription
                }
            }
        }
    }

    private struct Key: Equatable { let document: Int; let edit: Edit }

    // Changing only the selected view should leave both proofs in place.
    private var previewKey: Key {
        var reference = m.edit
        let finish = reference.scanForScanWorkspace()
        reference.slide_view = "lab_scan"
        reference.storeScan(finish)
        return Key(document: m.document, edit: reference)
    }

    private func tile(_ id: String, _ name: String, _ detail: String) -> some View {
        let selected = m.edit.effectiveSlideView == id
        return Button { m.applySlideView(id) } label: {
            VStack(spacing: 4) {
                Text(name).font(.system(size: layout.font, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : silver).frame(height: 30)
                Rectangle().fill(FilmIdentity.panel)
                    .frame(height: layout.strip + 55)
                    .overlay {
                        if let image = previews[id] {
                            GeometryReader { geo in
                                let point = m.scalePoint ?? CGPoint(x: 0.5, y: 0.5)
                                let zoom = max(geo.size.width / image.size.width, geo.size.height / image.size.height)
                                let w = image.size.width * zoom, h = image.size.height * zoom
                                Image(nsImage: image).resizable().frame(width: w, height: h)
                                    .offset(x: max(geo.size.width - w, min(0, geo.size.width / 2 - point.x * w)),
                                            y: max(geo.size.height - h, min(0, geo.size.height / 2 - point.y * h)))
                            }.allowsHitTesting(false).accessibilityHidden(true)
                        } else if previewIssue.isEmpty {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Preview unavailable").foregroundStyle(silver)
                        }
                    }
                    .clipped()
                    .overlay { if selected { ProofOutline() } }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(previewIssue.isEmpty ? detail : previewIssue)
    }
}

private struct OutputControl: View {
    @ObservedObject var m: Studio
    let layout: DeckLayout

    var body: some View {
        let active = NegativeOutputCode(rawValue: m.edit.scanOutputID) ?? .endura
        Menu {
            Picker("Output", selection: Binding(get: { m.edit.scanOutputID }, set: { m.selectPrintOutput($0) })) {
                ForEach(NegativeOutputCode.allCases) { code in
                    Text(code.title).tag(code.rawValue)
                }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Compare 5 Outputs…") { m.openScan(compareOutputs: true) }
        } label: {
            DeckLabel(layout: layout, name: active.title, subtitle: m.edit.versionedName)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityIdentifier("output-picker")
        .accessibilityLabel("Output")
        .accessibilityValue(active.title)
        .help("Choose paper, cinema print film or a direct negative scan")
        Button { m.openScan(compareOutputs: true) } label: {
            Label("Compare 5", systemImage: "square.grid.2x2")
                .font(.system(size: max(12, layout.font * 0.88)))
                .foregroundStyle(silver).frame(height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.leading, 15)
            .accessibilityIdentifier("output-compare")
            .help("Compare saved finishes for all five outputs")
    }
}

private struct ControlDeck: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let layout: DeckLayout

    private var calibrationLink: some View {
        let correction = [Adjustment.warmth, .tint].first { $0.read(m.edit) != 0 || m.edit.locks.contains($0.rawValue) }
        return Button {
            m.selectStage(.develop, filmCalibration: true)
            if m.filmCalibrationOpen { scale.select(correction ?? .warmth, on: m) }
        } label: {
            HStack(spacing: 8) {
                if correction != nil { Circle().fill(accent).frame(width: 5, height: 5) }
                SmallCap("Advanced")
                Text("Film Calibration").font(.system(size: layout.font * 0.94, weight: .medium))
                Image(systemName: "chevron.right").font(.system(size: layout.font * 0.74, weight: .medium))
            }.foregroundStyle(silver).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("Advanced Film Calibration")
            .accessibilityIdentifier("film-calibration")
            .accessibilityValue(correction != nil ? "Adjusted" : "Default")
            .help("Adjust Warmth and Tint for both Lightbox and Lab Scan")
    }

    var parameters: some View {
        let axes = m.stageControls
        return HStack(spacing: 4) {
            if m.filmCalibrationOpen {
                Button { m.selectStage(.develop) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: layout.font * 0.74, weight: .medium))
                        Text("Film Exposure").font(.system(size: layout.font * 0.94, weight: .medium))
                    }.foregroundStyle(silver).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Back to Film Exposure")
                    .help("Return to Film Exposure and keep the calibration")
                Spacer()
            }
            ForEach(axes, id: \.self) { control in
                if control != axes.first { Spacer(minLength: 4) }
                Parameter(axis: control, m: m, scale: scale, size: layout.font)
            }
            if axes == [.film] {
                Spacer()
                if m.edit.material == "reversal" {
                    calibrationLink
                } else {
                    Button { m.selectStage(.output) } label: {
                        HStack(spacing: 8) {
                            SmallCap("Output")
                            Text(NegativeOutputCode(rawValue: m.edit.scanOutputID)?.title ?? "Output")
                                .font(.system(size: layout.font * 0.94, weight: .medium))
                            Image(systemName: "chevron.right").font(.system(size: layout.font * 0.74, weight: .medium))
                        }.foregroundStyle(silver).frame(height: 30).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Choose the output and adjust its balance")
                }
            }
        }.lineLimit(1).padding(.horizontal, min(17, layout.width * 0.008))
    }
    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: max(8, layout.strip * 0.18)) {
                if m.editingStage == .output && m.edit.material == "negative" {
                    OutputControl(m: m, layout: layout)
                } else {
                    FilmControl(m: m, layout: layout)
                }
                MagnificationBar(m: m, font: layout.font).padding(.leading, layout.width < 1120 ? 12 : 16)
            }
            .padding(.leading, layout.gap * 0.8).padding(.trailing, 10).frame(width: layout.stock)
            Hairline(vertical: true).frame(height: layout.deck - 44)
            VStack(spacing: 4) {
                if m.stageControls.isEmpty {
                    SlideOutputs(m: m, layout: layout)
                } else {
                    parameters
                    VisualStrip(m: m, scale: scale, height: layout.strip)
                }
            }.frame(width: layout.middle).padding(.horizontal, layout.gap)
            Hairline(vertical: true).frame(height: layout.deck - 44)
            LabReadout(m: m, scale: scale, axis: scale.key(m).axis, layout: layout)
                .padding(.horizontal, layout.gap * 0.85).frame(width: layout.lab)
        }.frame(width: layout.width, height: layout.deck).disabled(!m.hasImage)
            .onChange(of: m.stageControls, initial: true) { _, _ in
                scale.select(scale.key(m).axis, on: m)
            }
            .background {
                // Keep exact nudges available even after clicking in the photograph.
                let axis = scale.key(m).axis
                ForEach([true, false], id: \.self) { fine in
                    let step = fine || axis.unit.isEmpty ? 0.01 : 0.1
                    Button("Decrease") { axis.set(axis.read(m.edit) - step, on: m) }
                        .keyboardShortcut(.leftArrow, modifiers: fine ? [.shift] : [])
                    Button("Increase") { axis.set(axis.read(m.edit) + step, on: m) }
                        .keyboardShortcut(.rightArrow, modifiers: fine ? [.shift] : [])
                }.opacity(0).disabled(!m.hasImage || m.stageControls.isEmpty).allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

/// Film Computer v3 ("Optical Instrument") Dedicated Right-Hand Rail for Mac Darkroom.
private struct OpticalInstrumentRail: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    let layout: DeckLayout
    var railWidth: CGFloat = 404
    var compactHeight: Bool = false
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var showStockPopover = false
    @ViewState private var showLabPopover = false
    @ViewState private var showPrecise = false

    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
    private var axis: Adjustment { scale.key(m).axis }
    private var axisValue: Double { scale.audition(m)?.metadata["value"] ?? axis.read(m.edit) }
    private var diverged: Bool {
        guard let id = m.currentID, let roll = m.currentRoll else { return false }
        return m.library.frames[id]?.follows(roll) == false
    }

    var body: some View {
        let manual = axis.read(m.edit)
        let total = m.values[axis.rawValue] ?? manual
        let pending = (m.waiting && !m.refining) || !m.hasImage || !m.error.isEmpty
        let rebate = ArchivalRebateBadge.parseMetadata(stockID: m.edit.stockID, stockName: m.edit.versionedName, family: m.edit.material)
        let domain = axis.domain(at: axisValue)
        let axes = m.stageControls

        VStack(spacing: 0) {
            // CELL 01: LENS-BARREL HERO READOUT + CIRCULAR PHOTOCHEMICAL RETICLE
            VStack(alignment: .leading, spacing: compactHeight ? 6 : 11) {
                OpticalSectionHeader(
                    title: "01 / \(axis.title(for: m.edit))",
                    detail: "\(axis.shortNumber(domain.lowerBound)) … \(axis.shortNumber(domain.upperBound, units: true))"
                )
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: compactHeight ? 7 : 12) {
                        Button {
                            showPrecise = true
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(axis.number(axisValue))
                                    .font(.system(size: compactHeight ? 36 : 46, weight: .light).monospacedDigit())
                                    .tracking(-2.0)
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                if !axis.unit.isEmpty {
                                    Text(axis.unit.trimmingCharacters(in: .whitespaces))
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .tracking(1.1)
                                        .foregroundStyle(p.inkSecondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showPrecise, arrowEdge: .leading) {
                            ParameterEditorPopover(axis: axis, m: m, scale: scale) { showPrecise = false }
                                .environment(\.opticalLightTable, lightTable)
                        }
                        .help("Click for precise numeric entry, Auto RAW exposure, or lock")

                        // Stage axis chips
                        HStack(spacing: 5) {
                            if m.filmCalibrationOpen {
                                railPill("‹ Film EV", active: false) { m.selectStage(.develop) }
                            }
                            ForEach(axes, id: \.self) { ctrl in
                                let sel = ctrl == axis
                                let short = ctrl == .film ? "Film EV" : (ctrl == .paper ? "Print EV" : ctrl.title)
                                railPill(short, active: sel) {
                                    scale.select(ctrl, on: m)
                                }
                            }
                            if axes == [.film] && m.edit.material == "reversal" {
                                railPill("Calib ▸", active: false) {
                                    m.selectStage(.develop, filmCalibration: true)
                                    scale.select(.warmth, on: m)
                                }
                                .accessibilityIdentifier("film-calibration")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    reticleView(domain: domain, size: compactHeight ? 94 : 124)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, compactHeight ? 8 : 13)

            OpticalHairline()

            // CELL 02: OUTPUT BAR + ETCHED OPTICAL CALIPER VERNIER
            VStack(spacing: compactHeight ? 5 : 8) {
                if m.editingStage == .output && m.edit.material == "negative" {
                    negativeOutputBar
                } else if m.editingStage == .output && m.edit.material == "bw" {
                    bwOutputBar
                }
                if m.stageControls.isEmpty {
                    SlideOutputs(m: m, layout: layout)
                        .frame(maxWidth: .infinity)
                } else {
                    VisualVernierControl(m: m, scale: scale)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, compactHeight ? 7 : 10)

            OpticalHairline()

            // CELL 03: ARCHIVAL 35MM REBATE + 81λ SPECTRAL SENSITIVITY + PHYSICAL OPTICAL GLASS FILTERS
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: compactHeight ? 8 : 11) {
                    OpticalSectionHeader(
                        title: "02 / EMULSION & OPTICS",
                        detail: m.edit.material != "neutral" && m.edit.stock_variant == nil ? "STOCK LAB ↗" : ""
                    ) {
                        if !(m.waiting && !m.refining) && m.error.isEmpty {
                            m.inStockLab = true
                        }
                    }

                    // Archival 35mm Rebate Specimen + Stock Title (opens full FilmControl catalog popover)
                    HStack(alignment: .center, spacing: 13) {
                        Button { showStockPopover.toggle() } label: {
                            HStack(spacing: 13) {
                                ArchivalRebateBadge(
                                    chemistry: rebate.chem,
                                    balance: rebate.bal,
                                    speed: rebate.speed,
                                    diverged: diverged
                                )
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(m.edit.versionedName)
                                            .font(.system(size: 17.5, weight: .medium))
                                            .tracking(-0.4)
                                            .foregroundStyle(p.ink)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(p.inkSecondary)
                                    }
                                    Text("\(m.edit.material.uppercased()) · \(m.edit.outputCaption.uppercased())")
                                        .font(.system(size: 9, design: .monospaced))
                                        .tracking(0.8)
                                        .foregroundStyle(diverged ? p.coral : p.inkSecondary)
                                        .lineLimit(1)

                                    // Format gate strip
                                    HStack(spacing: 4) {
                                        ForEach([16, 36, 56, 90], id: \.self) { mm in
                                            let on = Int(m.edit.finish.gate_mm) == mm
                                            Button {
                                                m.edit.finish.gate_mm = Double(mm)
                                                m.changed(slow: true)
                                            } label: {
                                                Text("\(mm)mm")
                                                    .font(.system(size: 8.5, weight: on ? .semibold : .medium, design: .monospaced))
                                                    .foregroundStyle(on ? p.invInk : p.inkSecondary)
                                                    .frame(maxWidth: .infinity)
                                                    .padding(.vertical, 4)
                                                    .background(on ? p.invBg : p.elevated, in: RoundedRectangle(cornerRadius: 4.5))
                                                    .overlay(RoundedRectangle(cornerRadius: 4.5).strokeBorder(on ? p.invBg : p.line, lineWidth: 0.6))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.top, 4)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showStockPopover, arrowEdge: .leading) {
                            FilmControlPopover(m: m, layout: layout) { showStockPopover = false }
                                .environment(\.opticalLightTable, lightTable)
                        }
                    }

                    // Live 81λ Spectral Sensitivity Datasheet + Wratten Transmittance Overlay
                    SpectralSensitivityCard(
                        stockID: m.edit.stockID,
                        mountedFilter: m.edit.lens,
                        mountedBWFilter: m.edit.material == "bw" ? m.edit.bw_filter : nil,
                        chartHeight: compactHeight ? 30 : (m.editingStage == .output ? 38 : 48)
                    )

                    // High-Fidelity Inline Physical Multi-Coated Optical Glass Filter Bay
                    if m.edit.material == "bw" {
                        BWWrattenBayInline(
                            mounted: Binding(
                                get: { m.edit.bw_filter },
                                set: { m.edit.bw_filter = $0; m.changed() }
                            ),
                            stockID: m.edit.stockID
                        )
                    } else if m.edit.material != "neutral" {
                        OpticalFilterBayInline(
                            mounted: Binding(
                                get: { m.edit.lens },
                                set: { m.edit.lens = $0; m.changed() }
                            ),
                            stockID: m.edit.stockID
                        ) {
                            if let photo = m.filterProof {
                                LinkedCrop(image: photo, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, compactHeight ? 10 : 14)
                .padding(.bottom, 8)
            }
            .frame(maxHeight: .infinity)

            // Calibrated Emulsion Physics Micro-Gauges
            HStack(spacing: 12) {
                physicsGauge("GRAIN", value: m.edit.finish.grain) {
                    m.edit.finish.grain = stepPhysics(m.edit.finish.grain); m.changed(slow: true)
                }
                physicsGauge("HALATION", value: m.edit.finish.halation) {
                    m.edit.finish.halation = stepPhysics(m.edit.finish.halation); m.changed(slow: true)
                }
                physicsGauge("DIFFUSION", value: m.edit.finish.diffusion) {
                    m.edit.finish.diffusion = stepPhysics(m.edit.finish.diffusion); m.changed(slow: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, compactHeight ? 7 : 10)
            .overlay(alignment: .top) { OpticalHairline() }

            OpticalHairline()

            // CELL 04: DARKROOM PHOTOMETER (LAB TECH) + LEDGER + EXPORT CTA
            VStack(spacing: compactHeight ? 7 : 11) {
                HStack(spacing: 10) {
                    OpticalMeterSwitch(isOn: m.edit.assist) {
                        m.edit.assist.toggle()
                        m.picking = false
                        m.changed()
                    }
                    .accessibilityLabel("Toggle Lab Tech")

                    Button { showLabPopover.toggle() } label: {
                        Text("Lab Tech")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(p.ink)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showLabPopover, arrowEdge: .leading) {
                        LabReadoutPopover(m: m, scale: scale, axis: axis) { showLabPopover = false }
                            .environment(\.opticalLightTable, lightTable)
                    }

                    Spacer()

                    Button { showLabPopover.toggle() } label: {
                        Text(m.edit.intent.uppercased())
                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(p.inkSecondary)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(p.elevated, in: RoundedRectangle(cornerRadius: 4.5))
                            .overlay(RoundedRectangle(cornerRadius: 4.5).strokeBorder(p.line, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)

                    Text(!m.edit.assist ? "OFF" : (m.status == "apply" ? "ACTIVE" : "STANDBY"))
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(p.inkSecondary)
                }

                OpticalLedger(items: [
                    .init(label: "MANUAL", value: axis.number(manual)),
                    .init(label: "LAB", value: pending ? "—" : axis.number(total - manual)),
                    .init(label: "TOTAL", value: pending ? "—" : axis.number(total, units: true)),
                ])
                .onTapGesture { showLabPopover.toggle() }

                Button {
                    m.save(accelerated: true)
                } label: {
                    HStack(spacing: 7) {
                        Text("Export 16-bit + Recipe")
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(p.invInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(p.invBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!m.hasImage || m.waiting || !m.error.isEmpty)
                .opacity(!m.hasImage || m.waiting || !m.error.isEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, compactHeight ? 10 : 14)
        }
        .frame(width: railWidth)
        .background(p.rail)
        .disabled(!m.hasImage)
        .onChange(of: m.stageControls, initial: true) { _, _ in
            scale.select(scale.key(m).axis, on: m)
        }
        .task(id: (m.hasImage && !m.isDragging) ? scale.key(m) : nil) {
            if !m.hasImage { scale.clear(); return }
            guard !m.isDragging else { return }
            await scale.refresh(m, request: scale.key(m))
        }
        .background {
            ForEach([true, false], id: \.self) { fine in
                let step = fine || axis.unit.isEmpty ? 0.01 : 0.1
                Button("Decrease") { axis.set(axis.read(m.edit) - step, on: m) }
                    .keyboardShortcut(.leftArrow, modifiers: fine ? [.shift] : [])
                Button("Increase") { axis.set(axis.read(m.edit) + step, on: m) }
                    .keyboardShortcut(.rightArrow, modifiers: fine ? [.shift] : [])
            }.opacity(0).disabled(!m.hasImage || m.stageControls.isEmpty).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func reticleView(domain: ClosedRange<Double>, size: CGFloat = 134) -> some View {
        if m.editingStage == .output && m.edit.material == "negative" {
            OpticalReticleView(
                mode: .colorHead(
                    warmth: Adjustment.warmth.read(m.edit),
                    tint: Adjustment.tint.read(m.edit),
                    value: axisValue,
                    domain: domain
                ),
                size: size,
                onBegin: { m.groupDrag(true) },
                onColorDrag: { w, t in
                    Adjustment.warmth.set(w, on: m)
                    Adjustment.tint.set(t, on: m)
                },
                onCommit: { m.groupDrag(false) }
            )
        } else {
            OpticalReticleView(
                mode: .sensitometer(
                    ev: axisValue,
                    domain: domain,
                    slide: m.edit.material == "reversal"
                ),
                size: size,
                onBegin: { m.groupDrag(true) },
                onValueDelta: { delta in
                    let span = domain.upperBound - domain.lowerBound
                    axis.set(axis.read(m.edit) + delta * span * 0.45, on: m)
                },
                onCommit: { m.groupDrag(false) }
            )
        }
    }

    private var bwOutputBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    ForEach(Array(BWPaperTone.allCases.enumerated()), id: \.element) { idx, tone in
                        if idx > 0 { OpticalHairline(vertical: true).frame(height: 24) }
                        let active = (m.edit.bw_tone ?? .neutralFB) == tone
                        Button {
                            m.edit.bw_tone = tone == .neutralFB ? nil : tone
                            m.changed()
                        } label: {
                            Text(tone.shortTitle.uppercased())
                                .font(.system(size: 8.5, weight: active ? .semibold : .medium, design: .monospaced))
                                .tracking(0.5)
                                .foregroundStyle(active ? p.invInk : p.inkSecondary)
                                .frame(maxWidth: .infinity).frame(height: 24)
                                .background(active ? p.invBg : Color.clear)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Button {
                    if m.edit.isBWSplitGrade {
                        m.edit.bw_split_soft = nil
                        m.edit.bw_split_hard = nil
                    } else {
                        m.edit.bw_split_soft = 0.0
                        m.edit.bw_split_hard = 0.0
                    }
                    m.changed()
                } label: {
                    Text(m.edit.isBWSplitGrade ? "SPLIT G0+G5" : "SPLIT")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(0.5)
                        .foregroundStyle(m.edit.isBWSplitGrade ? p.signal : p.inkSecondary)
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(m.edit.isBWSplitGrade ? p.signal : p.line, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .help("Toggle true physical Split-Grade printing (Soft Grade 0 highlights + Hard Grade 5 shadows).")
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
                    label: String(format: "Multigrade (G%.1f)", m.edit.effectiveBWGrade),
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
        }
    }

    private var negativeOutputBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(NegativeOutputCode.allCases) { code in
                    let active = m.edit.scanOutputID == code.rawValue
                    let short: String = {
                        switch code {
                        case .crystalArchive: return "CA II"
                        case .kodak2383: return "2383"
                        case .labScanM: return "Scan M"
                        case .drumScan: return "Drum"
                        default: return "Endura"
                        }
                    }()
                    Button { m.selectPrintOutput(code.rawValue) } label: {
                        Text(short.uppercased())
                            .font(.system(size: 9, weight: active ? .semibold : .medium, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(active ? p.invInk : p.inkSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(active ? p.invBg : Color.clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if code != NegativeOutputCode.allCases.last {
                        OpticalHairline(vertical: true).frame(height: 24)
                    }
                }
            }
            .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityIdentifier("output-picker")

            Button { m.openScan(compareOutputs: true) } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .frame(width: 28, height: 26)
                    .background(p.elevated, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.line, lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("output-compare")
            .help("Compare all 5 outputs side-by-side")
        }
    }

    private func railPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: active ? .semibold : .medium, design: .monospaced))
                .tracking(0.7)
                .foregroundStyle(active ? p.invInk : p.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(active ? p.invBg : p.elevated, in: RoundedRectangle(cornerRadius: 5.5))
                .overlay(RoundedRectangle(cornerRadius: 5.5).strokeBorder(active ? p.invBg : p.line, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private func stepPhysics(_ v: Double) -> Double {
        v >= 1.5 ? 0.5 : (v + 0.5)
    }

    private func physicsGauge(_ label: String, value: Double, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(label)
                        .font(.system(size: 8, weight: .medium, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(p.inkSecondary)
                    Spacer(minLength: 2)
                    Text(String(format: "%.2f×", value))
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(p.ink)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(p.lineStrong).frame(height: 2)
                        Capsule().fill(p.ink).frame(width: geo.size.width * CGFloat(min(1, max(0, value / 2.0))), height: 2)
                        Rectangle().fill(p.inkSecondary).frame(width: 1, height: 6).offset(x: geo.size.width * 0.5)
                    }
                }
                .frame(height: 6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Desktop: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    @Environment(\.displayScale) private var backing
    @AppStorage("opticalLightTable") private var lightTable = false
    @AppStorage("opticalShowStrip") private var showLinkedStrip = false
    @ViewState private var showLabHint = false
    @ViewState private var immersive = false
    @ViewState private var cropping = false
    var titleInset: CGFloat = 87

    @ViewBuilder func canvas(_ layout: DeckLayout) -> some View {
        let sheet = m.presentation
        if m.mode == "detail" && m.hasImage {
            GeometryReader { geo in
                let area = m.inspection.bounds
                InspectionSurface(studio: m, scale: backing)
                    .frame(width: area.width / backing, height: area.height / backing)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        } else if sheet.items.count == 4 {
            ContactSheet(items: sheet.items, assisted: m.edit.assist, filmName: m.edit.versionedName)
        } else if sheet.items.count == 3 {
            TestStrips(items: sheet.items, m: m)
        } else if let tile = sheet.items.first {
            let main = sheet.region == nil ? tile.image : m.overview ?? tile.image
            let image = scale.audition(m)?.image ?? main
            if m.mode == "current", let pinned = m.pinnedProof {
                PinnedComparisonStage(m: m, workingImage: image, pinnedRef: pinned)
            } else {
                HStack(spacing: 16) {
                    Picture(m: m, image: image, linkAspect: m.mode == "current" && !immersive && showLinkedStrip && !m.tray && !m.stageControls.isEmpty ? layout.aspect : nil)
                    if m.splitDetail && m.mode == "current" && !immersive {
                        SplitDetail(m: m, image: image, audition: scale.audition(m) != nil)
                    }
                }
                    .accessibilityLabel(m.name)
                    .help(m.mode == "current" ? "Click or drag to move the linked crops. Double-click for 1:1." : m.proofLabel)
            }
        } else if m.waiting {
            VStack(spacing: 14) {
                ProgressView("Preparing photograph…")
            }
        } else {
            VStack(spacing: 16) {
                Image(systemName: "rectangle.stack").font(.system(size: 36, weight: .light)).foregroundStyle(silver)
                Text("Open a photograph").font(.system(size: 24, weight: .medium))
                Button("Choose file…") { m.open() }.buttonStyle(.bordered).controlSize(.large)
            }
        }
    }

    @ViewBuilder var feedback: some View {
        if m.exporting { ProgressView("Exporting…").controlSize(.small) }
        else if m.picking {
            Text("Click the subject").foregroundStyle(accent)
            Button("Cancel") { m.picking = false }.keyboardShortcut(.cancelAction)
        } else if let item = scale.audition(m), let n = item.metadata["value"] {
            let axis = scale.key(m).axis
            Text("Preview   ·   \(axis.title(for: m.edit))  \(axis.number(n, units: true))").foregroundStyle(accent)
        } else if m.waiting && m.hasImage {
            Text(m.refining ? "Refining…" : "Developing…")
        } else if m.mode == "unassisted" || (m.mode == "detail" && m.detailOrigin == "unassisted") {
            Text("Without assist  ·  Export keeps the active edit")
            Button(m.editingStage.rawValue) { m.setMode("current") }
        } else if m.mode == "proof" {
            Text("Final proof")
            Button(m.editingStage.rawValue) { m.setMode("current") }
        } else if let saved = m.fileSaved {
            Button("Show export") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
        }
    }

    var body: some View {
        Group {
            if m.inStockLab {
                StockLab(m: m, titleInset: titleInset)
                    .environment(\.opticalLightTable, lightTable)
            } else if m.inScan {
                ScanStudio(m: m, titleInset: titleInset, initialGrid: m.compareOutputsOnOpen)
                    .environment(\.opticalLightTable, lightTable)
            } else {
                Group {
                    if m.browsing { Gallery(m: m, inset: titleInset) }
                    else { workbench }
                }
                .disabled(m.importing)
                .overlay {
                    if m.importing { ProgressView("Reading camera framing…").padding().background(.regularMaterial) }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard !m.importing, !m.exporting, !urls.isEmpty else { return false }
                    m.intake(urls)
                    return true
                } isTargeted: { m.over = $0 }
                .sheet(isPresented: $m.showProofsSheet) {
                    ProofsHistorySheet(m: m, scan: nil)
                        .environment(\.opticalLightTable, lightTable)
                }
                .sheet(isPresented: $m.showBatchExportSheet) {
                    MacBatchExportSheet(m: m, defaultScope: .current, repeatLast: m.batchExportRepeatLast)
                        .environment(\.opticalLightTable, lightTable)
                }
            }
        }
        .onAppear {
            if Studio.onPreviewRendered == nil {
                Studio.onPreviewRendered = { frame, image in
                    Task.detached(priority: .utility) {
                        await ContactPrinter.shared.store(frame, image: image)
                    }
                }
            }
        }
        .onChange(of: m.mode) { _, next in if next != "current" { immersive = false } }
    }

    var workbench: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let detail = m.mode == "detail"
        let showStripNow = showLinkedStrip && !m.tray && m.mode == "current" && !m.stageControls.isEmpty && m.hasImage
        let showRollNow = m.tray && m.currentRoll != nil && m.mode == "current"

        return GeometryReader { geo in
            let railW: CGFloat = geo.size.width < 1160 ? 364 : 404
            let layout = DeckLayout(width: max(620, geo.size.width - railW), height: geo.size.height)
            VStack(spacing: 0) {
                if !immersive {
                    CommandBar(m: m, immersive: $immersive, lightTable: $lightTable, font: 13, inset: titleInset, width: geo.size.width)
                    OpticalHairline()
                }
                if !m.error.isEmpty {
                    HStack {
                        Text(m.error).lineLimit(3)
                        Spacer()
                        Button("Dismiss") { m.error = "" }
                    }.padding(12).background(p.coral.opacity(0.14))
                }
                HStack(spacing: 0) {
                    // LEFT ZONE: CALIBRATED DARKROOM PHOTO WELL (ALWAYS neutral darkroom!)
                    ZStack {
                        p.photoWell
                        VStack(spacing: 12) {
                            ZStack {
                                canvas(layout)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .background(GeometryReader { box in
                                let size = CGSize(width: box.size.width * backing, height: box.size.height * backing)
                                Color.clear.onChange(of: size, initial: true) { _, pixels in m.resizeInspection(pixels) }
                            })
                            .padding(.horizontal, immersive ? 0 : 28)
                            .padding(.top, immersive ? 0 : 20)
                            .padding(.bottom, immersive ? 0 : (showStripNow || showRollNow ? 6 : 64))

                            if !immersive && showStripNow {
                                VisualStripTiles(m: m, scale: scale, height: 74)
                                    .padding(.horizontal, 28)
                                    .padding(.bottom, 56)
                            } else if !immersive && showRollNow {
                                Filmstrip(m: m)
                                    .frame(maxWidth: 840)
                                    .padding(.horizontal, 28)
                                    .padding(.bottom, 56)
                            }
                        }

                        // Floating Smoked-Glass Gallery Inspection Dock
                        if !immersive && m.hasImage {
                            VStack {
                                Spacer()
                                ZStack(alignment: .bottom) {
                                    HStack {
                                        if geo.size.width >= 1360 {
                                            Text("\(m.edit.versionedName.uppercased())  ·  \(m.edit.outputCaption.uppercased())  ·  \(Int(m.edit.finish.gate_mm))MM")
                                                .font(.system(size: 9, design: .monospaced))
                                                .tracking(0.9)
                                                .foregroundStyle(Color.white.opacity(0.45))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        HStack(spacing: 10) { feedback }
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(Color.white.opacity(0.65))
                                    }
                                    .padding(.horizontal, 24)
                                    .padding(.bottom, 22)

                                    OpticalFloatingDock {
                                        dockItem("FIT", icon: "viewfinder", active: !detail && !m.splitDetail && !showStripNow && !showRollNow) {
                                            m.fitPhoto()
                                            m.splitDetail = false
                                            showLinkedStrip = false
                                            m.tray = false
                                        }
                                        .keyboardShortcut("0")
                                        dockItem("1:1", icon: "magnifyingglass", active: detail && abs(m.zoom - 1) < 0.01) {
                                            if !detail, m.mode == "current", let pt = m.scalePoint { m.point = [pt.x, pt.y] }
                                            m.magnify(1)
                                        }
                                        .keyboardShortcut("1")
                                        if !m.stageControls.isEmpty {
                                            dockItem("STRIP", icon: "rectangle.split.3x1", active: showStripNow) {
                                                m.tray = false
                                                showLinkedStrip.toggle()
                                            }
                                        }
                                        if m.currentRoll != nil {
                                            dockItem("ROLL", icon: "film", active: showRollNow) {
                                                if !m.tray { showLinkedStrip = false }
                                                m.tray.toggle()
                                            }
                                        }
                                        Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 14).padding(.horizontal, 2)
                                        dockItem("SPLIT", icon: "rectangle.split.2x1", active: m.splitDetail) {
                                            m.splitDetail.toggle()
                                        }
                                        .disabled(m.mode != "current")
                                        dockItem("CROP", icon: "crop", active: m.edit.crop != nil || m.edit.geometry != nil) {
                                            cropping = true
                                        }
                                        if m.edit.material == "negative" {
                                            dockItem("4×", icon: "square.grid.2x2", active: false) {
                                                m.openScan(compareOutputs: true)
                                            }
                                        }
                                    }
                                    .padding(.bottom, 16)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .sheet(isPresented: $cropping) {
                        CropEditor(size: m.originalSize, current: m.edit.crop, currentGeometry: m.edit.geometry,
                                   load: m.cropProof, apply: m.setCrop)
                            .environment(\.opticalLightTable, lightTable)
                            .frame(width: 780, height: 660)
                    }

                    // RIGHT ZONE: OPTICAL INSTRUMENT RAIL
                    if !immersive {
                        OpticalHairline(vertical: true)
                        OpticalInstrumentRail(m: m, scale: scale, layout: layout, railWidth: railW, compactHeight: geo.size.height < 820)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                if immersive {
                    Button { immersive = false } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.65), in: Circle())
                            .overlay(Circle().strokeBorder(hairline, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Show tools")
                    .help("Show tools (Esc)")
                    .padding(20)
                }
            }
        }
        .frame(minWidth: 1000, minHeight: 680)
        .background(p.bg)
        .foregroundStyle(p.ink)
        .tint(p.coral)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .ignoresSafeArea()
        .overlay { if m.over { Rectangle().stroke(p.coral, lineWidth: 4) } }
        .disabled(m.exporting)
    }

    private func dockItem(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 9.5, weight: active ? .semibold : .medium, design: .monospaced))
                    .tracking(0.8)
            }
            .foregroundStyle(active ? Color(red: 0.05, green: 0.05, blue: 0.06) : Color.white.opacity(0.75))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Color(red: 0.953, green: 0.949, blue: 0.933) : Color.clear, in: Capsule(style: .continuous))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

#if !SCALE_TEST
@main struct FilmComputerApp: App {
    @StateObject private var studio = Studio(libraryURL: MacLibrary.location)
    @StateObject private var scale = VisualScale()

    private var drafting: Bool { studio.inStockLab || studio.inScan }

    var body: some Scene {
        Window("Film Computer", id: "studio") {
            Desktop(m: studio, scale: scale)
        }.defaultSize(width: 1360, height: 924).windowStyle(.hiddenTitleBar)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Open photograph…") { studio.open() }.keyboardShortcut("o")
                        .disabled(studio.exporting || drafting)
                    Button("Load recipe…") { studio.loadRecipe() }.disabled(!studio.hasImage || studio.waiting || drafting)
                    Button("Export JPEG and recipe…") { studio.save(accelerated: true, jpeg: true) }
                        .disabled(!studio.hasImage || studio.waiting || !studio.error.isEmpty || drafting)
                    Button("Export 16-bit PNG and recipe…") { studio.save(accelerated: true) }.keyboardShortcut("e")
                        .disabled(!studio.hasImage || studio.waiting || !studio.error.isEmpty || drafting)
                }
                CommandGroup(after: .toolbar) {
                    Button("Zoom in") { studio.stepZoom(inward: true) }.keyboardShortcut("=")
                        .disabled(!studio.canInspect || drafting)
                    Button("Zoom out") { studio.stepZoom(inward: false) }.keyboardShortcut("-")
                        .disabled(!studio.canInspect || drafting)
                    Divider()
                    Button("Without assist") { studio.setMode("unassisted") }.keyboardShortcut("b")
                        .disabled(!studio.hasImage || studio.exporting || drafting)
                    Button("Final proof") { studio.setMode("proof") }.keyboardShortcut("p", modifiers: [.command, .shift])
                        .disabled(!studio.hasImage || studio.exporting || drafting)
                }
                CommandGroup(replacing: .undoRedo) {
                    // Scan and Stock Lab own their draft undo and redo shortcuts.
                    if !drafting {
                        Button("Undo edit") { studio.undo() }.keyboardShortcut("z").disabled(!studio.canUndo)
                        Button("Redo edit") { studio.undo(true) }.keyboardShortcut("z", modifiers: [.command, .shift])
                            .disabled(!studio.canRedo)
                    }
                }
            }
    }
}
#endif
