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
    @State private var tools = false
    @State var mode = Mode.develop
    @State private var zoom = Zoom()
    @State private var immersive = false
    @State private var cropping = false
    @State private var scanning = false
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
                Rectangle().fill(Color.rule).frame(height: 0.5).padding(.horizontal, layout.margin)
                Deck(showFrames: { frames = true }, session: session, layout: layout,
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
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: layout.compact ? 0 : 6) {
                    Button { library.close() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                            if layout.width > 750 {
                                Text(library.sheet?.name ?? "Library").lineLimit(1).truncationMode(.tail)
                                    .frame(maxWidth: layout.width > 1080 ? 154 : 112, alignment: .leading)
                            }
                        }.frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
                    }.keyboardShortcut("o").accessibilityLabel("Photographs")
                    if library.editorRoll != nil && !layout.compact {
                        if layout.width > 1090 {
                            modes(layout)
                        } else {
                            Button { tools = true } label: {
                                HStack(spacing: 5) {
                                    Text(mode.rawValue).font(.subheadline)
                                    Image(systemName: "chevron.down").font(.caption)
                                }.frame(minHeight: 44)
                            }.popover(isPresented: $tools) {
                                ToolPanel(width: 320) { modes(layout).padding(12) }
                            }
                        }
                    } else if layout.width > 1010 {
                        Text(session.frame.name).foregroundStyle(Color.silver).font(.subheadline)
                            .lineLimit(1).frame(maxWidth: 180, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                    if layout.stacked && !layout.compact {
                        if let roll = library.editorRoll { counter(roll) } else { modes(layout) }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 0) {
                        symbol("arrow.uturn.backward", "Undo", enabled: session.canUndo) { session.undo() }
                            .keyboardShortcut("z")
                        symbol("arrow.uturn.forward", "Redo", enabled: session.canRedo) { session.redo() }
                            .keyboardShortcut("z", modifiers: [.command, .shift])
                        PickButton(session: session).keyboardShortcut("p", modifiers: [])
                        if layout.width > 900 { Rectangle().fill(Color.rule).frame(width: 1, height: 21).padding(.horizontal, 7) }
                        proofsButton(layout)
                        scanButton(layout)
                            .fullScreenCover(isPresented: $scanning) {
                                ScanDeck(session: session, presetStore: library.presetStore)
                            }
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
                        symbol("square.and.arrow.up", "Export") { share = true }
                            .popover(isPresented: $share) {
                                ExportPanel(session: session) { repeatLast in
                                    repeatLastBatchExport = repeatLast
                                    share = false
                                    DispatchQueue.main.async {
                                        showingBatchExport = true
                                    }
                                }
                            }
                    }
                }
                if let roll = library.editorRoll, !layout.stacked {
                    counter(roll)
                } else if !layout.stacked { modes(layout) }
            }
            .padding(.leading, layout.margin).padding(.trailing, max(8, layout.margin - 10))
            .frame(maxHeight: .infinity)
            if layout.compact {
                if let roll = library.editorRoll {
                    HStack {
                        counter(roll)
                        Button { tools = true } label: { Text(mode.rawValue); Image(systemName: "chevron.down") }
                            .popover(isPresented: $tools) { ToolPanel(width: 310) { modes(layout).padding(8) } }
                    }
                } else { modes(layout) }
            }
        }
        .frame(height: layout.bar)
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
                        Text(String(format: "%02d", n + 1)).bold()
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

    func modes(_ layout: Layout) -> some View {
        HStack(spacing: layout.width > 880 ? 22 : 4) {
            ForEach(Mode.allCases) { page in
                let selected = page == mode
                Button { mode = page; tools = false } label: {
                    Text(page.rawValue)
                        .font(.system(size: layout.width > 940 ? 17 : 15, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : .silver)
                        .padding(.horizontal, 6)
                        .frame(height: 46).contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected { NavigationRule().padding(.horizontal, 6) }
                        }
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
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
                    .padding(.horizontal, 9)
                    .frame(height: 34)
                    .background(pinned ? Color.marker.opacity(0.16) : Color.white.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(pinned ? Color.marker.opacity(0.55) : Color.rule, lineWidth: 0.75))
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

    func scanButton(_ layout: Layout) -> some View {
        let enabled = session.edit.canOpenScanWorkspace
        let active = session.edit.activeScan != nil
        return Button { scanning = true } label: {
            Group {
                if layout.width > 820 {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 16, weight: .regular))
                        Text("Scan").font(.system(size: 15, weight: active ? .semibold : .medium))
                        if active {
                            Circle().fill(Color.marker).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(active ? Color.marker.opacity(0.16) : Color.white.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(active ? Color.marker.opacity(0.55) : Color.rule, lineWidth: 0.75))
                    .frame(minHeight: 44)
                    .padding(.horizontal, 4)
                } else {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 19, weight: .regular))
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if active {
                                Circle().fill(Color.marker).frame(width: 6, height: 6).offset(x: -9, y: 10)
                            }
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("open-scan")
        .accessibilityLabel(active ? "Scan, active" : "Scan")
        .accessibilityHint(enabled ? "Open post-development Scan workspace" : session.edit.scanDisabledReason)
        .help(enabled ? "Open Scan workspace" : session.edit.scanDisabledReason)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.48)
    }
}
