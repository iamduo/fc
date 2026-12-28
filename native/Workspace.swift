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
    let font: CGFloat
    let inset: CGFloat
    let width: CGFloat
    var compact: Bool { width < 1240 }
    var view: String { m.mode == "detail" ? m.detailOrigin : m.mode }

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
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Instrument.ink)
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
            HStack(spacing: 7) {
                if !compact {
                    Text(stage == .develop ? "1" : stage == .output ? "2" : "3")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .frame(width: 15, height: 15)
                        .background(active ? Instrument.orange : Instrument.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                }
                Text(stage.rawValue.lowercased()).font(.system(size: 14, weight: .medium))
                if stage == .finish, m.edit.activeScan != nil {
                    Circle().fill(accent).frame(width: 5, height: 5)
                }
            }.frame(width: compact ? 76 : 110, height: 36).machineKey(active: active)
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
                .font(.system(size: font - 1, weight: .medium))
                .frame(width: 36, height: 36).machineKey(active: active)
        }.accessibilityLabel(title).help(title)
            .accessibilityAddTraits(active ? .isSelected : []).disabled(!m.hasImage)
    }
    var body: some View {
        HStack(spacing: compact ? 7 : 9) {
            HStack(spacing: 14) {
                if !compact || m.currentRoll == nil { InstrumentName() }
                FrameNavigation(m: m)
                documents
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                stage(.develop)
                stage(.output)
                stage(.finish)
            }
            HStack(spacing: 7) {
                Spacer(minLength: 0)
                mode("compare", "Compare", icon: "rectangle.split.2x2")
                mode("strips", "Test strips", icon: "rectangle.split.3x1")

                Button { m.showProofsSheet = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: m.pinnedProof != nil ? "pin.fill" : "clock.arrow.circlepath")
                            .font(.system(size: font - 2))
                            .foregroundStyle(m.pinnedProof != nil ? Instrument.blue : Instrument.ink)
                        if !compact {
                            Text("Proofs").font(.system(size: font - 1))
                                .foregroundStyle(Instrument.ink)
                        }
                    }
                    .frame(width: compact ? 36 : 78, height: 36).machineKey()
                }.accessibilityLabel("Proofs").disabled(!m.hasImage).help("Named proofs, persistent edit history, and Pin & Compare")
                Button { m.undo() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 36, height: 36).machineKey()
                }.disabled(!m.canUndo).opacity(m.canUndo ? 1 : 0.4).accessibilityLabel("Undo").help("Undo (⌘Z)")
                Button { m.undo(true) } label: {
                    Image(systemName: "arrow.uturn.forward").frame(width: 36, height: 36).machineKey()
                }.disabled(!m.canRedo).opacity(m.canRedo ? 1 : 0.4).accessibilityLabel("Redo").help("Redo (⇧⌘Z)")
                if m.mode == "current" && m.hasImage {
                    Button { immersive = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: font - 1.5))
                            .foregroundStyle(Instrument.ink)
                            .frame(width: 36, height: 36).machineKey()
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
                    Text("export  ↗").fontWeight(.semibold)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Instrument.ink)
                .padding(.horizontal, 12).frame(height: 36).machineKey(primary: true)
                .disabled(!m.hasImage || m.waiting || !m.error.isEmpty)
                .opacity(!m.hasImage || m.waiting || !m.error.isEmpty ? 0.45 : 1)
                .help("Export the active edit with its recipe")
            }
        }.buttonStyle(.plain).font(.system(size: min(15, font)))
        .foregroundStyle(Instrument.ink).tint(Instrument.ink)
        .padding(.leading, inset).padding(.trailing, width < 1150 ? 16 : 24)
        .frame(height: 70)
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
            Button("Compare 4 Outputs…") { m.openScan(compareOutputs: true) }
        } label: {
            DeckLabel(layout: layout, name: active.title, subtitle: m.edit.versionedName)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityIdentifier("output-picker")
        .accessibilityLabel("Output")
        .accessibilityValue(active.title)
        .help("Choose paper, cinema print film or a direct negative scan")
        if !layout.compact {
            Button { m.openScan(compareOutputs: true) } label: {
                Label("Compare 4", systemImage: "square.grid.2x2")
                    .font(.system(size: max(12, layout.font * 0.88)))
                    .foregroundStyle(Instrument.ink).frame(height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityIdentifier("output-compare")
                .help("Compare saved finishes for all four outputs")
        }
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
                Text("Calibration").font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.right").font(.caption)
            }.frame(maxWidth: .infinity).frame(height: 33).machineKey()
        }.buttonStyle(.plain)
            .accessibilityLabel("Advanced Film Calibration")
            .accessibilityIdentifier("film-calibration")
            .accessibilityValue(correction != nil ? "Adjusted" : "Default")
            .help("Adjust Warmth and Tint for both Lightbox and Lab Scan")
    }

    private var parameters: some View {
        let axes = m.stageControls
        return HStack(spacing: 6) {
            if m.filmCalibrationOpen {
                Button { m.selectStage(.develop) } label: {
                    Label("Exposure", systemImage: "chevron.left")
                        .frame(maxWidth: .infinity).frame(height: 33).machineKey()
                }.accessibilityLabel("Back to Film Exposure")
            }
            ForEach(axes, id: \.self) { control in
                Parameter(axis: control, m: m, scale: scale, size: 13)
            }
            if axes == [.film] {
                if m.edit.material == "reversal" {
                    calibrationLink
                } else {
                    Button { m.selectStage(.output) } label: {
                        HStack(spacing: 7) {
                            Text(NegativeOutputCode(rawValue: m.edit.scanOutputID)?.title ?? "Output")
                            Image(systemName: "chevron.right").font(.caption)
                        }.frame(maxWidth: .infinity).frame(height: 33).machineKey()
                    }.help("Choose the output and adjust its balance")
                }
            }
        }.buttonStyle(.plain).lineLimit(1).minimumScaleFactor(0.75)
    }

    private func section(_ index: String, _ name: String, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Rectangle().fill(color).frame(width: 9, height: 9)
            Text(index).font(.system(size: 11, weight: .semibold, design: .monospaced))
            Text(name).font(.system(size: 13, weight: .semibold)).tracking(-0.25)
            Rectangle().fill(Instrument.ink.opacity(0.3)).frame(height: 1)
        }.foregroundStyle(Instrument.ink)
    }

    private var encoder: some View {
        let axis = scale.key(m).axis
        let value = axis.read(m.edit)
        return HStack(spacing: 14) {
            InstrumentDial(value: value, range: axis.domain(at: value), diameter: layout.encoder,
                onBegin: { scale.hover = nil; m.groupDrag(true) },
                onValue: { axis.set($0, on: m) },
                onEnd: {
                    scale.recenter(axis, around: axis.read(m.edit), document: m.document)
                    m.groupDrag(false)
                })
                .help("Drag vertically or horizontally to adjust \(axis.title(for: m.edit))")
                .accessibilityLabel(axis.title(for: m.edit))
            VStack(spacing: 11) {
                Parameter(axis: axis, m: m, scale: scale, size: min(layout.compact ? 38 : 55, layout.console * 0.132), lcd: true)
                HStack(spacing: 6) {
                    ForEach([-1, 0, 1], id: \.self) { step in
                        Button {
                            axis.set(step == 0 ? 0 : value + Double(step) * axis.step, on: m)
                        } label: {
                            Group {
                                if step == 0 { Text("zero").font(.system(size: 12, weight: .medium)) }
                                else { Image(systemName: step < 0 ? "minus" : "plus") }
                            }.frame(maxWidth: .infinity).frame(height: 28).machineKey()
                        }
                        .accessibilityLabel(step == 0 ? "Zero adjustment" : step < 0 ? "Decrease one step" : "Increase one step")
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    var body: some View {
        let outputs = m.stageControls.isEmpty
        let paper = m.editingStage == .output && m.edit.material == "negative"
        VStack(alignment: .leading, spacing: layout.compact ? 5 : 12) {
            section("01", paper ? "output" : "film stock", Instrument.blue)
            if paper {
                OutputControl(m: m, layout: layout)
            } else {
                FilmControl(m: m, layout: layout)
            }
            Spacer(minLength: 0)
            if !outputs {
                section("02", "adjustment", Instrument.orange)
                encoder
                parameters
                Spacer(minLength: 0)
            }
            section(outputs ? "02" : "03", outputs ? "view" : "test strip", Instrument.ink)
            Group {
                if outputs {
                    SlideOutputs(m: m, layout: layout)
                } else {
                    VisualStrip(m: m, scale: scale, height: layout.cropHeight)
                }
            }
            .frame(width: layout.proofs).padding(12)
            .background(Instrument.screen, in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
            Spacer(minLength: 0)
            section(outputs ? "03" : "04", "metering", Color(red: 0.22, green: 0.53, blue: 0.34))
            LabReadout(m: m, scale: scale, axis: scale.key(m).axis, layout: layout)
        }
        .frame(width: layout.console).disabled(!m.hasImage)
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

struct Desktop: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    @Environment(\.displayScale) private var backing
    @ViewState private var showLabHint = false
    @ViewState private var immersive = false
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
                    Picture(m: m, image: image, linkAspect: m.mode == "current" && !immersive && !m.stageControls.isEmpty ? layout.cropAspect : nil)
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
            } else if m.inScan {
                ScanStudio(m: m, titleInset: titleInset, initialGrid: m.compareOutputsOnOpen)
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
                }
                .sheet(isPresented: $m.showBatchExportSheet) {
                    MacBatchExportSheet(m: m, defaultScope: .current, repeatLast: m.batchExportRepeatLast)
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
        GeometryReader { geo in
            let layout = DeckLayout(width: geo.size.width, height: geo.size.height)
            VStack(spacing: 0) {
                if !immersive {
                    CommandBar(m: m, immersive: $immersive, font: layout.font, inset: titleInset, width: layout.width)
                }
                if !m.error.isEmpty {
                    HStack {
                        Text(m.error).lineLimit(3)
                        Spacer()
                        Button("Dismiss") { m.error = "" }
                    }.padding(12).foregroundStyle(immersive ? .white : Instrument.ink).background(accent.opacity(0.14))
                }
                HStack(spacing: immersive ? 0 : layout.rim) {
                    VStack(spacing: 0) {
                        if !immersive {
                            HStack(spacing: 10) {
                                Circle().fill(m.waiting ? accent : Color(red: 0.59, green: 0.89, blue: 0.46))
                                    .frame(width: 7, height: 7)
                                Text(m.name.uppercased()).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("\(Int(m.nativeSize.width)) × \(Int(m.nativeSize.height))")
                            }
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(silver)
                            .padding(.horizontal, 18).frame(height: 44)
                        }
                        ZStack { canvas(layout) }
                            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                            .background(GeometryReader { box in
                                let size = CGSize(width: box.size.width * backing, height: box.size.height * backing)
                                Color.clear.onChange(of: size, initial: true) { _, pixels in m.resizeInspection(pixels) }
                            })
                            .padding(.horizontal, immersive ? 0 : 15)
                        if !immersive {
                            HStack(spacing: 12) {
                                if !m.credit.isEmpty {
                                    Link(m.credit, destination: URL(string: "https://discuss.pixls.us/t/playing-with-different-light-colors/48178")!)
                                }
                                feedback
                                Spacer()
                                MagnificationBar(m: m, font: layout.font).fixedSize()
                            }
                            .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(silver)
                            .padding(.horizontal, 18).frame(height: 48)
                        }
                    }
                    .background(graphite)
                    .clipShape(RoundedRectangle(cornerRadius: immersive ? 0 : 10))
                    .overlay {
                        if !immersive {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.66), lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    if !immersive && !(m.tray && m.currentRoll != nil) {
                        ViewThatFits(in: .vertical) {
                            ControlDeck(m: m, scale: scale, layout: layout)
                            ScrollView {
                                ControlDeck(m: m, scale: scale, layout: layout)
                                    .padding(.bottom, 3)
                            }
                        }.frame(width: layout.console)
                    }
                }
                .padding(.horizontal, immersive ? 0 : layout.rim)
                .padding(.bottom, immersive ? 0 : layout.rim)
                if !immersive && m.tray && m.currentRoll != nil {
                    Filmstrip(m: m).frame(height: layout.deck).background(graphite)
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
        .background(immersive ? graphite : Instrument.caseColor).foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
        .ignoresSafeArea()
        .overlay { if m.over { Rectangle().stroke(accent, lineWidth: 4) } }
        .disabled(m.exporting)
    }
}

#if !SCALE_TEST
@main struct FilmComputerApp: App {
    @StateObject private var studio = Studio(libraryURL: MacLibrary.location)
    @StateObject private var scale = VisualScale()

    private var drafting: Bool { studio.inStockLab || studio.inScan }

    var body: some Scene {
        Window("FC–1  film computer", id: "studio") {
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
