import SwiftUI

@main struct FilmComputerPad: App {
    var body: some Scene {
        WindowGroup { Library() }
    }
}

struct Studio: View {
    let session: Session
    @Environment(PhotoLibrary.self) private var library
    @State private var frames = false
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
    @State private var editingStock = false
    @State private var showingProofs = false
    @State private var share = false
    @State private var showingBatchExport = false
    @State private var repeatLastBatchExport = false
    @State private var viewport: CGSize = .zero
    @State private var problem: String?
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let content = AnyView(
            GeometryReader { geo in
                let layout = Layout(size: geo.size)
                let showPlate = !immersive && mode == .develop
                let areas = layout.sidePlate ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                areas {
                    if showPlate && layout.sidePlate { deck(layout) }
                    canvas(layout, width: geo.size.width - (layout.sidePlate && showPlate ? layout.plateWidth : 0))
                    if showPlate && !layout.sidePlate { deck(layout) }
                }
                .overlay(alignment: .topTrailing) {
                    if immersive {
                        symbol("arrow.down.right.and.arrow.up.left", "Show tools") { immersive = false }
                            .background(.black.opacity(0.6), in: Circle()).padding(20)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        )
        let withSheets = AnyView(
            content
                // The control panel moves on rotation. Keep the draft alive on the studio.
                .fullScreenCover(isPresented: $editingStock) { PadStockLab(session: session) }
                .fullScreenCover(item: $finishEntry) { entry in
                    ScanDeck(session: session, presetStore: library.presetStore, compareOutputs: entry == .comparison)
                }
                .sheet(item: $grouping) { GroupPanel(request: $0) }
                .sheet(isPresented: $showingProofs) {
                    ProofsHistorySheet(
                        session: session,
                        otherSessions: library.sessions.filter { $0.id != session.id }
                    )
                }
                .sheet(isPresented: $showingBatchExport) {
                    BatchExportSheet(
                        initialScope: .current,
                        currentSession: session,
                        currentRoll: library.editorRoll,
                        applyLastSetup: repeatLastBatchExport
                    )
                }
        )
        return withSheets
        .onChange(of: mode) { if mode != .develop { frames = false } }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .background(Color.surround)
        .preferredColorScheme(.dark).tint(.marker)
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

    private func deck(_ layout: Layout) -> some View {
        Deck(compareOutputs: { finishEntry = .comparison }, openStockLab: { editingStock = true },
             session: session, layout: layout) {
            stages(onPlate: true)
        }
        .id(session.id)
        .allowsHitTesting(!frames).accessibilityHidden(frames)
    }

    private func canvas(_ layout: Layout, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            if !immersive {
                bar(width: width)
                if mode == .develop && session.pendingLabTechReEvaluation && session.canReEvaluateLabTech {
                    labTechReEvaluateBanner(layout)
                }
            }
            modeContent(layout)
            if !immersive {
                toolbar(layout, width: width)
            }
        }
        .frame(width: width)
        .overlay(alignment: .bottom) {
            if frames, let roll = library.editorRoll {
                FrameTray(roll: roll, session: session) { frames = false }
                    .frame(height: 216)
                    .padding(.bottom, 16)
                    .background(FilmIdentity.panel)
            }
        }
    }

    @ViewBuilder private func modeContent(_ layout: Layout) -> some View {
        switch mode {
        case .develop:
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
            .padding(.horizontal, immersive ? 0 : layout.margin)
            .padding(.vertical, immersive ? 0 : (layout.short ? 8 : 16))
        case .compare:
            Wipe(session: session, layout: layout)
        case .strips:
            Strips(session: session, layout: layout, mode: $mode)
        }
    }

    private func bar(width: CGFloat) -> some View {
        let roll = library.editorRoll
        let separate = width < 676
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { library.close() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium))
                        if width >= 516 {
                            Text(library.sheet?.name ?? "Library")
                                .font(.system(size: 16, weight: .medium))
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .frame(minWidth: 36, minHeight: 44)
                    .frame(maxWidth: roll == nil ? nil : (width >= 800 ? 150 : 88), alignment: .leading)
                    .contentShape(Rectangle())
                }
                .keyboardShortcut("o").accessibilityLabel("Photographs")
                if roll == nil && width >= 700 {
                    Hairline(vertical: true).frame(height: 18).padding(.horizontal, 16)
                    Text(session.frame.name)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color.silver).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if let roll, !separate {
                    counter(roll)
                    Spacer(minLength: 6)
                }
                if width < 410 {
                    ScrollView(.horizontal, showsIndicators: false) { actions(width: width) }
                        .defaultScrollAnchor(.trailing)
                } else {
                    actions(width: width)
                }
            }
            .frame(height: width < 610 ? 50 : 64)
            if let roll, separate { counter(roll) }
        }
        .padding(.horizontal, width < 610 ? 10 : 22)
    }

    private func actions(width: CGFloat) -> some View {
        let showExportLabel = width >= 740
        return HStack(spacing: width >= 820 ? 4 : 0) {
            symbol("arrow.uturn.backward", "Undo", enabled: session.canUndo) { session.undo() }
                .keyboardShortcut("z")
            symbol("arrow.uturn.forward", "Redo", enabled: session.canRedo) { session.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            PickButton(session: session).keyboardShortcut("p", modifiers: [])
            proofsButton
            symbol("crop", "Crop") { cropping = true }
                .foregroundStyle((session.edit.crop == nil && session.edit.geometry == nil) ? .white : Color.marker)
                .fullScreenCover(isPresented: $cropping) {
                    CropEditor(size: session.frame.size, current: session.edit.crop, currentGeometry: session.edit.geometry, load: {
                        try await Darkroom.shared.cropProof(session.frame, session.edit)
                    }, apply: { crop, geom in session.update { $0.crop = crop; $0.geometry = geom } })
                }
                .onChange(of: session.edit.crop) { zoom = Zoom() }
                .onChange(of: session.edit.geometry) { zoom = Zoom() }
            Button { share = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                    if showExportLabel { Text("Export") }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, showExportLabel ? 16 : 0)
                .frame(minWidth: 38)
                .frame(height: 38)
                .fixedSize(horizontal: true, vertical: false)
                .background(Color.marker, in: Capsule())
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .padding(.leading, 6)
            .accessibilityLabel("Export")
            .popover(isPresented: $share) {
                ExportPanel(session: session) { repeatLast in
                    repeatLastBatchExport = repeatLast
                    share = false
                    DispatchQueue.main.async { showingBatchExport = true }
                }
            }
        }
    }

    private func toolbar(_ layout: Layout, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            modeButton(.compare, icon: "rectangle.split.2x1", expanded: width >= 720)
            modeButton(.strips, icon: "rectangle.split.3x1", expanded: width >= 720)
            Spacer(minLength: 0)
            if mode == .develop {
                inspection(width: width)
                Spacer(minLength: 0)
                Button {
                    if library.editorRoll != nil { frames = true }
                    else { grouping = GroupRequest(photos: [session]) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: library.editorRoll == nil ? "plus.square.on.square" : "film")
                        if width >= 580 { Text(library.editorRoll == nil ? "Add to roll" : "Frames") }
                    }
                    .font(.system(size: 15, weight: .medium))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(library.editorRoll == nil ? "Add to roll" : "Frames")
                symbol("arrow.up.left.and.arrow.down.right", "Hide tools") { immersive = true }
            } else {
                stages(onPlate: false).frame(maxWidth: 288)
            }
        }
        .foregroundStyle(Color.silver)
        .padding(.horizontal, width < 540 ? 6 : 18)
        .padding(.vertical, layout.short ? 4 : 10)
        .padding(.bottom, layout.sidePlate || mode != .develop ? 8 : 0)
    }

    private func inspection(width: CGFloat) -> some View {
        let port = Viewport(size: viewport, aspect: session.aspect)
        let space = port.split(session.detailVisible)
        return HStack(spacing: 2) {
            Button {
                withAnimation(reduce ? nil : .easeOut(duration: 0.22)) { zoom = Zoom() }
            } label: {
                Text("Fit").frame(minWidth: 44).padKey(zoom.factor == 1 && !zoom.showingPixels, height: 32)
            }
            .keyboardShortcut("0")
            .accessibilityAddTraits(zoom.factor == 1 && !zoom.showingPixels ? .isSelected : [])
            Button {
                withAnimation(reduce ? nil : .easeOut(duration: 0.22)) {
                    zoom.actual(session.point, port: port.primary(space), pixels: session.printSize.width, scale: scale)
                }
            } label: {
                Text("1:1").frame(minWidth: 44).padKey(zoom.showingPixels, height: 32)
            }
            .keyboardShortcut("1")
            .accessibilityAddTraits(zoom.showingPixels ? .isSelected : [])
            .accessibilityLabel("Actual proof pixels")
            if width >= 400 && port.split(true) != .none {
                Button { session.detailVisible = space == .none } label: {
                    Image(systemName: "viewfinder")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(space == .none ? Color.silver : .marker)
                .accessibilityLabel("Detail")
                .accessibilityAddTraits(space == .none ? [] : .isSelected)
            }
            if zoom.factor > 1 && width > 560 {
                Text(String(format: "%.1f×", zoom.factor))
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.silver)
                    .padding(.trailing, 8)
            }
        }
        .font(.system(size: 15, weight: .medium))
        .padTrack()
    }

    private func modeButton(_ page: Mode, icon: String, expanded: Bool) -> some View {
        Button { mode = mode == page ? .develop : page } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                if expanded { Text(page.rawValue) }
            }
            .font(.system(size: expanded ? 15 : 18, weight: .medium))
            .padding(.horizontal, expanded ? 10 : 0)
            .frame(minWidth: 44)
            .padKey(mode == page)
        }
        .accessibilityLabel(page.rawValue)
        .accessibilityAddTraits(mode == page ? .isSelected : [])
        .help(page.rawValue)
    }

    @ViewBuilder func counter(_ roll: FilmRoll) -> some View {
        if let n = roll.frames.firstIndex(of: session.id) {
            HStack(spacing: 2) {
                symbol("chevron.left", "Previous frame", enabled: n > 0) { move(roll, to: n - 1) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button {
                    mode = .develop
                    frames.toggle()
                } label: {
                    HStack(spacing: 8) {
                        MatrixText(String(format: "%02d", n + 1), height: 15, color: frames ? .marker : .white)
                        Text(String(format: "/ %02d", roll.frames.count)).foregroundStyle(Color.silver)
                        Image(systemName: "chevron.down").font(.caption)
                    }.font(.system(size: 16, design: .monospaced)).frame(minWidth: 102, minHeight: 44)
                        .foregroundStyle(frames ? Color.marker : .white).contentShape(Rectangle())
                }.accessibilityIdentifier("frame-counter")
                    .keyboardShortcut(.space, modifiers: [])
                symbol("chevron.right", "Next frame", enabled: n + 1 < roll.frames.count) { move(roll, to: n + 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
        }
    }

    func move(_ roll: FilmRoll, to index: Int) {
        if roll.frames.indices.contains(index), let target = library.byID[roll.frames[index]] { library.open(target) }
    }

    private func stages(onPlate: Bool) -> some View {
        HStack(spacing: 0) {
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
                            .font(.system(size: 15, weight: .medium))
                        if active { Circle().fill(Color.marker).frame(width: 6, height: 6) }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                    .foregroundStyle(selected ? .white : (onPlate ? Color.black.opacity(0.7) : .silver))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(selected ? Color.black : Color.clear, in: Capsule())
                    .frame(height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier(stage == .finish ? "open-scan" : "stage-" + stage.rawValue.lowercased())
                .accessibilityLabel(active ? "Finish, active" : stage.rawValue)
                .accessibilityHint(enabled ? "" : stage == .output ? "Choose a negative or slide film." : session.edit.scanDisabledReason)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 4)
        .background(onPlate ? Color.black.opacity(0.08) : FilmIdentity.panel, in: Capsule())
    }

    func symbol(_ name: String, _ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 19, weight: .regular))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).disabled(!enabled).opacity(enabled ? 1 : 0.48)
    }

    func labTechReEvaluateBanner(_ layout: Layout) -> some View {
        let outputName = NegativeOutputCode(rawValue: session.edit.scanOutputID)?.title ?? "Output"
        return HStack(spacing: layout.compact ? 8 : 12) {
            Image(systemName: "pin.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.marker)
            Text("Output switched to \(outputName) · Lab Tech totals held")
                .font(.system(size: layout.compact ? 12.5 : 13.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Button {
                session.reEvaluateLabTechForCurrentOutput()
            } label: {
                Text("Re-evaluate Lab Tech")
                    .font(.system(size: layout.compact ? 12.5 : 13.5, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, layout.compact ? 10 : 12)
                    .frame(height: 30)
                    .background(Color.marker, in: RoundedRectangle(cornerRadius: 6))
            }
            .accessibilityIdentifier("re-evaluate-lab-tech")
            Button {
                session.pendingLabTechReEvaluation = false
            } label: {
                Text("Keep")
                    .font(.system(size: layout.compact ? 12.5 : 13.5, weight: .medium))
                    .foregroundStyle(Color.silver)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
            }
            .accessibilityIdentifier("keep-lab-tech")
        }
        .padding(.horizontal, layout.margin)
        .padding(.vertical, 6)
        .background(Color.marker.opacity(0.11))
    }

    private var proofsButton: some View {
        let count = session.historyRecord.proofs.count
        let pinned = session.pinnedProof != nil
        return Button { showingProofs = true } label: {
            Image(systemName: pinned ? "pin.fill" : "clock.arrow.circlepath")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(pinned ? Color.marker : .white)
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if pinned || count > 0 {
                        Circle().fill(Color.marker).frame(width: 6, height: 6).offset(x: -9, y: 10)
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
