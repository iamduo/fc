import SwiftUI

private func padded(_ value: Int) -> String { String(format: "%02d", value) }

struct LibraryBrowser: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(Intake.self) private var intake
    @State private var selecting = false
    @State private var grouping: GroupRequest?
    @State private var renaming: FilmRoll?
    @State private var renamingHeader = false
    @State private var showingStocks = false
    @State private var showingOverrides = false
    @State private var confirmingSplit = false
    @State private var removing: Session?
    // Milestone 7 batch sheets & status feedback
    @State private var copySource: Session?
    @State private var showingSyncSheet = false
    @State private var showingAdjustSheet = false
    @State private var showingMatchSheet = false
    @State private var batchReview: BatchReviewSession?
    @State private var showingLightingGroupsSheet = false
    @State private var showingProtectionSheet = false
    @State private var protectionFocusID: String?
    @State private var showingBatchExportSheet = false
    @State private var repeatLastBatchExport = false
    @State private var batchNotice: String?
    @AppStorage("contactSheetDensity") private var density = 1
    private var home: Bool { library.sheet == nil && library.tab == .library }
    private var rows: [Session] {
        if let roll = library.sheet { return library.members(roll) }
        return library.sessions
    }
    private var filtered: Bool { library.sheet == nil ? library.tab == .picks : library.onlyPicks }
    private var items: [Session] { filtered ? rows.filter { library.index.picks.contains($0.id) } : rows }
    private var selection: Set<String> { library.selectedIDs }
    private var chosen: [Session] { items.filter { selection.contains($0.id) } }
    private var activePrimary: Session? {
        if let pid = library.primaryFrameID, let found = items.first(where: { $0.id == pid }) {
            return found
        }
        return items.first
    }
    private var orderedTargetIDs: [String] {
        let selectedOrdered = items.filter { selection.contains($0.id) }.map(\.id)
        return selectedOrdered.isEmpty ? items.map(\.id) : selectedOrdered
    }

    var body: some View {
        let core = AnyView(
            GeometryReader { geo in
            let layout = Layout(size: geo.size)
            let margin: CGFloat = layout.compact ? 14 : (layout.stacked ? 21 : 28)
            let width = geo.size.width - 2 * margin
            let hasContextBar = !home && !items.isEmpty
            let height = geo.size.height - (layout.compact ? 206 : 150) - (hasContextBar ? 50 : 0)
            VStack(spacing: 0) {
                AnyView(header(layout))
                    .padding(.horizontal, margin)
                    .foregroundStyle(Instrument.ink)
                    .background(Instrument.caseColor)
                Hairline()
                if hasContextBar {
                    AnyView(contactSheetBar(layout)).padding(.horizontal, margin)
                    Hairline()
                }
                if let batchNotice {
                    AnyView(batchNoticeBar(batchNotice)).padding(.horizontal, margin)
                    Hairline()
                }
                if library.sessions.isEmpty {
                    AnyView(emptyLibrary)
                } else if home {
                    AnyView(collections(width: width, stacked: layout.stacked))
                } else if items.isEmpty {
                    ContentUnavailableView("No picks yet", systemImage: "flag",
                                           description: Text("Tap the flag on a photograph to pick it."))
                } else {
                    AnyView(grid(width: width, height: height, layout: layout))
                }
                if !home && !library.sessions.isEmpty {
                    Hairline()
                    AnyView(footer(layout)).padding(.horizontal, margin)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .statusBarHidden(true)
        .background(Color.surround).ignoresSafeArea(.container, edges: [.top, .bottom])
        .foregroundStyle(Color.white).buttonStyle(.plain)
        .onAppear {
            if !home { library.ensurePrimary(in: items) }
        }
        .onChange(of: items.map(\.id)) { _, _ in
            if !home { library.ensurePrimary(in: items) }
        }
        .onDisappear {
            library.contactBypassHeld = false
        }
        )
        let withPrimarySheets = AnyView(
            core
                .sheet(item: $grouping, onDismiss: {
            done()
            if intake.pendingImport {
                intake.pendingImport = false
                let source = intake.pendingSource
                intake.pendingSource = nil
                switch source {
                case .photos: intake.photos = true
                case .files: intake.files = true
                case nil: intake.showChoices = true
                }
            }
        }) { request in GroupPanel(request: request) }
        .sheet(item: $renaming) { roll in GroupPanel(request: .init(rename: roll)) }
        .sheet(isPresented: $showingOverrides) {
            if let roll = library.sheet { Overrides(roll: roll) }
        }
        )
        let withBatchSheets = AnyView(
            withPrimarySheets
                .sheet(item: $copySource) { src in
            let pasteIDs = chosen.map(\.id).filter { $0 != src.id }
            BatchCopySheet(source: src, pasteTargets: pasteIDs) { review in
                presentReview(review)
            }
        }
        .sheet(isPresented: $showingSyncSheet) {
            if let primary = activePrimary {
                BatchSyncSettingsSheet(primary: primary, targetIDs: orderedTargetIDs) { review in
                    presentReview(review)
                }
            }
        }
        .sheet(isPresented: $showingAdjustSheet) {
            BatchAdjustSelectionSheet(targetIDs: orderedTargetIDs) { review in
                presentReview(review)
            }
        }
        .sheet(isPresented: $showingMatchSheet) {
            if let ref = library.pinnedReference {
                BatchMatchReferenceSheet(reference: ref, targetIDs: orderedTargetIDs) { review in
                    presentReview(review)
                }
            }
        }
        .sheet(item: $batchReview) { review in
            BatchPreviewSheet(review: review) { op in
                batchNotice = "Applied: \(op.label)"
            }
        }
        )
        return withBatchSheets
            .sheet(isPresented: $showingLightingGroupsSheet) {
            LightingGroupsSheet(frameIDs: orderedTargetIDs) { op in
                batchNotice = "Applied: \(op.label)"
            }
        }
        .sheet(isPresented: $showingProtectionSheet) {
            BatchProtectionSheet(sessions: items, focusedFrameID: protectionFocusID)
        }
        .sheet(isPresented: $showingBatchExportSheet) {
            let defaultScope: BatchExportScope = !selection.isEmpty
                ? .selection
                : (filtered ? .picks : (library.sheet != nil ? .roll : .current))
            BatchExportSheet(
                initialScope: defaultScope,
                currentSession: activePrimary ?? library.sessions.first,
                currentRoll: library.sheet,
                applyLastSetup: repeatLastBatchExport
            )
        }
        .confirmationDialog("Move \(selection.count) to Singles and keep all their edits?",
                            isPresented: $confirmingSplit, titleVisibility: .visible) {
            Button("Move to Singles") { library.separate(selection); done() }
        } message: {
            if selection.count == library.sheet?.frames.count {
                Text("The empty roll will disappear. All photographs and picks stay in your Library.")
            }
        }
        .alert("Delete the local copy and its edits?",
               isPresented: .init(get: { removing != nil }, set: { _ in removing = nil }),
               presenting: removing) { s in
            Button("Delete from Library", role: .destructive) { library.removeLocalCopy(s) }
            Button("Cancel", role: .cancel) {}
        } message: { s in
            Text("The original of \(s.frame.name) in Photos or Files will stay in place.")
        }
    }

    private func presentReview(_ review: BatchReviewSession) {
        DispatchQueue.main.async {
            batchReview = review
        }
    }

    private var emptyLibrary: some View {
        VStack(spacing: 14) {
            HStack {
                Text("01   /   INPUT")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Instrument.dim)
                Spacer()
                InstrumentVent()
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    StockIcon().padding(7).background(Instrument.caseColor, in: RoundedRectangle(cornerRadius: 6))
                    Spacer()
                    Text("00")
                        .font(.system(size: 52, weight: .medium, design: .monospaced))
                        .foregroundStyle(Instrument.orange)
                }
                Text("Photographs")
                    .font(.system(size: 34, weight: .semibold)).tracking(-1.2)
                Text("Open a photograph or select several to start a roll.")
                    .foregroundStyle(Color.silver)
            }
            .padding(24)
            .background(Instrument.screen, in: RoundedRectangle(cornerRadius: 10))
            ImportSources()
        }
        .frame(maxWidth: 422)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Instrument.caseColor)
    }

    private func done() { selecting = false; library.selectedIDs.removeAll() }
    private func header(_ layout: Layout) -> some View {
        @Bindable var intake = intake
        let twoRowTabs = layout.width < (library.sessions.isEmpty ? 746 : 1080)
        return VStack(spacing: 0) {
            ZStack {
                HStack(spacing: layout.stacked ? 8 : 14) {
                    if let roll = library.sheet {
                        Button { done(); library.browse() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                if !layout.compact { Text("Library") }
                            }.frame(minWidth: 36, minHeight: 44)
                        }.accessibilityLabel("Library")
                        Hairline(vertical: true).frame(height: 22)
                        Button { renamingHeader = true } label: {
                            HStack(spacing: 6) {
                                Text(roll.name).font(.system(size: layout.stacked ? 18 : 20, weight: .semibold))
                                    .lineLimit(1)
                                Image(systemName: "pencil").font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Instrument.dim)
                            }
                            .frame(maxWidth: twoRowTabs ? 260 : 265, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }.accessibilityLabel("Rename roll").accessibilityValue(roll.name)
                        .popover(isPresented: $renamingHeader) {
                            ToolPanel(width: 348) { RenameRollPanel(roll: roll) }
                        }
                    } else {
                        if layout.width > 450 {
                            InstrumentName()
                        } else {
                            Text("FC–1").font(.system(size: 22, weight: .bold)).tracking(-0.9)
                        }
                    }
                    Spacer(minLength: 0)
                    if !library.sessions.isEmpty {
                        Button {
                            repeatLastBatchExport = false
                            showingBatchExportSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up.on.square")
                                    .foregroundStyle(Instrument.ink)
                                if !layout.compact {
                                    Text("Batch Export…")
                                }
                            }.frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Batch Export")
                        .accessibilityIdentifier("library-batch-export")
                        Divider().frame(height: 22)
                        Button(selecting ? "Done" : "Select") {
                            if selecting { done() }
                            else {
                                if home { library.tab = .all }
                                selecting = true
                            }
                        }.frame(minHeight: 44).foregroundStyle(selecting ? Instrument.blue : Instrument.ink)
                        if !selecting { Hairline(vertical: true).frame(height: 22) }
                    }
                    if !selecting {
                        Button {
                            intake.recipe = nil
                            intake.newName = nil
                            intake.newStockID = nil
                            intake.showChoices = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus").foregroundStyle(Instrument.ink)
                                Text(library.sheet == nil ? "Import" : "Add")
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .machineKey(primary: true)
                            .frame(minHeight: 44)
                        }
                        .popover(isPresented: $intake.showChoices) { ImportOptions() }
                    }
                }.font(.system(size: 16, weight: .medium))
                if !twoRowTabs { tabs }
            }.frame(height: twoRowTabs ? 54 : 67)
            if twoRowTabs { tabs.padding(.bottom, 8) }
        }
    }

    private var tabs: some View {
        HStack(spacing: 6) {
            if library.sheet != nil {
                tab("All frames", rows.count, selected: !filtered) { library.onlyPicks = false }
                tab("Picks", rows.filter { library.index.picks.contains($0.id) }.count,
                    selected: filtered) { library.onlyPicks = true }
            } else {
                ForEach(PhotoLibrary.Tab.allCases, id: \.self) { item in
                    tab(item.rawValue, selected: library.tab == item) { library.tab = item }
                }
            }
        }
    }

    private func tab(_ label: String, _ count: Int? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { done(); action() } label: {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 15, weight: .semibold))
                if let count { Text(padded(count)).font(.caption.monospaced()).opacity(0.8) }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .machineKey(active: selected)
            .frame(height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func collections(width: CGFloat, stacked: Bool) -> some View {
        let singles = library.singles
        let count = width < 520 ? 2 : (width > 1320 ? 4 : 3)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
        let covers = Array(repeating: GridItem(.flexible(), spacing: 22), count: stacked ? 1 : 2)
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !library.rolls.isEmpty {
                        heading("Rolls", library.rolls.count, create: true)
                        LazyVGrid(columns: covers, spacing: 18) {
                            ForEach(library.rolls) { roll in
                                Button { library.browse(roll) } label: {
                                    RollCover(roll: roll, height: stacked ? min(300, width * 0.37) : min(320, width * 0.22))
                                }.accessibilityLabel(roll.name).accessibilityValue("\(roll.frames.count) frames")
                                    .contextMenu { Button("Rename roll") { renaming = roll } }
                            }
                        }
                    }
                    if !singles.isEmpty {
                        if !library.rolls.isEmpty { Divider().padding(.top, 12) }
                        heading("Singles", singles.count, create: library.rolls.isEmpty)
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(singles) { s in
                                VStack(spacing: 6) {
                                    Button { library.open(s) } label: {
                                        ContactImage(session: s, fill: true)
                                            .frame(height: width / CGFloat(count) * 0.59)
                                            .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel(s.frame.name)
                                    .accessibilityIdentifier("single-" + s.id)
                                    .contextMenu { actions(s) }
                                    HStack(spacing: 8) {
                                        Text(s.frame.name).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                        Spacer(minLength: 0)
                                        if width > 900 { Text(s.filmName).font(.caption.monospaced()).foregroundStyle(Color.silver).lineLimit(1) }
                                        PickButton(session: s, small: true)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(width: width).padding(.bottom, 28).frame(maxWidth: .infinity)
            }.scrollIndicators(.hidden)
                .onAppear {
                    if let id = library.returnTo { reader.scrollTo(library.membership[id] ?? id, anchor: .center) }
                }
        }
    }

    private func heading(_ title: String, _ count: Int, create: Bool) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 23, weight: .semibold)).tracking(-0.65)
            Text(padded(count)).font(.subheadline.monospaced()).foregroundStyle(Color.silver)
            Spacer()
            if create { newRoll.foregroundStyle(Color.silver) }
        }.frame(height: 68)
    }

    private var newRoll: some View {
        Button { grouping = GroupRequest() } label: {
            Label("New roll", systemImage: "plus.square.on.square").frame(minHeight: 44)
        }.font(.system(size: 16, weight: .medium))
    }

    @ViewBuilder private func contactSheetBar(_ layout: Layout) -> some View {
        let primary = activePrimary
        let primaryIdx = primary.flatMap { p in items.firstIndex(where: { $0.id == p.id }) } ?? 0
        let targetIDs = orderedTargetIDs
        let eligibleCount = library.eligibleTargetCount(in: targetIDs)
        let hasSelection = !selection.isEmpty

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: layout.compact ? 8 : 12) {
                // Primary frame navigation (preserves selectedIDs!)
                HStack(spacing: 2) {
                    Button {
                        library.movePrimary(by: -1, in: items)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 34)
                            .contentShape(Rectangle())
                    }
                    .disabled(primaryIdx <= 0)
                    .opacity(primaryIdx <= 0 ? 0.35 : 1)
                    .accessibilityLabel("Previous primary frame")
                    .accessibilityIdentifier("primary-prev")

                    if let primary {
                        Button {
                            library.open(primary)
                        } label: {
                            HStack(spacing: 6) {
                                Text("PRIMARY")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 3))
                                Text("\(padded(primaryIdx + 1)) · \(primary.frame.name)")
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                    .frame(maxWidth: layout.compact ? 110 : 170, alignment: .leading)
                            }
                            .padding(.horizontal, 6).frame(height: 34)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("primary-open")
                    }

                    Button {
                        library.movePrimary(by: 1, in: items)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 34)
                            .contentShape(Rectangle())
                    }
                    .disabled(primaryIdx + 1 >= items.count)
                    .opacity(primaryIdx + 1 >= items.count ? 0.35 : 1)
                    .accessibilityLabel("Next primary frame")
                    .accessibilityIdentifier("primary-next")
                }
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.5))

                // Pin / Unpin frozen reference finish
                if let primary, primary.edit.supportsScan {
                    let isPinnedPrimary = library.pinnedReference?.frameID == primary.id
                    Button {
                        if isPinnedPrimary { library.unpinReferenceFinish() }
                        else { library.pinReferenceFinish(from: primary) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isPinnedPrimary ? "pin.fill" : "pin")
                                .font(.system(size: 12))
                            Text(isPinnedPrimary ? "Ref pinned" : "Pin Ref")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(isPinnedPrimary ? Color.marker : .white)
                        .padding(.horizontal, 9).frame(height: 34)
                        .background(isPinnedPrimary ? Color.marker.opacity(0.14) : Color.white.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isPinnedPrimary ? Color.marker.opacity(0.45) : Color.rule, lineWidth: 0.5))
                    }
                    .accessibilityIdentifier("pin-reference-finish")
                }

                if let ref = library.pinnedReference, ref.frameID != primary?.id {
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Color.marker)
                        Text("Ref: \(ref.title)")
                            .font(.caption.weight(.medium)).foregroundStyle(Color.marker)
                            .lineLimit(1)
                        Button { library.unpinReferenceFinish() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13)).foregroundStyle(Color.silver)
                        }
                        .accessibilityLabel("Unpin reference finish")
                    }
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(Color.marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }

                // Eligible target counter
                HStack(spacing: 5) {
                    Text(hasSelection ? "\(selection.count) selected" : "\(items.count) frames")
                        .foregroundStyle(.white)
                    Text("·").foregroundStyle(Color.silver)
                    Text("\(eligibleCount) eligible")
                        .foregroundStyle(eligibleCount > 0 ? Color.marker : Color.silver)
                }
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9).frame(height: 30)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityIdentifier("eligible-target-count")

                // Hold Bypass button (press-and-hold shows unadjusted Scan across all cards)
                HStack(spacing: 5) {
                    Image(systemName: library.contactBypassHeld ? "eye.slash.fill" : "eye.slash")
                        .font(.system(size: 12))
                    Text(library.contactBypassHeld ? "Bypassing Finish" : "Hold Bypass")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(library.contactBypassHeld ? .black : .white)
                .padding(.horizontal, 10).frame(height: 34)
                .background(library.contactBypassHeld ? Color.marker : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(library.contactBypassHeld ? Color.marker : Color.rule, lineWidth: 0.5))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            if !library.contactBypassHeld { library.contactBypassHeld = true }
                        }
                        .onEnded { _ in
                            library.contactBypassHeld = false
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Hold Bypass")
                .accessibilityValue(library.contactBypassHeld ? "Bypassing Finish" : "Off")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { library.contactBypassHeld.toggle() }
                .accessibilityIdentifier("contact-hold-bypass")

                // Protection settings button
                Button {
                    protectionFocusID = primary?.id
                    showingProtectionSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.shield").font(.system(size: 12.5))
                        Text("Protect").font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).frame(height: 34)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.5))
                }
                .accessibilityIdentifier("batch-protect")

                // One-tap Batch Undo / Redo buttons
                if !library.batchUndoStack.isEmpty {
                    Button {
                        let res = library.undoLastBatch()
                        if res.preservedNewer.isEmpty {
                            batchNotice = "Undid batch (\(res.undone) \(res.undone == 1 ? "frame" : "frames") reverted)"
                        } else {
                            batchNotice = "Undid \(res.undone) frames · \(res.preservedNewer.count) with newer edits preserved"
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.uturn.backward.circle.fill")
                                .font(.system(size: 13))
                            Text("Undo Batch")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .accessibilityIdentifier("batch-undo")
                }

                if !library.batchRedoStack.isEmpty {
                    Button {
                        let res = library.redoLastBatch()
                        if res.preservedNewer.isEmpty {
                            batchNotice = "Redid batch (\(res.redone) \(res.redone == 1 ? "frame" : "frames") updated)"
                        } else {
                            batchNotice = "Redid \(res.redone) frames · \(res.preservedNewer.count) with newer edits preserved"
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.uturn.forward.circle")
                                .font(.system(size: 13))
                            Text("Redo Batch")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(Color.marker)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(Color.marker.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.marker.opacity(0.45), lineWidth: 0.5))
                    }
                    .accessibilityIdentifier("batch-redo")
                }
            }
            .padding(.vertical, 8)
        }
        .frame(height: 50)
    }

    private func batchNoticeBar(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.marker)
            Text(message).font(.caption.weight(.medium)).foregroundStyle(.white).lineLimit(1)
            Spacer()
            Button { batchNotice = nil } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Color.silver)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Dismiss batch status")
        }
        .frame(height: 34)
    }

    @ViewBuilder private func actions(_ s: Session) -> some View {
        Text("\(s.frame.width) × \(s.frame.height) · \(s.frame.raw ? "RAW" : "SDR")")
        Button(library.index.picks.contains(s.id) ? "Unpick" : "Pick") { library.toggle(s) }
        if let roll = library.owner(s) {
            if !roll.follows(s) {
                Button("Use roll stock (\(roll.stockName))") { library.relink([s], to: roll) }
                if s.edit.canBeRollStock && s.edit.index != roll.stockIndex {
                    Button("Make \(s.stock.name) roll default") {
                        library.makeRollDefault(s.edit.index, for: roll, including: s)
                    }
                }
            }
            Button("Move to Singles") { library.separate([s.id]); done() }
        } else {
            Button("Add to roll") { grouping = GroupRequest(photos: [s]) }
        }
        Divider()
        Button("Set as primary frame") { library.setPrimary(s.id) }
        if s.edit.supportsScan {
            Button("Copy Finish settings…") { copySource = s }
            let isPinned = library.pinnedReference?.frameID == s.id
            Button(isPinned ? "Unpin reference finish" : "Pin as reference finish") {
                if isPinned { library.unpinReferenceFinish() }
                else { library.pinReferenceFinish(from: s) }
            }
        }
        if library.clipboard != nil {
            Button("Paste Finish settings…") {
                let ids = [s.id]
                if let prop = library.proposePaste(to: ids) {
                    batchReview = BatchReviewSession(proposal: prop) {
                        library.proposePaste(to: ids)
                    }
                }
            }
        }
        let isProtected = library.protectionPolicy.isFrameProtected(s.id)
        Button(isProtected ? "Unprotect frame" : "Protect frame") {
            library.toggleFrameProtection(s.id)
        }
        Button("Group protections…") {
            protectionFocusID = s.id
            showingProtectionSheet = true
        }
        Divider()
        Button("Load recipe") { intake.recipe = s; intake.newName = nil; intake.files = true }
        Button("Reset edits") { library.reset(s) }
        if !s.frame.example {
            Button("Delete from Library", role: .destructive) { removing = s }
        }
    }

    private func grid(width: CGFloat, height: CGFloat, layout: Layout) -> some View {
        let count = max(1, (layout.compact ? 3 : layout.stacked ? 4 : 5) - density)
        let gap: CGFloat = layout.compact ? 8 : 14
        let columns = Array(repeating: GridItem(.flexible(), spacing: gap), count: count)
        let cell = (width - gap * CGFloat(count - 1)) / CGFloat(count)
        let ideal = (height - 26 - CGFloat(count - 1) * 32 - CGFloat(count - 2) * 10) / CGFloat(max(1, count - 1))
        let h = max(cell * 0.52, min(ideal, cell * 0.76))
        let displayed = items
        let primaryID = activePrimary?.id
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { i, s in
                        let roll = library.owner(s)
                        let number = library.sheet != nil && !filtered ? i : roll?.frames.firstIndex(of: s.id)
                        let isSelected = selection.contains(s.id)
                        let isPrimary = s.id == primaryID
                        let isPinnedRef = library.pinnedReference?.frameID == s.id
                        let protectReason = library.protectionBadgeReason(for: s)
                        let groupOnlyProtected = !library.protectionPolicy.protectedGroups(for: s.id).isEmpty
                            && !library.protectionPolicy.isFrameProtected(s.id)
                            && (ScanBatchEngine.skipReason(for: library.batchSnapshot(for: s), policy: library.protectionPolicy, requireMaterialMatch: nil) == nil)
                        VStack(spacing: 0) {
                            Button {
                                if selecting {
                                    if !library.selectedIDs.insert(s.id).inserted {
                                        library.selectedIDs.remove(s.id)
                                    }
                                } else {
                                    library.open(s)
                                }
                            } label: {
                                ContactImage(session: s, bypassScan: library.contactBypassHeld)
                                    .frame(height: h)
                                    .overlay {
                                        if isSelected {
                                            Rectangle().strokeBorder(Color.marker, lineWidth: 2.5)
                                        } else if isPrimary {
                                            ProofOutline()
                                        }
                                    }
                                    .overlay(alignment: .topLeading) {
                                        HStack(spacing: 4) {
                                            if isPrimary {
                                                Text("PRIMARY")
                                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                                    .foregroundStyle(.black)
                                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                                    .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 3))
                                                    .shadow(radius: 2)
                                            }
                                            if isPinnedRef {
                                                HStack(spacing: 2) {
                                                    Image(systemName: "pin.fill").font(.system(size: 8))
                                                    Text("REF").font(.system(size: 9, weight: .bold, design: .monospaced))
                                                }
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 5).padding(.vertical, 2)
                                                .background(Color.marker, in: RoundedRectangle(cornerRadius: 3))
                                                .shadow(radius: 2)
                                            }
                                        }
                                        .padding(7)
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        if protectReason != nil {
                                            HStack(spacing: 3) {
                                                Image(systemName: groupOnlyProtected ? "shield.lefthalf.filled" : "lock.shield.fill")
                                                    .font(.system(size: 10))
                                                if !layout.compact {
                                                    Text(groupOnlyProtected ? "Group" : "Protected")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                }
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6).padding(.vertical, 3)
                                            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4))
                                            .padding(7)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if selecting {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.title2).foregroundStyle(isSelected ? Color.marker : .white)
                                                .shadow(radius: 4).padding(10)
                                        }
                                    }.contentShape(Rectangle())
                            }
                            .accessibilityLabel(s.frame.name)
                            .accessibilityIdentifier("frame-\(i)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .contextMenu { actions(s) }
                            HStack(spacing: 8) {
                                FrameLabel(session: s, number: number, roll: roll, showTitle: library.sheet == nil,
                                           bypassed: library.contactBypassHeld)
                                Spacer(minLength: 0)
                                if !selecting { PickButton(session: s, small: true) }
                            }.frame(height: 32)
                        }.id(s.id)
                    }
                }.frame(width: width).padding(.vertical, 13).frame(maxWidth: .infinity)
            }
            .onAppear {
                if let id = library.returnTo { reader.scrollTo(id, anchor: .center) }
            }
        }
        .id((library.sheetID ?? library.tab.rawValue) + (filtered ? "-picked" : ""))
        .scrollIndicators(.hidden)
        .simultaneousGesture(MagnifyGesture().onEnded { value in
            if value.magnification > 1.18 { density = min(2, density + 1) }
            if value.magnification < 0.84 { density = max(0, density - 1) }
        })
    }

    @ViewBuilder private func footer(_ layout: Layout) -> some View {
        HStack(spacing: layout.compact ? 8 : 14) {
            if selecting {
                Button(selection.count == items.count ? "Clear" : "Select all") {
                    library.selectedIDs = selection.count == items.count ? [] : Set(items.map(\.id))
                }.frame(minHeight: 44)
                Text("\(selection.count)").monospacedDigit().foregroundStyle(Color.silver)
                Spacer(minLength: 0)
                Group {
                    batchActionMenu(layout)
                    Button {
                        library.flag(selection, on: !selection.isSubset(of: library.index.picks))
                        done()
                    } label: {
                        Image(systemName: selection.isSubset(of: library.index.picks) ? "flag.slash" : "flag")
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel(selection.isSubset(of: library.index.picks) ? "Unpick selected" : "Pick selected")
                    if library.sheet != nil {
                        Button(selection.count == 1 ? "Make single" : "Make singles") { confirmingSplit = true }
                    } else if chosen.allSatisfy({ library.membership[$0.id] == nil }) {
                        Button("Add to roll") { grouping = GroupRequest(photos: chosen) }
                    }
                    Button("Set film") { showingStocks = true }
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(.black)
                        .popover(isPresented: $showingStocks) {
                            if let s = chosen.first {
                                StockList(session: s, batch: chosen, completed: { done() })
                            }
                        }
                }.disabled(selection.isEmpty).opacity(selection.isEmpty ? 0.4 : 1)
            } else if let roll = library.sheet {
                let resume = library.resume(roll)
                let exceptions = library.members(roll).filter { !roll.follows($0) }
                Button { showingStocks = true } label: {
                    HStack(spacing: 12) {
                        StockRule(diverged: false).frame(height: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(roll.stockName).font(.system(size: 19, weight: .semibold))
                                Image(systemName: "chevron.down").font(.caption)
                            }
                            Text("Roll stock").font(.caption).foregroundStyle(Color.silver)
                        }
                    }.contentShape(Rectangle())
                }.accessibilityIdentifier("roll-stock")
                .popover(isPresented: $showingStocks) {
                    if let s = resume ?? library.members(roll).first {
                        StockList(session: s, defaultFor: roll)
                    }
                }
                if !exceptions.isEmpty {
                    Button {
                        showingOverrides = true
                    } label: {
                        Text("\(exceptions.count) override\(exceptions.count == 1 ? "" : "s")")
                            .font(layout.compact ? .caption : .subheadline)
                            .foregroundStyle(Color.marker)
                            .padding(.horizontal, layout.compact ? 8 : 10).frame(minHeight: 34)
                            .background(Color.marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.marker.opacity(0.35), lineWidth: 0.75))
                    }
                    .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                batchActionMenu(layout)
                if let resume, let offset = roll.frames.firstIndex(of: resume.id) {
                    Button { library.open(resume) } label: {
                        HStack { Text("Resume " + padded(offset + 1)); Image(systemName: "arrow.right") }
                            .frame(minHeight: 44)
                    }.accessibilityIdentifier("resume")
                }
            } else {
                Text("\(items.count) photographs").font(.subheadline.monospaced()).foregroundStyle(Color.silver)
                Spacer()
                batchActionMenu(layout)
                newRoll
            }
        }
        .overlay {
            if !selecting && !layout.compact {
                HStack(spacing: 4) {
                    Button { density -= 1 } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                        .disabled(density <= 0).accessibilityLabel("Smaller frames")
                    ForEach(0..<3) { i in
                        Rectangle().fill(i <= density ? Color.marker : .rule).frame(width: 21, height: 3)
                    }
                    Button { density += 1 } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                        .disabled(density >= 2).accessibilityLabel("Larger frames")
                }
            }
        }
        .font(.system(size: layout.compact ? 13 : 16, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.72).padding(.bottom, 8).frame(height: 81)
    }

    @ViewBuilder private func batchActionMenu(_ layout: Layout) -> some View {
        let primary = activePrimary
        let targets = orderedTargetIDs
        Menu {
            if let primary, primary.edit.supportsScan {
                Button {
                    copySource = primary
                } label: {
                    Label("Copy Finish settings from primary…", systemImage: "doc.on.doc")
                }
            }
            if let clip = library.clipboard {
                Button {
                    if let prop = library.proposePaste(to: targets) {
                        batchReview = BatchReviewSession(proposal: prop) {
                            library.proposePaste(to: targets)
                        }
                    }
                } label: {
                    Label("Paste from \(clip.sourceName)…", systemImage: "doc.on.clipboard")
                }
            }
            if let primary, primary.edit.supportsScan {
                Button {
                    showingSyncSheet = true
                } label: {
                    Label("Sync selected settings…", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            Button {
                showingAdjustSheet = true
            } label: {
                Label("Adjust selection…", systemImage: "slider.horizontal.3")
            }
            if let ref = library.pinnedReference {
                Button {
                    showingMatchSheet = true
                } label: {
                    Label("Match reference (\(ref.title))…", systemImage: "pin.fill")
                }
            } else if let primary, primary.edit.supportsScan {
                Button {
                    library.pinReferenceFinish(from: primary)
                } label: {
                    Label("Pin primary as reference finish", systemImage: "pin")
                }
            }
            Divider()
            Button {
                showingLightingGroupsSheet = true
            } label: {
                Label("Lighting Groups…", systemImage: "sun.max")
            }
            .disabled(targets.isEmpty)
            Divider()
            Button {
                repeatLastBatchExport = false
                showingBatchExportSheet = true
            } label: {
                Label("Batch Export…", systemImage: "square.and.arrow.up.on.square")
            }
            if BatchExportSetup.loadLast() != nil {
                Button {
                    repeatLastBatchExport = true
                    showingBatchExportSheet = true
                } label: {
                    Label("Repeat last export…", systemImage: "arrow.clockwise")
                }
            }
            Divider()
            Button {
                protectionFocusID = primary?.id
                showingProtectionSheet = true
            } label: {
                Label("Protection rules & masks…", systemImage: "lock.shield")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up")
                Text(layout.compact ? "Sync" : "Batch Sync")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, layout.compact ? 10 : 12).frame(height: 40)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.75))
        }
        .accessibilityIdentifier("batch-sync-menu")
    }
}

private struct RollCover: View {
    @Environment(PhotoLibrary.self) private var library
    let roll: FilmRoll
    let height: CGFloat

    var body: some View {
        let cover = roll.frames.prefix(3).compactMap { library.byID[$0] }
        VStack(spacing: 13) {
            GeometryReader { geo in
                HStack(spacing: 4) {
                    if let s = cover.first {
                        ContactImage(session: s, fill: true).id(s.id)
                            .frame(width: cover.count == 1 ? geo.size.width : (geo.size.width - 4) * 0.667)
                    }
                    if cover.count > 1 {
                        VStack(spacing: 4) {
                            ForEach(cover.dropFirst()) { s in ContactImage(session: s, fill: true) }
                        }
                    }
                }
            }.frame(height: height)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(roll.name).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                    Text("\(roll.created.formatted(date: .abbreviated, time: .omitted))  ·  \(roll.frames.count) \(roll.frames.count == 1 ? "frame" : "frames")")
                        .font(.subheadline).foregroundStyle(Color.silver)
                }
                Spacer(minLength: 0)
                StockRule(diverged: false).frame(height: 16)
                Text(roll.stockName).font(.subheadline).foregroundStyle(Color.silver)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.silver)
            }.lineLimit(1).minimumScaleFactor(0.75)
        }.padding(.bottom, 6).contentShape(Rectangle())
    }
}

struct FrameLabel: View {
    let session: Session
    let number: Int?
    let roll: FilmRoll?
    var showTitle = false
    var bypassed = false
    var body: some View {
        let override = roll?.follows(session) == false
        HStack(spacing: 8) {
            if let number { Text(padded(number + 1)).font(.caption.monospaced()) }
            if showTitle { Text(roll?.name ?? session.frame.name).lineLimit(1) }
            else if override { Text(session.filmName).lineLimit(1).foregroundStyle(Color.marker) }
            else if session.edit.offset(.exposure) != 0 {
                Text(Control.exposure.label(session.edit.offset(.exposure), unit: true))
            }
            if session.edit.activeScan != nil {
                Text(bypassed ? "Bypass" : "Finish")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(bypassed ? Color.silver : Color.marker)
            }
        }.font(.caption).foregroundStyle(Color.silver)
    }
}

struct PickButton: View {
    @Environment(PhotoLibrary.self) private var library
    let session: Session
    var small = false
    var onCase = false

    var body: some View {
        let picked = library.index.picks.contains(session.id)
        Button { library.toggle(session) } label: {
            Group {
                if onCase {
                    Image(systemName: picked ? "flag.fill" : "flag")
                        .frame(width: 38, height: 38).machineKey(active: picked)
                } else {
                    Image(systemName: picked ? "flag.fill" : "flag")
                        .foregroundStyle(picked ? Color.marker : small ? .silver : .white)
                }
            }
                .font(.system(size: small ? 14 : 18))
                .frame(width: 44, height: small ? 32 : 44, alignment: small ? .trailing : .center)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(picked ? "Unpick frame" : "Pick frame")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
