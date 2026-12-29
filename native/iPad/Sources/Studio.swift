import SwiftUI

@main struct FilmComputerPad: App {
    var body: some Scene {
        WindowGroup { Library() }
    }
}

struct Studio: View {
    let session: Session
    @Environment(PhotoLibrary.self) private var library
    @AppStorage("opticalLightTable") private var lightTable = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames = false
    @State private var showStrip = true
    @State private var grouping: GroupRequest?
    @State var mode = Mode.develop
    @State private var zoom = Zoom()
    @State private var immersive = false
    @State private var cropping = false
    private enum FinishEntry: String, Identifiable {
        case editor, comparison
        var id: String { rawValue }
    }
    @State private var finishEntry: FinishEntry?
    @State private var showingProofs = false
    @State private var share = false
    @State private var showingBatchExport = false
    @State private var repeatLastBatchExport = false
    @State private var viewport: CGSize = .zero
    @State private var problem: String?

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let content = AnyView(
            GeometryReader { geo in
                let layout = Layout(size: geo.size)
                VStack(spacing: 0) {
                    if !immersive {
                        AnyView(bar(layout, palette: p))
                        OpticalHairline()
                        if mode == .develop && session.pendingLabTechReEvaluation && session.canReEvaluateLabTech {
                            AnyView(labTechReEvaluateBanner(layout, palette: p))
                            OpticalHairline()
                        }
                    }
                    AnyView(modeContent(layout, palette: p))
                }
                .overlay(alignment: .topTrailing) {
                    if immersive {
                        symbol("arrow.down.right.and.arrow.up.left", "Show tools") { immersive = false }
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.65), in: Circle())
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
                            .padding(20)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        )
        let withSheets = AnyView(
            content
                .fullScreenCover(item: $finishEntry) { entry in
                    ScanDeck(session: session, presetStore: library.presetStore, compareOutputs: entry == .comparison)
                        .environment(\.opticalLightTable, lightTable)
                }
                .fullScreenCover(isPresented: $cropping) {
                    CropEditor(size: session.frame.size, current: session.edit.crop, currentGeometry: session.edit.geometry, load: {
                        try await Darkroom.shared.cropProof(session.frame, session.edit)
                    }, apply: { crop, geom in session.update { $0.crop = crop; $0.geometry = geom } })
                    .environment(\.opticalLightTable, lightTable)
                }
                .onChange(of: session.edit.crop) { zoom = Zoom() }
                .onChange(of: session.edit.geometry) { zoom = Zoom() }
                .sheet(item: $grouping) { GroupPanel(request: $0).environment(\.opticalLightTable, lightTable) }
                .sheet(isPresented: $showingProofs) {
                    ProofsHistorySheet(
                        session: session,
                        otherSessions: library.sessions.filter { $0.id != session.id }
                    )
                    .environment(\.opticalLightTable, lightTable)
                }
                .sheet(isPresented: $showingBatchExport) {
                    BatchExportSheet(
                        initialScope: .current,
                        currentSession: session,
                        currentRoll: library.editorRoll,
                        applyLastSetup: repeatLastBatchExport
                    )
                    .environment(\.opticalLightTable, lightTable)
                }
        )
        return withSheets
            .onChange(of: mode) { if mode != .develop { frames = false } }
            .environment(\.opticalLightTable, lightTable)
            .buttonStyle(.plain)
            .foregroundStyle(p.ink)
            .background(p.bg)
            .preferredColorScheme(lightTable ? .light : .dark)
            .tint(p.coral)
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .task(id: session.meterKey) {
                do { try await session.meter() }
                catch is CancellationError {}
                catch { problem = error.localizedDescription }
            }
            .alert("Lab Tech", isPresented: .init(get: { problem != nil }, set: { _ in problem = nil })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
            .statusBarHidden(true)
            .persistentSystemOverlays(immersive ? .hidden : .automatic)
    }

    @ViewBuilder private func modeContent(_ layout: Layout, palette p: OpticalPalette) -> some View {
        switch mode {
        case .develop:
            if layout.isOpticalLandscape && !immersive {
                landscapeInstrumentStage(layout, palette: p)
            } else {
                stackedDarkroomStage(layout, palette: p)
            }
        case .compare:
            Wipe(session: session, layout: layout)
        case .strips:
            Strips(session: session, layout: layout, mode: $mode)
        }
    }

    // MARK: - Landscape Asymmetric Optical Instrument Architecture (Left Calibrated Well + Right 384pt Rail)

    private func landscapeInstrumentStage(_ layout: Layout, palette p: OpticalPalette) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                photoCanvas(layout)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                floatingGalleryBar(layout)
                    .padding(.horizontal, 18)
                    .padding(.bottom, (showStrip || frames) ? 8 : 14)

                if frames, let roll = library.editorRoll {
                    Rectangle().fill(Color.white.opacity(0.09)).frame(height: 0.5)
                    FrameTray(roll: roll, session: session) { frames = false }
                        .frame(height: max(116, layout.tileHeight + 44))
                        .padding(.bottom, 8)
                } else if showStrip {
                    Rectangle().fill(Color.white.opacity(0.09)).frame(height: 0.5)
                    OpticalStageStrip(session: session, layout: layout)
                        .id(session.id)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.photoWell)
            .foregroundStyle(.white)

            OpticalHairline(vertical: true)

            OpticalInstrumentRail(
                session: session,
                layout: layout,
                compareOutputs: { finishEntry = .comparison }
            )
            .id(session.id)
        }
    }

    private func floatingGalleryBar(_ layout: Layout) -> some View {
        let port = Viewport(size: viewport, aspect: session.aspect)
        let space = port.split(session.detailVisible)
        let hasCrop = session.edit.crop != nil || session.edit.geometry != nil
        let pinned = session.pinnedProof != nil
        let captionText: String = {
            var parts = [session.filmName.uppercased()]
            if session.stock.paper {
                parts.append((NegativeOutputCode(rawValue: session.edit.scanOutputID)?.title ?? "ENDURA").uppercased())
            } else if session.stock.slide {
                parts.append(session.edit.slideViewName.uppercased())
            }
            if session.stock.id != "neutral" {
                parts.append(String(format: "%.0fMM", session.edit.finish.gate_mm))
            }
            if let roll = library.editorRoll, let idx = roll.frames.firstIndex(of: session.id) {
                parts.append(String(format: "%02lldA", Int64(idx + 1)))
            }
            return parts.joined(separator: " · ")
        }()

        return ZStack {
            if layout.width >= 1220 {
                let captionMaxWidth = max(90, (layout.width - layout.railWidth - 500) / 2)
                HStack {
                    Text(captionText)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(Color.white.opacity(0.46))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: captionMaxWidth, alignment: .leading)
                    Spacer()
                    if zoom.factor > 1.01 {
                        Text(String(format: "%.1f×", zoom.factor))
                            .font(.system(size: 10, weight: .medium, design: .monospaced).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                }
            }

            OpticalFloatingDock {
                dockButton("FIT", active: zoom.factor == 1 && !zoom.showingPixels) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { zoom = Zoom() }
                }
                .keyboardShortcut("0")
                .accessibilityLabel("Fit")

                dockButton("1:1", active: zoom.showingPixels) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        zoom.actual(session.point, port: port.primary(space), pixels: session.printSize.width, scale: displayScale)
                    }
                }
                .keyboardShortcut("1")
                .accessibilityLabel("Actual proof pixels")

                dockDivider

                dockButton("STRIP", icon: "rectangle.split.3x1", active: showStrip && !frames) {
                    if frames { frames = false; showStrip = true }
                    else { showStrip.toggle() }
                }
                .accessibilityIdentifier("dock-strip")
                .accessibilityLabel(showStrip && !frames ? "Hide proof strip" : "Show proof strip")

                if library.editorRoll != nil {
                    dockButton("ROLL", icon: "film", active: frames) {
                        frames.toggle()
                    }
                    .accessibilityIdentifier("dock-roll")
                    .accessibilityLabel(frames ? "Hide roll filmstrip" : "Show roll filmstrip")
                } else {
                    dockButton("ROLL+", icon: "plus.square.on.square", active: false) {
                        grouping = GroupRequest(photos: [session])
                    }
                    .accessibilityLabel("Add to roll")
                }

                if port.split(true) != .none {
                    dockButton("DETAIL", icon: "rectangle.split.2x1", active: space != .none) {
                        session.detailVisible = space == .none
                    }
                    .accessibilityLabel("Detail")
                    .accessibilityAddTraits(space == .none ? [] : .isSelected)
                }

                dockDivider

                dockButton("CROP", icon: "crop", active: false, indicator: hasCrop) {
                    cropping = true
                }
                .accessibilityLabel("Crop")

                dockButton("PIN", icon: pinned ? "pin.fill" : "clock.arrow.circlepath", active: pinned, indicator: !pinned && !session.historyRecord.proofs.isEmpty) {
                    showingProofs = true
                }
                .accessibilityIdentifier("open-proofs-history")
                .accessibilityLabel(pinned ? "Proofs and History, comparison pinned" : "Proofs and History")
                .accessibilityValue("\(session.historyRecord.proofs.count) proofs")
            }
        }
        .frame(height: 40)
    }

    private func dockButton(_ title: String, icon: String? = nil, active: Bool, indicator: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 9.5, weight: active ? .semibold : .medium, design: .monospaced))
                    .tracking(0.8)
                if indicator {
                    Circle().fill(FilmIdentity.signal).frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(active ? Color(red: 0.05, green: 0.05, blue: 0.06) : Color.white.opacity(0.76))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(active ? Color(red: 0.953, green: 0.949, blue: 0.933) : Color.clear, in: Capsule(style: .continuous))
            .contentShape(Capsule())
        }
    }

    private var dockDivider: some View {
        Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 14).padding(.horizontal, 2)
    }

    // MARK: - Portrait / Split-View / Immersive Stacked Darkroom Stage

    private func stackedDarkroomStage(_ layout: Layout, palette p: OpticalPalette) -> some View {
        VStack(spacing: 0) {
            photoCanvas(layout)
                .padding(.horizontal, immersive ? 0 : layout.margin)
                .padding(.vertical, immersive ? 0 : (layout.short ? 8 : 14))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.photoWell)
                .foregroundStyle(.white)

            if !immersive {
                OpticalHairline()
                Deck(showFrames: { frames = true }, compareOutputs: { finishEntry = .comparison },
                     session: session, layout: layout,
                     zoom: $zoom, viewport: viewport)
                    .id(session.id)
                    .opacity(frames ? 0 : 1).allowsHitTesting(!frames).accessibilityHidden(frames)
                    .overlay {
                        if frames, let roll = library.editorRoll {
                            FrameTray(roll: roll, session: session) { frames = false }
                                .background(p.photoWell)
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(.bottom, layout.short ? 8 : 16)
                    .background(p.rail)
            }
        }
    }

    private func photoCanvas(_ layout: Layout) -> some View {
        Group {
            if let pinned = session.pinnedProof {
                PinnedCompareView(
                    workingFrame: session.frame,
                    workingEdit: session.live,
                    workingTitle: "Working · \(session.frame.name)",
                    workingSubtitle: "\(session.filmName) · \(session.edit.outputCaption)",
                    pinnedRef: pinned,
                    proofStore: session.proofStore,
                    framesByID: Dictionary(uniqueKeysWithValues: library.sessions.map { ($0.id, $0.frame) }),
                    adjusting: session.adjusting,
                    layoutMode: Binding(get: { session.pinnedLayout }, set: { session.pinnedLayout = $0 }),
                    linkedView: Binding(get: { session.pinnedLinkedView }, set: { session.pinnedLinkedView = $0 }),
                    workingZoom: $zoom,
                    onUnpin: { session.unpinProof() }
                )
            } else {
                LightTable(session: session, layout: layout,
                           immersive: immersive, zoom: $zoom)
                    .id(session.id)
            }
        }
        .background(GeometryReader { canvas in
            Color.clear.onChange(of: canvas.size, initial: true) { _, size in
                viewport = size
            }
        })
    }

    // MARK: - Unified Architectural Top Bar

    func bar(_ layout: Layout, palette p: OpticalPalette) -> some View {
        let roll = library.editorRoll
        let separate = layout.width < (roll == nil ? 880 : 1080)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { library.close() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left")
                        if layout.width > 940 || (separate && layout.width > 650) {
                            Text(library.sheet?.name ?? "Library").lineLimit(1).truncationMode(.tail)
                                .frame(
                                    maxWidth: roll == nil
                                        ? (layout.width > 1170 ? 134 : 88)
                                        : (layout.width >= 1260 ? 112 : 84),
                                    alignment: .leading
                                )
                        }
                    }
                    .foregroundStyle(p.ink)
                    .frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
                }.keyboardShortcut("o").accessibilityLabel("Photographs")

                if !separate {
                    if let roll {
                        OpticalHairline(vertical: true).frame(height: 18).padding(.horizontal, 6)
                        counter(roll, palette: p)
                    }
                    Spacer(minLength: 8)
                    stages(layout, palette: p).fixedSize()
                    Spacer(minLength: 8)
                } else {
                    Spacer(minLength: 4)
                }

                if layout.width < 510 {
                    ScrollView(.horizontal, showsIndicators: false) { actions(layout, palette: p) }
                        .defaultScrollAnchor(.trailing)
                } else {
                    actions(layout, palette: p)
                }
            }
            .frame(height: layout.compact ? 50 : (layout.short ? 52 : 56))
            if separate {
                OpticalHairline()
                if let roll {
                    if layout.width < 490 {
                        counter(roll, palette: p)
                        stages(layout, palette: p)
                    } else {
                        HStack { counter(roll, palette: p); Spacer(minLength: 8); stages(layout, palette: p) }
                    }
                } else { stages(layout, palette: p) }
            }
        }
        .padding(.leading, layout.margin).padding(.trailing, max(8, layout.margin - 10))
        .background(p.rail)
    }

    private func actions(_ layout: Layout, palette p: OpticalPalette) -> some View {
        let dockOwnsTools = layout.isOpticalLandscape && mode == .develop
        return HStack(spacing: 0) {
            modeButton(.compare, icon: "rectangle.split.2x1", palette: p)
            modeButton(.strips, icon: "rectangle.split.3x1", palette: p)
            OpticalHairline(vertical: true).frame(height: 18).padding(.horizontal, 5)
            symbol("arrow.uturn.backward", "Undo", enabled: session.canUndo) { session.undo() }
                .foregroundStyle(p.ink)
                .keyboardShortcut("z")
            symbol("arrow.uturn.forward", "Redo", enabled: session.canRedo) { session.redo() }
                .foregroundStyle(p.ink)
                .keyboardShortcut("z", modifiers: [.command, .shift])
            PickButton(session: session).keyboardShortcut("p", modifiers: [])
            if !dockOwnsTools {
                proofsButton(palette: p)
            }
            if mode == .develop {
                symbol("arrow.up.left.and.arrow.down.right", "Hide tools") { immersive = true }
                    .foregroundStyle(p.ink)
            }
            if !dockOwnsTools && library.editorRoll == nil {
                symbol("plus.square.on.square", "Add to roll") { grouping = GroupRequest(photos: [session]) }
                    .foregroundStyle(p.ink)
            }
            if !dockOwnsTools {
                symbol("crop", "Crop") { cropping = true }
                    .foregroundStyle((session.edit.crop == nil && session.edit.geometry == nil) ? p.ink : p.coral)
            }
            if layout.width >= 680 {
                OpticalHairline(vertical: true).frame(height: 18).padding(.horizontal, 5)
                OpticalModeToggle(lightTable: $lightTable)
            }
            symbol("square.and.arrow.up", "Export") { share = true }
                .foregroundStyle(p.ink)
                .popover(isPresented: $share) {
                    ExportPanel(session: session) { repeatLast in
                        repeatLastBatchExport = repeatLast
                        share = false
                        DispatchQueue.main.async { showingBatchExport = true }
                    }
                    .environment(\.opticalLightTable, lightTable)
                }
        }
    }

    private func modeButton(_ page: Mode, icon: String, palette p: OpticalPalette) -> some View {
        symbol(icon, page.rawValue) { mode = mode == page ? .develop : page }
            .foregroundStyle(mode == page ? p.coral : p.ink)
            .accessibilityAddTraits(mode == page ? .isSelected : [])
            .help(page.rawValue)
    }

    @ViewBuilder func counter(_ roll: FilmRoll, palette p: OpticalPalette) -> some View {
        if let n = roll.frames.firstIndex(of: session.id) {
            HStack(spacing: 2) {
                Button { move(roll, to: n - 1) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 16, weight: .regular))
                        .frame(width: 34, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(p.ink)
                .accessibilityLabel("Previous frame")
                .disabled(n == 0).opacity(n > 0 ? 1 : 0.42)
                .keyboardShortcut(.leftArrow, modifiers: [])

                Button {
                    mode = .develop
                    frames.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Text(String(format: "%02lld", Int64(n + 1))).bold()
                        Text(String(format: "/ %02lld", Int64(roll.frames.count))).foregroundStyle(frames ? p.invInk.opacity(0.7) : p.inkSecondary)
                        Image(systemName: "chevron.down").font(.system(size: 10))
                    }
                    .font(.system(size: 13, design: .monospaced).monospacedDigit())
                    .padding(.horizontal, 9)
                    .frame(minWidth: 84).frame(height: 32)
                    .foregroundStyle(frames ? p.invInk : p.ink)
                    .background(frames ? p.invBg : p.elevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(frames ? p.invBg : p.line, lineWidth: 0.8))
                    .frame(minHeight: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("frame-counter")
                    .keyboardShortcut(.space, modifiers: [])

                Button { move(roll, to: n + 1) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .regular))
                        .frame(width: 34, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(p.ink)
                .accessibilityLabel("Next frame")
                .disabled(n + 1 >= roll.frames.count).opacity(n + 1 < roll.frames.count ? 1 : 0.42)
                .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .fixedSize()
        }
    }

    func move(_ roll: FilmRoll, to index: Int) {
        if roll.frames.indices.contains(index), let target = library.byID[roll.frames[index]] { library.open(target) }
    }

    private func stages(_ layout: Layout, palette p: OpticalPalette) -> some View {
        HStack(spacing: layout.width >= 1180 ? 12 : 6) {
            ForEach(EditingStage.allCases, id: \.self) { stage in
                let selected = mode == .develop && stage == session.editingStage
                let enabled = stage == .develop || session.edit.canOpenScanWorkspace
                let active = stage == .finish && session.edit.activeScan != nil
                Button {
                    frames = false
                    if stage == .finish {
                        finishEntry = .editor
                    } else {
                        session.selectStage(stage)
                        mode = .develop
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(stage.rawValue)
                            .font(.system(size: layout.width > 940 ? 15.5 : 14.5, weight: selected ? .semibold : .regular))
                        if active { Circle().fill(p.coral).frame(width: 6, height: 6) }
                    }
                    .lineLimit(1)
                    .foregroundStyle(selected ? p.ink : p.inkSecondary)
                    .padding(.horizontal, layout.compact ? 6 : 10)
                    .frame(height: 46).contentShape(Rectangle())
                    .overlay(alignment: .bottom) {
                        if selected { NavigationRule().padding(.horizontal, 6) }
                    }
                }
                .accessibilityIdentifier(stage == .finish ? "open-scan" : "stage-" + stage.rawValue.lowercased())
                .accessibilityLabel(active ? "Finish, active" : stage.rawValue)
                .accessibilityHint(enabled ? "" : stage == .output ? "Choose a negative or slide film." : session.edit.scanDisabledReason)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
            }
        }
    }

    func symbol(_ name: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 18, weight: .regular))
                .frame(width: 42, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).disabled(!enabled).opacity(enabled ? 1 : 0.42)
    }

    func labTechReEvaluateBanner(_ layout: Layout, palette p: OpticalPalette) -> some View {
        let outputName = NegativeOutputCode(rawValue: session.edit.scanOutputID)?.title ?? "Output"
        return HStack(spacing: layout.compact ? 8 : 12) {
            Image(systemName: "pin.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.coral)
            Text("Output switched to \(outputName) · Lab Tech totals held")
                .font(.system(size: layout.compact ? 12.5 : 13.5, weight: .medium))
                .foregroundStyle(p.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Button {
                session.reEvaluateLabTechForCurrentOutput()
            } label: {
                Text("Re-evaluate Lab Tech")
                    .font(.system(size: layout.compact ? 12.5 : 13.5, weight: .semibold))
                    .foregroundStyle(p.invInk)
                    .padding(.horizontal, layout.compact ? 10 : 12)
                    .frame(height: 30)
                    .background(p.invBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .accessibilityIdentifier("re-evaluate-lab-tech")
            Button {
                session.pendingLabTechReEvaluation = false
            } label: {
                Text("Keep")
                    .font(.system(size: layout.compact ? 12.5 : 13.5, weight: .medium))
                    .foregroundStyle(p.inkSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
            }
            .accessibilityIdentifier("keep-lab-tech")
        }
        .padding(.horizontal, layout.margin)
        .padding(.vertical, 6)
        .background(p.coral.opacity(0.11))
    }

    private func proofsButton(palette p: OpticalPalette) -> some View {
        let count = session.historyRecord.proofs.count
        let pinned = session.pinnedProof != nil
        return Button { showingProofs = true } label: {
            Image(systemName: pinned ? "pin.fill" : "clock.arrow.circlepath")
                .font(.system(size: 17.5, weight: .regular))
                .foregroundStyle(pinned ? p.coral : p.ink)
                .frame(width: 42, height: 44)
                .overlay(alignment: .topTrailing) {
                    if pinned || count > 0 {
                        Circle().fill(p.coral).frame(width: 6, height: 6).offset(x: -9, y: 10)
                    }
                }
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("open-proofs-history")
        .accessibilityLabel(pinned ? "Proofs and History, comparison pinned" : "Proofs and History")
        .accessibilityValue("\(count) proofs")
        .help("Proofs and History")
    }
}
