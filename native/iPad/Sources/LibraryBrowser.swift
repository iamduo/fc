import SwiftUI

private func padded(_ value: Int) -> String { String(format: "%02d", value) }
private func frameCode(_ index: Int) -> String { String(format: "%02dA", index + 1) }

struct LibraryBrowser: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(Intake.self) private var intake
    @AppStorage("opticalLightTable") private var lightTable = false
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
        let p = OpticalPalette(lightTable: lightTable)
        let core = AnyView(
            GeometryReader { geo in
                let layout = Layout(size: geo.size)
                let margin: CGFloat = layout.compact ? 14 : (layout.stacked ? 21 : 28)
                let width = geo.size.width - 2 * margin
                let hasContextBar = !home && !items.isEmpty
                let height = geo.size.height - (layout.compact ? 206 : 150) - (hasContextBar ? 50 : 0)
                VStack(spacing: 0) {
                    AnyView(header(layout, palette: p))
                        .padding(.horizontal, margin)
                        .background(p.rail)
                    OpticalHairline()
                    if hasContextBar {
                        AnyView(contactSheetBar(layout, palette: p))
                            .padding(.horizontal, margin)
                            .background(p.rail)
                        OpticalHairline()
                    }
                    if let batchNotice {
                        AnyView(batchNoticeBar(batchNotice, palette: p))
                            .padding(.horizontal, margin)
                            .background(p.rail)
                        OpticalHairline()
                    }
                    if library.sessions.isEmpty {
                        AnyView(emptyLibrary(p))
                            .background(p.bg)
                    } else if home {
                        AnyView(collections(width: width, stacked: layout.stacked, palette: p))
                            .background(p.bg)
                    } else if items.isEmpty {
                        ContentUnavailableView("No picks yet", systemImage: "flag",
                                               description: Text("Tap the flag on a photograph to pick it."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(p.photoWell)
                            .foregroundStyle(.white)
                    } else {
                        AnyView(grid(width: width, height: height, layout: layout, palette: p))
                            .background(p.photoWell)
                    }
                    if !home && !library.sessions.isEmpty {
                        OpticalHairline()
                        AnyView(footer(layout, palette: p))
                            .padding(.horizontal, margin)
                            .background(p.rail)
                    }
                }.frame(width: geo.size.width, height: geo.size.height)
            }
            .statusBarHidden(true)
            .background(p.bg).ignoresSafeArea(.container, edges: [.top, .bottom])
            .foregroundStyle(p.ink).buttonStyle(.plain)
            .environment(\.opticalLightTable, lightTable)
            .preferredColorScheme(lightTable ? .light : .dark)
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
                }) { request in GroupPanel(request: request).environment(\.opticalLightTable, lightTable) }
                .sheet(item: $renaming) { roll in GroupPanel(request: .init(rename: roll)).environment(\.opticalLightTable, lightTable) }
                .sheet(isPresented: $showingOverrides) {
                    if let roll = library.sheet { Overrides(roll: roll).environment(\.opticalLightTable, lightTable) }
                }
        )
        let withBatchSheets = AnyView(
            withPrimarySheets
                .sheet(item: $copySource) { src in
                    let pasteIDs = chosen.map(\.id).filter { $0 != src.id }
                    BatchCopySheet(source: src, pasteTargets: pasteIDs) { review in
                        presentReview(review)
                    }
                    .environment(\.opticalLightTable, lightTable)
                }
                .sheet(isPresented: $showingSyncSheet) {
                    if let primary = activePrimary {
                        BatchSyncSettingsSheet(primary: primary, targetIDs: orderedTargetIDs) { review in
                            presentReview(review)
                        }
                        .environment(\.opticalLightTable, lightTable)
                    }
                }
                .sheet(isPresented: $showingAdjustSheet) {
                    BatchAdjustSelectionSheet(targetIDs: orderedTargetIDs) { review in
                        presentReview(review)
                    }
                    .environment(\.opticalLightTable, lightTable)
                }
                .sheet(isPresented: $showingMatchSheet) {
                    if let ref = library.pinnedReference {
                        BatchMatchReferenceSheet(reference: ref, targetIDs: orderedTargetIDs) { review in
                            presentReview(review)
                        }
                        .environment(\.opticalLightTable, lightTable)
                    }
                }
                .sheet(item: $batchReview) { review in
                    BatchPreviewSheet(review: review) { op in
                        batchNotice = "Applied: \(op.label)"
                    }
                    .environment(\.opticalLightTable, lightTable)
                }
        )
        return withBatchSheets
            .sheet(isPresented: $showingLightingGroupsSheet) {
                LightingGroupsSheet(frameIDs: orderedTargetIDs) { op in
                    batchNotice = "Applied: \(op.label)"
                }
                .environment(\.opticalLightTable, lightTable)
            }
            .sheet(isPresented: $showingProtectionSheet) {
                BatchProtectionSheet(sessions: items, focusedFrameID: protectionFocusID)
                    .environment(\.opticalLightTable, lightTable)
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
                .environment(\.opticalLightTable, lightTable)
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

    private func emptyLibrary(_ p: OpticalPalette) -> some View {
        VStack(spacing: 18) {
            Text("Photographs").font(.title2.weight(.semibold)).foregroundStyle(p.ink)
            Text("Open a photograph or select several to start a roll.")
                .foregroundStyle(p.inkSecondary).multilineTextAlignment(.center)
            ImportSources()
        }.frame(maxWidth: 380).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func done() { selecting = false; library.selectedIDs.removeAll() }

    private func header(_ layout: Layout, palette p: OpticalPalette) -> some View {
        @Bindable var intake = intake
        let twoRowTabs = layout.compact || (library.sheet != nil && layout.width < 940)
        return VStack(spacing: 0) {
            ZStack {
                HStack(spacing: layout.stacked ? 8 : 12) {
                    if let roll = library.sheet {
                        Button { done(); library.browse() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                if !layout.compact { Text("Library") }
                            }.foregroundStyle(p.ink).frame(minWidth: 36, minHeight: 44)
                        }.accessibilityLabel("Library")
                        OpticalHairline(vertical: true).frame(height: 20)
                        Button { renamingHeader = true } label: {
                            HStack(spacing: 6) {
                                Text(roll.name).font(.system(size: layout.stacked ? 17 : 19, weight: .semibold))
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                                Image(systemName: "pencil").font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(p.inkSecondary)
                            }
                            .frame(maxWidth: twoRowTabs ? 240 : 250, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }.accessibilityLabel("Rename roll").accessibilityValue(roll.name)
                        .popover(isPresented: $renamingHeader) {
                            ToolPanel(width: 348) { RenameRollPanel(roll: roll) }
                                .environment(\.opticalLightTable, lightTable)
                        }
                    } else {
                        let showName = layout.width > 950 || layout.compact && layout.width > 420
                        FilmMark(width: 24).accessibilityHidden(showName)
                        if showName {
                            Text("Film Computer")
                                .font(.system(size: 19, weight: .semibold)).tracking(-0.55)
                                .foregroundStyle(p.ink)
                        }
                    }
                    Spacer(minLength: 0)
                    if layout.width >= 560 {
                        OpticalModeToggle(lightTable: $lightTable)
                        OpticalHairline(vertical: true).frame(height: 18)
                    }
                    if !library.sessions.isEmpty {
                        Button {
                            repeatLastBatchExport = false
                            showingBatchExportSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up.on.square")
                                    .foregroundStyle(p.coral)
                                if !layout.compact && layout.width >= 900 {
                                    Text("Batch Export…").foregroundStyle(p.ink)
                                }
                            }.frame(minWidth: 36, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Batch Export")
                        .accessibilityIdentifier("library-batch-export")
                        OpticalHairline(vertical: true).frame(height: 18)
                        Button(selecting ? "Done" : "Select") {
                            if selecting { done() }
                            else {
                                if home { library.tab = .all }
                                selecting = true
                            }
                        }.frame(minHeight: 44).foregroundStyle(selecting ? p.coral : p.ink)
                        if !selecting { OpticalHairline(vertical: true).frame(height: 18) }
                    }
                    if !selecting {
                        Button {
                            intake.recipe = nil
                            intake.newName = nil
                            intake.newStockID = nil
                            intake.showChoices = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                                Text(library.sheet == nil ? "Import" : "Add")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(p.invInk)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(p.invBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .popover(isPresented: $intake.showChoices) {
                            ImportOptions().environment(\.opticalLightTable, lightTable)
                        }
                    }
                }.font(.system(size: 15, weight: .medium))
                if !twoRowTabs { tabs(p) }
            }.frame(height: twoRowTabs ? 54 : 60)
            if twoRowTabs { tabs(p) }
        }
    }

    private func tabs(_ p: OpticalPalette) -> some View {
        HStack(spacing: 12) {
            if library.sheet != nil {
                tab("All frames", rows.count, selected: !filtered, palette: p) { library.onlyPicks = false }
                tab("Picks", rows.filter { library.index.picks.contains($0.id) }.count,
                    selected: filtered, palette: p) { library.onlyPicks = true }
            } else {
                ForEach(PhotoLibrary.Tab.allCases, id: \.self) { item in
                    tab(item.rawValue, selected: library.tab == item, palette: p) { library.tab = item }
                }
            }
        }
    }

    private func tab(_ label: String, _ count: Int? = nil, selected: Bool, palette p: OpticalPalette, action: @escaping () -> Void) -> some View {
        Button { done(); action() } label: {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 15, weight: selected ? .semibold : .regular))
                if let count { Text(padded(count)).font(.caption.monospaced()).foregroundStyle(p.inkSecondary) }
            }
            .foregroundStyle(selected ? p.ink : p.inkSecondary)
            .padding(.horizontal, 8).frame(height: 46).contentShape(Rectangle())
            .overlay(alignment: .bottom) { if selected { NavigationRule() } }
        }.accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func collections(width: CGFloat, stacked: Bool, palette p: OpticalPalette) -> some View {
        let singles = library.singles
        let count = width < 520 ? 2 : (width > 1320 ? 4 : 3)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
        let covers = Array(repeating: GridItem(.flexible(), spacing: 20), count: stacked ? 1 : 2)
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !library.rolls.isEmpty {
                        heading("01 / FILM ROLLS", "Rolls", library.rolls.count, create: true, palette: p)
                        LazyVGrid(columns: covers, spacing: 18) {
                            ForEach(library.rolls) { roll in
                                Button { library.browse(roll) } label: {
                                    RollCover(roll: roll, height: stacked ? min(260, width * 0.34) : min(260, width * 0.19))
                                }.accessibilityLabel(roll.name).accessibilityValue("\(roll.frames.count) frames")
                                    .contextMenu { Button("Rename roll") { renaming = roll } }
                            }
                        }
                    }
                    if !singles.isEmpty {
                        if !library.rolls.isEmpty { OpticalHairline().padding(.top, 24) }
                        heading(library.rolls.isEmpty ? "01 / SINGLES" : "02 / SINGLES", "Singles", singles.count, create: library.rolls.isEmpty, palette: p)
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(singles) { s in
                                VStack(spacing: 0) {
                                    Button { library.open(s) } label: {
                                        ContactImage(session: s, fill: true)
                                            .frame(height: width / CGFloat(count) * 0.59)
                                            .background(p.photoWell)
                                            .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel(s.frame.name)
                                    .accessibilityIdentifier("single-" + s.id)
                                    .contextMenu { actions(s) }
                                    OpticalHairline()
                                    HStack(spacing: 8) {
                                        Text(s.frame.name)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .foregroundStyle(p.ink)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                        if width > 820 {
                                            Text(s.filmName.uppercased())
                                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(p.inkSecondary)
                                                .lineLimit(1)
                                        }
                                        PickButton(session: s, small: true)
                                    }
                                    .padding(.horizontal, 11)
                                    .frame(height: 36)
                                }
                                .background(p.rail, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                            }
                        }
                    }
                }
                .frame(width: width).padding(.top, 10).padding(.bottom, 28).frame(maxWidth: .infinity)
            }.scrollIndicators(.hidden)
                .onAppear {
                    if let id = library.returnTo { reader.scrollTo(library.membership[id] ?? id, anchor: .center) }
                }
        }
    }

    private func heading(_ sectionCode: String, _ title: String, _ count: Int, create: Bool, palette p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            OpticalSectionHeader(title: sectionCode, detail: "\(padded(count)) ITEMS")
            HStack(spacing: 12) {
                Text(title).font(.system(size: 23, weight: .regular)).tracking(-0.65).foregroundStyle(p.ink)
                Spacer()
                if create { newRoll(p) }
            }
        }
        .padding(.top, 14).padding(.bottom, 12)
    }

    private func newRoll(_ p: OpticalPalette) -> some View {
        Button { grouping = GroupRequest() } label: {
            Label("New roll", systemImage: "plus.square.on.square")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(p.inkSecondary)
                .padding(.horizontal, 10).frame(height: 34)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
    }

    @ViewBuilder private func contactSheetBar(_ layout: Layout, palette p: OpticalPalette) -> some View {
        let primary = activePrimary
        let primaryIdx = primary.flatMap { pr in items.firstIndex(where: { $0.id == pr.id }) } ?? 0
        let targetIDs = orderedTargetIDs
        let eligibleCount = library.eligibleTargetCount(in: targetIDs)
        let hasSelection = !selection.isEmpty

        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: layout.compact ? 8 : 10) {
                HStack(spacing: 2) {
                    Button {
                        library.movePrimary(by: -1, in: items)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.ink)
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
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(p.invInk)
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(p.invBg, in: RoundedRectangle(cornerRadius: 3))
                                Text("\(frameCode(primaryIdx)) · \(primary.frame.name)")
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(p.ink)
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
                            .foregroundStyle(p.ink)
                            .frame(width: 30, height: 34)
                            .contentShape(Rectangle())
                    }
                    .disabled(primaryIdx + 1 >= items.count)
                    .opacity(primaryIdx + 1 >= items.count ? 0.35 : 1)
                    .accessibilityLabel("Next primary frame")
                    .accessibilityIdentifier("primary-next")
                }
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))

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
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(isPinnedPrimary ? p.coral : p.ink)
                        .padding(.horizontal, 9).frame(height: 34)
                        .background(isPinnedPrimary ? p.coral.opacity(0.14) : p.surface,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(isPinnedPrimary ? p.coral.opacity(0.45) : p.line, lineWidth: 0.75))
                    }
                    .accessibilityIdentifier("pin-reference-finish")
                }

                if let ref = library.pinnedReference, ref.frameID != primary?.id {
                    HStack(spacing: 5) {
                        Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(p.coral)
                        Text("Ref: \(ref.title)")
                            .font(.caption.weight(.medium)).foregroundStyle(p.coral)
                            .lineLimit(1)
                        Button { library.unpinReferenceFinish() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13)).foregroundStyle(p.inkSecondary)
                        }
                        .accessibilityLabel("Unpin reference finish")
                    }
                    .padding(.horizontal, 8).frame(height: 30)
                    .background(p.coral.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack(spacing: 5) {
                    Text(hasSelection ? "\(selection.count) selected" : "\(items.count) frames")
                        .foregroundStyle(p.ink)
                    Text("·").foregroundStyle(p.inkSecondary)
                    Text("\(eligibleCount) eligible")
                        .foregroundStyle(eligibleCount > 0 ? p.coral : p.inkSecondary)
                }
                .font(.system(size: 11.5, design: .monospaced))
                .padding(.horizontal, 9).frame(height: 30)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.line, lineWidth: 0.6))
                .accessibilityIdentifier("eligible-target-count")

                HStack(spacing: 5) {
                    Image(systemName: library.contactBypassHeld ? "eye.slash.fill" : "eye.slash")
                        .font(.system(size: 12))
                        .foregroundStyle(library.contactBypassHeld ? p.signal : p.inkSecondary)
                    Text(library.contactBypassHeld ? "Bypassing Finish" : "Hold Bypass")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(library.contactBypassHeld ? p.invInk : p.ink)
                .padding(.horizontal, 10).frame(height: 34)
                .background(library.contactBypassHeld ? p.invBg : p.surface,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(library.contactBypassHeld ? p.signal : p.line, lineWidth: library.contactBypassHeld ? 1.1 : 0.75))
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

                Button {
                    protectionFocusID = primary?.id
                    showingProtectionSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.shield").font(.system(size: 12))
                        Text("Protect").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(p.ink)
                    .padding(.horizontal, 9).frame(height: 34)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))
                }
                .accessibilityIdentifier("batch-protect")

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
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(p.invInk)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(p.invBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(p.coral)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(p.coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.coral.opacity(0.45), lineWidth: 0.75))
                    }
                    .accessibilityIdentifier("batch-redo")
                }
            }
            .padding(.vertical, 8)
        }
        .frame(height: 50)
    }

    private func batchNoticeBar(_ message: String, palette p: OpticalPalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(p.coral)
            Text(message).font(.caption.weight(.medium)).foregroundStyle(p.ink).lineLimit(1)
            Spacer()
            Button { batchNotice = nil } label: {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(p.inkSecondary)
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

    private func grid(width: CGFloat, height: CGFloat, layout: Layout, palette p: OpticalPalette) -> some View {
        let count = max(1, (layout.compact ? 3 : layout.stacked ? 4 : 5) - density)
        let gap: CGFloat = layout.compact ? 8 : 14
        let columns = Array(repeating: GridItem(.flexible(), spacing: gap), count: count)
        let cell = (width - gap * CGFloat(count - 1)) / CGFloat(count)
        let ideal = (height - 26 - CGFloat(count - 1) * 36 - CGFloat(count - 2) * 12) / CGFloat(max(1, count - 1))
        let h = max(cell * 0.52, min(ideal, cell * 0.74))
        let displayed = items
        let primaryID = activePrimary?.id
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { i, s in
                        let roll = library.owner(s)
                        let number = library.sheet != nil && !filtered ? i : roll?.frames.firstIndex(of: s.id)
                        let isSelected = selection.contains(s.id)
                        let isPrimary = s.id == primaryID
                        let isPinnedRef = library.pinnedReference?.frameID == s.id
                        let isOverride = roll.map { !$0.follows(s) } == true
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
                                            Rectangle().strokeBorder(p.coral, lineWidth: 2.5)
                                        } else if isPrimary {
                                            ProofOutline()
                                        }
                                    }
                                    .overlay(alignment: .topLeading) {
                                        HStack(spacing: 4) {
                                            if isPrimary {
                                                Text("PRIMARY")
                                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                    .foregroundStyle(.black)
                                                    .padding(.horizontal, 5.5).padding(.vertical, 2.5)
                                                    .background(.white.opacity(0.94), in: RoundedRectangle(cornerRadius: 3.5))
                                                    .shadow(radius: 2)
                                            }
                                            if isPinnedRef {
                                                HStack(spacing: 2) {
                                                    Image(systemName: "pin.fill").font(.system(size: 8))
                                                    Text("REF").font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                }
                                                .foregroundStyle(FilmIdentity.signal)
                                                .padding(.horizontal, 5.5).padding(.vertical, 2.5)
                                                .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 3.5))
                                                .overlay(RoundedRectangle(cornerRadius: 3.5).strokeBorder(FilmIdentity.signal.opacity(0.75), lineWidth: 0.75))
                                                .shadow(radius: 2)
                                            }
                                            if isOverride {
                                                Text("OVERRIDE")
                                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(FilmIdentity.signal)
                                                    .padding(.horizontal, 5.5).padding(.vertical, 2.5)
                                                    .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 3.5))
                                                    .overlay(RoundedRectangle(cornerRadius: 3.5).strokeBorder(FilmIdentity.signal.opacity(0.6), lineWidth: 0.7))
                                            }
                                        }
                                        .padding(7)
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        if protectReason != nil {
                                            HStack(spacing: 3) {
                                                Image(systemName: groupOnlyProtected ? "shield.lefthalf.filled" : "lock.shield.fill")
                                                    .font(.system(size: 9.5))
                                                if !layout.compact {
                                                    Text(groupOnlyProtected ? "GROUP" : "LOCKED")
                                                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                                }
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6).padding(.vertical, 2.5)
                                            .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 4))
                                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
                                            .padding(7)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if selecting {
                                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                                .font(.title2).foregroundStyle(isSelected ? p.coral : .white)
                                                .shadow(radius: 4).padding(9)
                                        }
                                    }.contentShape(Rectangle())
                            }
                            .accessibilityLabel(s.frame.name)
                            .accessibilityIdentifier("frame-\(i)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .contextMenu { actions(s) }

                            HStack(spacing: 6) {
                                FrameLabel(session: s, number: number, roll: roll, showTitle: true,
                                           bypassed: library.contactBypassHeld)
                                Spacer(minLength: 0)
                                if !selecting { PickButton(session: s, small: true, darkSurface: true) }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(Color(red: 0.071, green: 0.071, blue: 0.082))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? p.coral : (isPrimary ? Color.white.opacity(0.55) : Color.white.opacity(0.11)),
                                              lineWidth: isSelected ? 1.5 : 0.8)
                        )
                        .id(s.id)
                    }
                }.frame(width: width).padding(.vertical, 16).frame(maxWidth: .infinity)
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

    @ViewBuilder private func footer(_ layout: Layout, palette p: OpticalPalette) -> some View {
        HStack(spacing: layout.compact ? 8 : 14) {
            if selecting {
                Spacer(minLength: 0)
                OpticalFloatingDock {
                    Button(selection.count == items.count ? "Clear" : "Select all") {
                        library.selectedIDs = selection.count == items.count ? [] : Set(items.map(\.id))
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 34)

                    Text("\(selection.count) SELECTED")
                        .font(.system(size: 10, weight: .bold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Color(red: 0.953, green: 0.949, blue: 0.933), in: Capsule())

                    Group {
                        batchActionMenu(layout, inDock: true)
                        Button {
                            library.flag(selection, on: !selection.isSubset(of: library.index.picks))
                            done()
                        } label: {
                            Image(systemName: selection.isSubset(of: library.index.picks) ? "flag.slash" : "flag")
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 34)
                        }.accessibilityLabel(selection.isSubset(of: library.index.picks) ? "Unpick selected" : "Pick selected")
                        if library.sheet != nil {
                            Button(selection.count == 1 ? "Make single" : "Make singles") { confirmingSplit = true }
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10).frame(height: 34)
                        } else if chosen.allSatisfy({ library.membership[$0.id] == nil }) {
                            Button("Add to roll") { grouping = GroupRequest(photos: chosen) }
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10).frame(height: 34)
                        }
                        Button("Set film") { showingStocks = true }
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(Color(red: 0.953, green: 0.949, blue: 0.933), in: Capsule(style: .continuous))
                            .foregroundStyle(Color(red: 0.047, green: 0.047, blue: 0.055))
                            .popover(isPresented: $showingStocks) {
                                if let s = chosen.first {
                                    StockList(session: s, batch: chosen, completed: { done() })
                                        .environment(\.opticalLightTable, lightTable)
                                }
                            }
                    }.disabled(selection.isEmpty).opacity(selection.isEmpty ? 0.38 : 1)
                }
                Spacer(minLength: 0)
            } else if let roll = library.sheet {
                let resume = library.resume(roll)
                let exceptions = library.members(roll).filter { !roll.follows($0) }
                Button { showingStocks = true } label: {
                    HStack(spacing: 12) {
                        StockRule(diverged: false).frame(height: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(roll.stockName).font(.system(size: 18, weight: .semibold)).foregroundStyle(p.ink)
                                Image(systemName: "chevron.down").font(.caption).foregroundStyle(p.inkSecondary)
                            }
                            Text("ROLL STOCK").font(.system(size: 9.5, weight: .medium, design: .monospaced)).tracking(0.9).foregroundStyle(p.inkSecondary)
                        }
                    }.contentShape(Rectangle())
                }.accessibilityIdentifier("roll-stock")
                .popover(isPresented: $showingStocks) {
                    if let s = resume ?? library.members(roll).first {
                        StockList(session: s, defaultFor: roll)
                            .environment(\.opticalLightTable, lightTable)
                    }
                }
                if !exceptions.isEmpty {
                    Button {
                        showingOverrides = true
                    } label: {
                        Text("\(exceptions.count) override\(exceptions.count == 1 ? "" : "s")")
                            .font(layout.compact ? .caption : .subheadline)
                            .foregroundStyle(p.coral)
                            .padding(.horizontal, layout.compact ? 8 : 10).frame(minHeight: 34)
                            .background(p.coral.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.coral.opacity(0.35), lineWidth: 0.75))
                    }
                    .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                batchActionMenu(layout, inDock: false)
                if let resume, let offset = roll.frames.firstIndex(of: resume.id) {
                    Button { library.open(resume) } label: {
                        HStack(spacing: 6) {
                            Text("Resume " + padded(offset + 1))
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.invInk)
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(p.invBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("resume")
                }
            } else {
                Text("\(items.count) photographs").font(.subheadline.monospaced()).foregroundStyle(p.inkSecondary)
                Spacer()
                batchActionMenu(layout, inDock: false)
                newRoll(p)
            }
        }
        .overlay {
            if !selecting && !layout.compact {
                HStack(spacing: 4) {
                    Button { density -= 1 } label: {
                        Image(systemName: "minus").foregroundStyle(p.ink).frame(width: 44, height: 44)
                    }
                    .disabled(density <= 0).opacity(density <= 0 ? 0.35 : 1)
                    .accessibilityLabel("Smaller frames")
                    ForEach(0..<3) { i in
                        Rectangle().fill(i <= density ? p.ink : p.lineStrong).frame(width: 18, height: 2.5)
                    }
                    Button { density += 1 } label: {
                        Image(systemName: "plus").foregroundStyle(p.ink).frame(width: 44, height: 44)
                    }
                    .disabled(density >= 2).opacity(density >= 2 ? 0.35 : 1)
                    .accessibilityLabel("Larger frames")
                }
            }
        }
        .font(.system(size: layout.compact ? 13 : 15, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.72).padding(.bottom, 6).frame(height: 76)
    }

    @ViewBuilder private func batchActionMenu(_ layout: Layout, inDock: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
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
                Text(layout.compact || inDock ? "Sync" : "Batch Sync")
            }
            .font(.system(size: inDock ? 11.5 : 13.5, weight: .medium))
            .foregroundStyle(inDock ? .white : p.ink)
            .padding(.horizontal, inDock ? 10 : (layout.compact ? 10 : 12))
            .frame(height: inDock ? 34 : 38)
            .background(inDock ? Color.white.opacity(0.08) : p.surface,
                        in: RoundedRectangle(cornerRadius: inDock ? 17 : 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: inDock ? 17 : 7, style: .continuous)
                .strokeBorder(inDock ? Color.white.opacity(0.14) : p.line, lineWidth: 0.75))
        }
        .accessibilityIdentifier("batch-sync-menu")
    }
}

private struct RollCover: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.opticalLightTable) private var lightTable
    let roll: FilmRoll
    let height: CGFloat

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let cover = roll.frames.prefix(3).compactMap { library.byID[$0] }
        let stock = Catalog.shared.stocks[roll.stockIndex]
        let meta = ArchivalRebateBadge.parseMetadata(stockID: stock.id, family: stock.family)
        let picks = roll.frames.filter { library.index.picks.contains($0) }.count

        VStack(spacing: 0) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if let s = cover.first {
                        ContactImage(session: s, fill: true).id(s.id)
                            .frame(width: cover.count == 1 ? geo.size.width : (geo.size.width - 2) * 0.64)
                    }
                    if cover.count > 1 {
                        VStack(spacing: 2) {
                            ForEach(cover.dropFirst()) { s in ContactImage(session: s, fill: true) }
                        }
                    }
                }
                .background(p.photoWell)
            }
            .frame(height: height)
            .clipped()

            OpticalHairline()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(roll.name)
                        .font(.system(size: 16.5, weight: .medium))
                        .tracking(-0.3)
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                    Text("\(roll.created.formatted(date: .abbreviated, time: .omitted).uppercased()) · \(roll.frames.count) \(roll.frames.count == 1 ? "FRAME" : "FRAMES")\(picks > 0 ? " · \(picks) \(picks == 1 ? "PICK" : "PICKS")" : "")")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(p.inkSecondary)
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    StockRule(diverged: true).frame(height: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(roll.stockName.uppercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .tracking(0.6)
                            .foregroundStyle(p.ink)
                        Text("\(meta.chem) · \(meta.bal)")
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(p.inkSecondary)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .lineLimit(1).minimumScaleFactor(0.78)
        }
        .background(p.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(p.line, lineWidth: 0.85))
        .contentShape(Rectangle())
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
        HStack(spacing: 6) {
            if let number {
                Text(frameCode(number))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.92))
            }
            if showTitle {
                Text(session.frame.name)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)
            } else if override {
                Text(session.filmName)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .foregroundStyle(FilmIdentity.signal)
            } else if session.edit.offset(.exposure) != 0 {
                Text(Control.exposure.label(session.edit.offset(.exposure), unit: true))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.68))
            }
            if override && showTitle {
                Text(session.filmName)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FilmIdentity.signal)
                    .lineLimit(1)
            }
            if session.edit.activeScan != nil {
                Text(bypassed ? "BYPASS" : "FINISH")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(bypassed ? Color.white.opacity(0.55) : FilmIdentity.signal)
            }
        }
    }
}

struct PickButton: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.opticalLightTable) private var lightTable
    let session: Session
    var small = false
    var darkSurface = false

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let picked = library.index.picks.contains(session.id)
        let inactiveColor: Color = darkSurface ? (small ? Color.white.opacity(0.55) : .white) : (small ? p.inkSecondary : p.ink)
        Button { library.toggle(session) } label: {
            Image(systemName: picked ? "flag.fill" : "flag")
                .foregroundStyle(picked ? p.coral : inactiveColor)
                .font(.system(size: small ? 13.5 : 17.5))
                .frame(width: 42, height: small ? 32 : 44, alignment: small ? .trailing : .center)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(picked ? "Unpick frame" : "Pick frame")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
