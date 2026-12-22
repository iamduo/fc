import SwiftUI

private func padded(_ value: Int) -> String { String(format: "%02d", value) }

struct LibraryBrowser: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(Intake.self) private var intake
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var grouping: GroupRequest?
    @State private var renaming: FilmRoll?
    @State private var renamingHeader = false
    @State private var showingStocks = false
    @State private var showingOverrides = false
    @State private var confirmingSplit = false
    @State private var removing: Session?
    @AppStorage("contactSheetDensity") private var density = 1
    private var home: Bool { library.sheet == nil && library.tab == .library }
    private var rows: [Session] {
        if let roll = library.sheet { return library.members(roll) }
        return library.sessions
    }
    private var filtered: Bool { library.sheet == nil ? library.tab == .picks : library.onlyPicks }
    private var items: [Session] { filtered ? rows.filter { library.index.picks.contains($0.id) } : rows }
    private var chosen: [Session] { items.filter { selection.contains($0.id) } }

    var body: some View {
        GeometryReader { geo in
            let layout = Layout(size: geo.size)
            let margin: CGFloat = layout.compact ? 14 : (layout.stacked ? 21 : 28)
            let width = geo.size.width - 2 * margin
            let height = geo.size.height - (layout.compact ? 206 : 150)
            VStack(spacing: 0) {
                header(layout).padding(.horizontal, margin)
                Divider()
                if library.sessions.isEmpty {
                    emptyLibrary
                } else if home {
                    collections(width: width, stacked: layout.stacked)
                } else if items.isEmpty {
                    ContentUnavailableView("No picks yet", systemImage: "flag",
                                           description: Text("Tap the flag on a photograph to pick it."))
                } else {
                    grid(width: width, height: height, layout: layout)
                }
                if !home && !library.sessions.isEmpty {
                    Divider()
                    footer(layout).padding(.horizontal, margin)
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .statusBarHidden(true)
        .background(Color.surround).ignoresSafeArea(.container, edges: [.top, .bottom])
        .foregroundStyle(Color.white).buttonStyle(.plain)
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

    private var emptyLibrary: some View {
        VStack(spacing: 18) {
            HStack { Mark(); Text("Film Computer").font(.title2.weight(.semibold)) }
            Text("Open a photograph or select several to start a roll.")
                .foregroundStyle(Color.silver).multilineTextAlignment(.center)
            ImportSources()
        }.frame(maxWidth: 380).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func done() { selecting = false; selection = [] }
    private func header(_ layout: Layout) -> some View {
        @Bindable var intake = intake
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
                        Divider().frame(height: 22)
                        Button { renamingHeader = true } label: {
                            HStack(spacing: 6) {
                                Text(roll.name).font(.system(size: layout.stacked ? 18 : 20, weight: .semibold))
                                    .lineLimit(1)
                                Image(systemName: "pencil").font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.silver.opacity(0.75))
                            }
                            .frame(maxWidth: layout.stacked ? 140 : 265, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }.accessibilityLabel("Rename roll").accessibilityValue(roll.name)
                        .popover(isPresented: $renamingHeader) {
                            ToolPanel(width: 348) { RenameRollPanel(roll: roll) }
                        }
                    } else {
                        Mark()
                        if layout.width > 950 || layout.compact && layout.width > 420 {
                            Text("Film Computer").font(.system(size: 21, weight: .semibold)).tracking(-0.65)
                        }
                        InsideFilmButton(stockID: "negative")
                    }
                    Spacer(minLength: 0)
                    if !library.sessions.isEmpty {
                        Button(selecting ? "Done" : "Select") {
                            if selecting { done() }
                            else {
                                if home { library.tab = .all }
                                selecting = true
                            }
                        }.frame(minHeight: 44).foregroundStyle(selecting ? Color.marker : .white)
                        if !selecting { Divider().frame(height: 22) }
                    }
                    if !selecting {
                        Button {
                            intake.recipe = nil
                            intake.newName = nil
                            intake.newStockID = nil
                            intake.showChoices = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus").foregroundStyle(Color.marker)
                                Text(library.sheet == nil ? "Import" : "Add")
                            }.frame(minHeight: 44)
                        }
                        .popover(isPresented: $intake.showChoices) { ImportOptions() }
                    }
                }.font(.system(size: 16, weight: .medium))
                if !layout.compact { tabs }
            }.frame(height: layout.compact ? 54 : 67)
            if layout.compact { tabs }
        }
    }

    private var tabs: some View {
        HStack(spacing: 12) {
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
                Text(label).font(.system(size: 16, weight: selected ? .semibold : .regular))
                if let count { Text(padded(count)).font(.caption.monospaced()).foregroundStyle(Color.silver) }
            }
            .foregroundStyle(selected ? .white : Color.silver)
            .padding(.horizontal, 8).frame(height: 48).contentShape(Rectangle())
            .overlay(alignment: .bottom) { if selected { Rectangle().fill(Color.marker).frame(height: 2.5) } }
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
                                Button { library.open(s) } label: {
                                    VStack(spacing: 10) {
                                        ContactImage(session: s, fill: true)
                                            .frame(height: width / CGFloat(count) * 0.59)
                                            .overlay(alignment: .bottomTrailing) {
                                                if library.index.picks.contains(s.id) {
                                                    Image(systemName: "flag.fill").padding(12).shadow(radius: 3)
                                                }
                                            }
                                        HStack {
                                            Text(s.frame.name).font(.system(size: 16, weight: .medium))
                                            Spacer(minLength: 0)
                                            if width > 900 { Text(s.filmName).font(.caption.monospaced()).foregroundStyle(Color.silver) }
                                        }.lineLimit(1)
                                    }.contentShape(Rectangle())
                                }
                                .accessibilityLabel(s.frame.name)
                                .accessibilityIdentifier("single-" + s.id)
                                .contextMenu { actions(s) }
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

    @ViewBuilder private func actions(_ s: Session) -> some View {
        Text("\(s.frame.width) × \(s.frame.height) · \(s.frame.raw ? "RAW" : "SDR")")
        Button(library.index.picks.contains(s.id) ? "Unpick" : "Pick") { library.toggle(s) }
        if let roll = library.owner(s) {
            if !roll.follows(s) {
                Button("Use roll stock (\(roll.stockName))") { library.relink([s], to: roll) }
                if s.edit.virtual == nil && s.edit.index != roll.stockIndex {
                    Button("Make \(s.stock.name) roll default") {
                        library.makeRollDefault(s.edit.index, for: roll, including: s)
                    }
                }
            }
            Button("Move to Singles") { library.separate([s.id]); done() }
        } else {
            Button("Add to roll") { grouping = GroupRequest(photos: [s]) }
        }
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
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { i, s in
                        let roll = library.owner(s)
                        let number = library.sheet != nil && !filtered ? i : roll?.frames.firstIndex(of: s.id)
                        VStack(spacing: 0) {
                            Button {
                                if selecting {
                                    if !selection.insert(s.id).inserted { selection.remove(s.id) }
                                } else { library.open(s) }
                            } label: {
                                ContactImage(session: s)
                                    .frame(height: h)
                                    .overlay { if selection.contains(s.id) { Rectangle().strokeBorder(Color.marker, lineWidth: 2.5) } }
                                    .overlay(alignment: .topTrailing) {
                                        if selecting {
                                            Image(systemName: selection.contains(s.id) ? "checkmark.circle.fill" : "circle")
                                                .font(.title2).foregroundStyle(selection.contains(s.id) ? Color.marker : .white)
                                                .shadow(radius: 4).padding(10)
                                        }
                                    }.contentShape(Rectangle())
                            }
                            .accessibilityLabel(s.frame.name)
                            .accessibilityIdentifier("frame-\(i)")
                            .accessibilityAddTraits(selection.contains(s.id) ? .isSelected : [])
                            .contextMenu { actions(s) }
                            HStack(spacing: 8) {
                                FrameLabel(session: s, number: number, roll: roll, showTitle: library.sheet == nil)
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
        HStack(spacing: layout.compact ? 8 : 16) {
            if selecting {
                Button(selection.count == items.count ? "Clear" : "Select all") {
                    selection = selection.count == items.count ? [] : Set(items.map(\.id))
                }.frame(minHeight: 44)
                Text("\(selection.count)").monospacedDigit().foregroundStyle(Color.silver)
                Spacer(minLength: 0)
                Group {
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
                        Rectangle().fill(Color.marker).frame(width: 3, height: 44)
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
                if let resume, let offset = roll.frames.firstIndex(of: resume.id) {
                    Button { library.open(resume) } label: {
                        HStack { Text("Resume " + padded(offset + 1)); Image(systemName: "arrow.right") }
                            .frame(minHeight: 44)
                    }.accessibilityIdentifier("resume")
                }
            } else {
                Text("\(items.count) photographs").font(.subheadline.monospaced()).foregroundStyle(Color.silver)
                Spacer()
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
                Rectangle().fill(Color.marker).frame(width: 3, height: 16)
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
    var body: some View {
        let override = roll?.follows(session) == false
        HStack(spacing: 8) {
            if let number { Text(padded(number + 1)).font(.caption.monospaced()) }
            if showTitle { Text(roll?.name ?? session.frame.name).lineLimit(1) }
            else if override { Text(session.filmName).lineLimit(1).foregroundStyle(Color.marker) }
            else if session.edit.offset(.exposure) != 0 {
                Text(Control.exposure.label(session.edit.offset(.exposure), unit: true))
            }
        }.font(.caption).foregroundStyle(Color.silver)
    }
}

struct PickButton: View {
    @Environment(PhotoLibrary.self) private var library
    let session: Session
    var small = false

    var body: some View {
        let picked = library.index.picks.contains(session.id)
        Button { library.toggle(session) } label: {
            Image(systemName: picked ? "flag.fill" : "flag")
                .foregroundStyle(picked ? Color.marker : small ? .silver : .white)
                .font(.system(size: small ? 14 : 18))
                .frame(width: 44, height: small ? 32 : 44, alignment: small ? .trailing : .center)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(picked ? "Unpick frame" : "Pick frame")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
