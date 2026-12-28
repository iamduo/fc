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
    @State private var showingProofs = false
    @State private var share = false
    @State private var showingBatchExport = false
    @State private var repeatLastBatchExport = false
    @State private var viewport: CGSize = .zero
    @State private var problem: String?

    var body: some View {
        let content = AnyView(
            GeometryReader { geo in
                let layout = Layout(size: geo.size)
                VStack(spacing: 0) {
                    if !immersive {
                        AnyView(bar(layout))
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        if mode == .develop && session.pendingLabTechReEvaluation && session.canReEvaluateLabTech {
                            AnyView(labTechReEvaluateBanner(layout))
                            Rectangle().fill(Color.rule).frame(height: 0.5)
                        }
                    }
                    AnyView(modeContent(layout))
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
            if !immersive {
                Deck(showFrames: { frames = true }, compareOutputs: { finishEntry = .comparison },
                     session: session, layout: layout,
                     zoom: $zoom, viewport: viewport)
                    .id(session.id)
                    .opacity(frames ? 0 : 1).allowsHitTesting(!frames).accessibilityHidden(frames)
                    .overlay {
                        if frames, let roll = library.editorRoll {
                            FrameTray(roll: roll, session: session) { frames = false }
                        }
                    }
                    .padding(.bottom, layout.short ? 10 : 20)
            }
        case .compare:
            Wipe(session: session, layout: layout)
        case .strips:
            Strips(session: session, layout: layout, mode: $mode)
        }
    }

    func bar(_ layout: Layout) -> some View {
        let roll = library.editorRoll
        let separate = layout.width < (roll == nil ? 850 : 1140)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { library.close() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium))
                        if !layout.compact {
                            FilmMark(width: 28).accessibilityHidden(true)
                        }
                        if layout.width > 940 || (separate && layout.width > 650) {
                            Text(library.sheet?.name ?? "Library")
                                .font(.system(size: 16, weight: .medium))
                                .lineLimit(1).truncationMode(.tail)
                                .frame(maxWidth: layout.width > 1170 ? 134 : 88, alignment: .leading)
                        }
                    }.frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
                }.keyboardShortcut("o").accessibilityLabel("Photographs")
                Spacer(minLength: 4)
                if !separate {
                    if let roll { counter(roll); Spacer(minLength: 6) }
                    stages(layout)
                    Spacer(minLength: 6)
                }
                if layout.width < 540 {
                    ScrollView(.horizontal, showsIndicators: false) { actions(layout) }
                        .defaultScrollAnchor(.trailing)
                } else {
                    actions(layout).fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(height: layout.compact ? 50 : (layout.short ? 52 : 64))
            if separate {
                if let roll {
                    if layout.width < 490 {
                        counter(roll)
                        stages(layout)
                    } else {
                        HStack { counter(roll); Spacer(); stages(layout) }
                    }
                } else { stages(layout) }
            }
        }
        .padding(.bottom, separate ? 6 : 0)
        .padding(.leading, layout.margin).padding(.trailing, max(8, layout.margin - 10))
    }

    private func actions(_ layout: Layout) -> some View {
        HStack(spacing: 0) {
            modeButton(.compare, icon: "rectangle.split.2x1")
            modeButton(.strips, icon: "rectangle.split.3x1")
            Rectangle().fill(Color.rule).frame(width: 1, height: 21).padding(.horizontal, 6)
            symbol("arrow.uturn.backward", "Undo", enabled: session.canUndo) { session.undo() }
                .keyboardShortcut("z")
            symbol("arrow.uturn.forward", "Redo", enabled: session.canRedo) { session.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            PickButton(session: session).keyboardShortcut("p", modifiers: [])
            proofsButton(layout)
            if mode == .develop {
                symbol("arrow.up.left.and.arrow.down.right", "Hide tools") { immersive = true }
            }
            if layout.stacked && library.editorRoll == nil {
                symbol("plus.square.on.square", "Add to roll") { grouping = GroupRequest(photos: [session]) }
            }
            symbol("crop", "Crop") { cropping = true }
                .foregroundStyle((session.edit.crop == nil && session.edit.geometry == nil) ? .white : Color.marker)
                .fullScreenCover(isPresented: $cropping) {
                    CropEditor(size: session.frame.size, current: session.edit.crop, currentGeometry: session.edit.geometry, load: {
                        try await Darkroom.shared.cropProof(session.frame, session.edit)
                    }, apply: { crop, geom in session.update { $0.crop = crop; $0.geometry = geom } })
                }
                .onChange(of: session.edit.crop) { zoom = Zoom() }
                .onChange(of: session.edit.geometry) { zoom = Zoom() }
            let showExportLabel = layout.width > 1080 && library.editorRoll == nil
            Button { share = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                    if showExportLabel { Text("Export") }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: showExportLabel ? 108 : 38, height: 38)
                .background(Color.marker, in: Capsule())
                .frame(width: showExportLabel ? 108 : 44, height: 44)
                .contentShape(Rectangle())
            }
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

    private func modeButton(_ page: Mode, icon: String) -> some View {
        symbol(icon, page.rawValue) { mode = mode == page ? .develop : page }
            .foregroundStyle(mode == page ? Color.marker : Color.white)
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

    private func stages(_ layout: Layout) -> some View {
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
                            .font(.system(size: layout.width > 940 ? 16 : 15, weight: .medium))
                        if active { Circle().fill(Color.marker).frame(width: 6, height: 6) }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, layout.width > 1180 ? 18 : 12)
                    .padKey(selected)
                }
                .accessibilityIdentifier(stage == .finish ? "open-scan" : "stage-" + stage.rawValue.lowercased())
                .accessibilityLabel(active ? "Finish, active" : stage.rawValue)
                .accessibilityHint(enabled ? "" : stage == .output ? "Choose a negative or slide film." : session.edit.scanDisabledReason)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.45)
            }
        }
        .padTrack()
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

    func proofsButton(_ layout: Layout) -> some View {
        let count = session.historyRecord.proofs.count
        let pinned = session.pinnedProof != nil
        return Button { showingProofs = true } label: {
            Group {
                if layout.width > 940 {
                    HStack(spacing: 5) {
                        Image(systemName: pinned ? "pin.fill" : "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .regular))
                        Text("Proofs").font(.system(size: 14, weight: pinned ? .semibold : .medium))
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(pinned ? Color.marker : Color.silver)
                        }
                    }
                    .foregroundStyle(pinned ? Color.marker : .white)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .frame(height: 34)
                    .background(pinned ? Color.marker.opacity(0.16) : FilmIdentity.panel, in: Capsule())
                    .frame(minHeight: 44)
                    .padding(.horizontal, 3)
                } else {
                    Image(systemName: pinned ? "pin.fill" : "clock.arrow.circlepath")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(pinned ? Color.marker : .white)
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if pinned || count > 0 {
                                Circle().fill(Color.marker).frame(width: 6, height: 6).offset(x: -9, y: 10)
                            }
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("open-proofs-history")
        .accessibilityLabel(pinned ? "Proofs and History, comparison pinned" : "Proofs and History")
    }
}
