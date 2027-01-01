import SwiftUI

struct GroupRequest: Identifiable {
    let id = UUID()
    var photos: [Session] = []
    var rename: FilmRoll?
}

private func orderedStocks() -> [Stock] {
    let stocks = Catalog.shared.stocks.filter { $0.id != "neutral" }
    let nonNatural = stocks.filter { $0.id != "natural" }.sorted { a, b in
        let rank: (Stock) -> Int = { s in
            if let cat = s.underReviewCategory {
                switch cat {
                case .colorNegative: return 4
                case .cinema: return 5
                case .reversal: return 6
                }
            }
            if s.paper { return 0 }
            if s.slide { return 1 }
            if s.instant { return 2 }
            return 3
        }
        let ra = rank(a), rb = rank(b)
        return ra != rb ? ra < rb : (stocks.firstIndex { $0.id == a.id } ?? 0) < (stocks.firstIndex { $0.id == b.id } ?? 0)
    }
    return nonNatural + stocks.filter { $0.id == "natural" }
}

private struct RollNameField: View {
    @Binding var text: String
    var placeholder = "Roll name"
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 10) {
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(p.inkTertiary))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(p.ink)
                .tint(p.coral)
                .focused(focused)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .autocorrectionDisabled(false)
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier("roll-name")
            if !text.isEmpty {
                Button {
                    text = ""
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear name")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(focused.wrappedValue ? p.coral : p.line, lineWidth: focused.wrappedValue ? 1.4 : 0.8)
        )
    }
}

private struct RollStripPreview: View {
    let sessions: [Session]
    var height: CGFloat = 46
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 2) {
            ForEach(sessions.prefix(3)) { s in
                ContactImage(session: s, fill: true)
                    .frame(width: height * 1.15, height: height)
                    .clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.6))
    }
}

struct RenameRollPanel: View {
    let roll: FilmRoll
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    @State private var name = ""
    @FocusState private var focused: Bool

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !clean.isEmpty && clean != roll.name }

    private func commit() {
        guard canSave else { return }
        library.rename(roll, to: clean)
        dismiss()
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let members = library.members(roll)
        VStack(alignment: .leading, spacing: 16) {
            OpticalSectionHeader(title: "ROLL METADATA", detail: roll.stockName.uppercased())
            HStack(spacing: 12) {
                if !members.isEmpty {
                    RollStripPreview(sessions: members, height: 42)
                } else {
                    StockRule(diverged: false).frame(height: 38)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Rename roll")
                        .font(.system(size: 18, weight: .semibold)).tracking(-0.3)
                        .foregroundStyle(p.ink)
                    Text("\(roll.frames.count) \(roll.frames.count == 1 ? "frame" : "frames")  ·  \(roll.stockName)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                RollNameField(text: $name, focused: $focused, onSubmit: commit)
                if clean.isEmpty {
                    Text("Enter a name for this roll.")
                        .font(.caption).foregroundStyle(p.coral)
                }
            }
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                }
                Button(action: commit) {
                    Text("Save")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canSave ? p.invInk : p.inkTertiary)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(canSave ? p.invBg : p.elevated,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .disabled(!canSave)
            }
        }
        .padding(20)
        .buttonStyle(.plain)
        .foregroundStyle(p.ink)
        .onAppear {
            name = roll.name
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focused = true }
        }
    }
}

struct GroupPanel: View {
    let request: GroupRequest
    @Environment(PhotoLibrary.self) private var library
    @Environment(Intake.self) private var intake
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.opticalLightTable) private var lightTable
    @State private var selected = Set<String>()
    @State private var name = ""
    @State private var stockID = "negative"
    @State private var creating = false
    @FocusState private var nameFocused: Bool

    private var choosing: Bool { request.rename == nil && !request.photos.isEmpty && !creating }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCreate: Bool {
        !clean.isEmpty && (!request.photos.isEmpty || !selected.isEmpty)
    }

    private func startImport(_ source: Intake.Source) {
        intake.newName = clean.isEmpty ? library.nextName : clean
        intake.newStockID = stockID
        intake.pendingSource = source
        intake.pendingImport = true
        intake.recipe = nil
        dismiss()
    }

    private func createRoll() {
        guard canCreate else { return }
        let items = request.photos.isEmpty
            ? library.singles.filter { selected.contains($0.id) }
            : request.photos
        library.group(items, name: clean, stockID: stockID)
        dismiss()
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        Group {
            if let roll = request.rename {
                RenameRollPanel(roll: roll)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if choosing {
                addToRollBody(p)
            } else {
                newRollBody(p)
            }
        }
        .background(p.rail.ignoresSafeArea())
        .presentationBackground(p.rail)
        .presentationDragIndicator(.visible)
        .presentationDetents(detents)
        .buttonStyle(.plain)
        .foregroundStyle(p.ink)
        .tint(p.coral)
        .preferredColorScheme(lightTable ? .light : .dark)
        .onAppear {
            name = request.rename?.name ?? library.nextName
            stockID = request.photos.first?.stock.id
                ?? library.singles.first?.stock.id
                ?? Catalog.shared.stocks.first?.id
                ?? "negative"
            if request.rename == nil && !choosing && (!request.photos.isEmpty || library.singles.isEmpty) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { nameFocused = true }
            }
        }
    }

    private var detents: Set<PresentationDetent> {
        if request.rename != nil { return [.height(264)] }
        if choosing { return library.rolls.count <= 3 ? [.medium] : [.medium, .large] }
        if !request.photos.isEmpty || library.singles.isEmpty { return [.medium, .large] }
        return [.large]
    }

    private func addToRollBody(_ p: OpticalPalette) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                StockRule(diverged: false).frame(height: 42)
                PanelHeading(title: "Add to roll",
                             caption: "\(request.photos.count) \(request.photos.count == 1 ? "photograph" : "photographs") · Keeps film and edits")
                Button { dismiss() } label: {
                    Text("Cancel").font(.system(size: 16, weight: .medium)).foregroundStyle(p.inkSecondary)
                        .frame(minHeight: 44).padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            OpticalHairline()
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(library.rolls) { roll in
                        Button {
                            library.group(request.photos, into: roll)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                let members = library.members(roll)
                                if let first = members.first {
                                    ContactImage(session: first, fill: true)
                                        .frame(width: 78, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(roll.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(p.ink).lineLimit(1)
                                    Text("\(roll.stockName)  ·  \(roll.frames.count) \(roll.frames.count == 1 ? "frame" : "frames")")
                                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(p.inkSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(p.inkSecondary)
                            }
                            .padding(10)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                            .contentShape(Rectangle())
                        }
                    }
                    Button {
                        creating = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { nameFocused = true }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").foregroundStyle(p.coral)
                            Text("Create a new roll").font(.system(size: 16, weight: .medium)).foregroundStyle(p.ink)
                            Spacer()
                        }
                        .padding(.horizontal, 14).frame(height: 52)
                        .background(p.coral.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.coral.opacity(0.35), lineWidth: 0.75))
                        .contentShape(Rectangle())
                    }
                }
                .padding(24)
            }
        }
    }

    private func newRollBody(_ p: OpticalPalette) -> some View {
        let stocks = orderedStocks()
        let singles = library.singles
        let allSelected = !singles.isEmpty && selected.count == singles.count
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: sizeClass == .compact ? 3 : 4)

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if !request.photos.isEmpty && !library.rolls.isEmpty {
                    Button { creating = false } label: {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .frame(width: 36, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Back to rolls")
                }
                StockRule(diverged: false).frame(height: 42)
                PanelHeading(title: "New roll",
                             caption: request.photos.isEmpty
                                ? "Name the roll, choose a default stock, and add frames."
                                : "\(request.photos.count) \(request.photos.count == 1 ? "photograph" : "photographs") ready to group.")
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            OpticalHairline()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionCaption("Name")
                        RollNameField(text: $name, focused: $nameFocused, onSubmit: createRoll)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            SectionCaption("Roll stock")
                            Spacer()
                            if let chosen = stocks.first(where: { $0.id == stockID }) {
                                Text(chosen.underReviewCategory.map { "\($0.title) · Under review" } ?? chosen.family)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(p.inkSecondary)
                            }
                        }
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(stocks) { stock in
                                    let active = stock.id == stockID
                                    let meta = ArchivalRebateBadge.parseMetadata(stockID: stock.id, stockName: stock.name, family: stock.family)
                                    Button { stockID = stock.id } label: {
                                        HStack(spacing: 8) {
                                            OpticalCompactRebateBadge(chemistry: meta.chem, speed: meta.speed, active: active)
                                            Text(stock.name)
                                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                                .foregroundStyle(active ? p.ink : p.inkSecondary)
                                        }
                                        .padding(.leading, 6).padding(.trailing, 12).frame(height: 42)
                                        .background(active ? p.elevated : p.surface,
                                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(active ? p.signal : p.line, lineWidth: active ? 1.15 : 0.7)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        Text("New imports inherit this stock. Existing singles keep their current look.")
                            .font(.caption).foregroundStyle(p.inkSecondary)
                    }

                    if request.photos.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionCaption("Import into roll")
                            HStack(spacing: 10) {
                                sourceButton("Photos", symbol: "photo", palette: p) { startImport(.photos) }
                                sourceButton("Files", symbol: "folder", palette: p) { startImport(.files) }
                            }
                        }

                        if !singles.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .firstTextBaseline) {
                                    SectionCaption("Or choose singles")
                                    Text(selected.isEmpty ? "\(singles.count)" : "\(selected.count) of \(singles.count)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(selected.isEmpty ? p.inkSecondary : p.coral)
                                    Spacer()
                                    Button(allSelected ? "Clear" : "Select all") {
                                        selected = allSelected ? [] : Set(singles.map(\.id))
                                    }
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(p.coral)
                                    .frame(minHeight: 34)
                                }
                                LazyVGrid(columns: columns, spacing: 10) {
                                    ForEach(singles) { s in
                                        let picked = selected.contains(s.id)
                                        Button {
                                            if !selected.insert(s.id).inserted { selected.remove(s.id) }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 5) {
                                                p.photoWell
                                                    .aspectRatio(1.48, contentMode: .fit)
                                                    .overlay { ContactImage(session: s, fill: true) }
                                                    .clipped()
                                                    .overlay {
                                                        if picked {
                                                            Color.black.opacity(0.18)
                                                            Rectangle().strokeBorder(p.coral, lineWidth: 2.5)
                                                        } else {
                                                            Rectangle().strokeBorder(p.line, lineWidth: 0.6)
                                                        }
                                                    }
                                                    .overlay(alignment: .topTrailing) {
                                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                                            .font(.system(size: 19, weight: .medium))
                                                            .foregroundStyle(picked ? p.coral : .white.opacity(0.85))
                                                            .shadow(color: .black.opacity(0.65), radius: 3)
                                                            .padding(7)
                                                    }
                                                Text(s.frame.name)
                                                    .font(.caption)
                                                    .foregroundStyle(picked ? p.ink : p.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .accessibilityLabel(s.frame.name)
                                        .accessibilityIdentifier("choose-" + s.id)
                                        .accessibilityAddTraits(picked ? .isSelected : [])
                                    }
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionCaption("Included frames")
                            ScrollView(.horizontal) {
                                HStack(spacing: 8) {
                                    ForEach(request.photos) { s in
                                        ContactImage(session: s, fill: true)
                                            .frame(width: 96, height: 64)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.6))
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                }
                .padding(24)
            }

            OpticalHairline()
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Text("Cancel")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                }
                Spacer()
                let chosenCount = request.photos.isEmpty ? selected.count : request.photos.count
                if chosenCount > 0 {
                    Text("\(chosenCount) \(chosenCount == 1 ? "frame" : "frames")")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)
                }
                Button(action: createRoll) {
                    Text("Create")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(canCreate ? p.invInk : p.inkTertiary)
                        .padding(.horizontal, 26).frame(height: 44)
                        .background(canCreate ? p.invBg : p.elevated,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .disabled(!canCreate)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }

    private func sourceButton(_ title: String, symbol: String, palette p: OpticalPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(p.coral)
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(p.ink)
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
    }
}

struct Overrides: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    let roll: FilmRoll

    private var currentRoll: FilmRoll {
        library.rolls.first { $0.id == roll.id } ?? roll
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let activeRoll = currentRoll
        let list = library.members(activeRoll).filter { !activeRoll.follows($0) }
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                StockRule(diverged: true).frame(height: 42)
                PanelHeading(title: "Individual stocks",
                             caption: "Roll default: \(activeRoll.stockName)")
                Button { dismiss() } label: {
                    Text("Done").font(.system(size: 16, weight: .medium)).foregroundStyle(p.inkSecondary)
                        .frame(minHeight: 44).padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            OpticalHairline()
            if list.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").font(.title).foregroundStyle(p.coral)
                    Text("All frames follow \(activeRoll.stockName).")
                        .foregroundStyle(p.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        Button {
                            library.relink(list, to: activeRoll)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.counterclockwise")
                                Text("Apply \(activeRoll.stockName) to all \(list.count) \(list.count == 1 ? "override" : "overrides")")
                                    .font(.system(size: 15, weight: .semibold))
                                Spacer()
                            }
                            .foregroundStyle(p.coral)
                            .padding(.horizontal, 14).frame(height: 46)
                            .background(p.coral.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.coral.opacity(0.35), lineWidth: 0.75))
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("relink-all")
                        .padding(.bottom, 4)

                        ForEach(list) { s in
                            let index = activeRoll.frames.firstIndex(of: s.id)
                            HStack(spacing: 14) {
                                Button {
                                    dismiss()
                                    library.open(s)
                                } label: {
                                    HStack(spacing: 14) {
                                        ContactImage(session: s, fill: true)
                                            .frame(width: 82, height: 54)
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(index.map { String(format: "%02dA · %@", $0 + 1, s.filmName) } ?? s.filmName)
                                                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(p.coral)
                                            Text(s.frame.name)
                                                .font(.caption).foregroundStyle(p.inkSecondary).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                Button {
                                    library.relink([s], to: activeRoll)
                                } label: {
                                    Text("Follow roll")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(p.ink)
                                        .padding(.horizontal, 12).frame(height: 36)
                                        .background(p.elevated, in: RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.7))
                                }
                                .accessibilityLabel("Follow roll for \(s.frame.name)")
                            }
                            .padding(10)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.7))
                            .contextMenu {
                                Button("Use roll stock (\(activeRoll.stockName))") { library.relink([s], to: activeRoll) }
                                if s.edit.canBeRollStock && s.edit.index != activeRoll.stockIndex {
                                    Button("Make \(s.stock.name) roll default") {
                                        library.makeRollDefault(s.edit.index, for: activeRoll, including: s)
                                    }
                                }
                            }
                        }
                    }
                    .padding(24)
                }
            }
        }
        .background(p.rail.ignoresSafeArea())
        .presentationBackground(p.rail)
        .presentationDragIndicator(.visible)
        .presentationDetents([.medium, .large])
        .buttonStyle(.plain)
        .foregroundStyle(p.ink)
        .tint(p.coral)
        .preferredColorScheme(lightTable ? .light : .dark)
        .onChange(of: list.isEmpty) { _, empty in if empty { dismiss() } }
    }
}

// MARK: - 35mm Archival Perforated Roll Filmstrip Tray

struct FrameTray: View {
    @Environment(PhotoLibrary.self) private var library
    let roll: FilmRoll
    let session: Session
    let close: () -> Void

    var body: some View {
        GeometryReader { geo in
            let margin: CGFloat = geo.size.width < 600 ? 12 : 18
            let h = max(48, min(92, geo.size.height - 54))
            let sprocketCount = max(14, Int(geo.size.width / 22))
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    Button { library.browse(roll) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.grid.2x2").font(.system(size: 11.5))
                            Text(roll.name.uppercased())
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .tracking(0.9)
                                .lineLimit(1)
                        }
                        .foregroundStyle(Color.white.opacity(0.82))
                        .frame(minHeight: 30)
                    }.accessibilityLabel("Contact sheet")

                    Text("· \(roll.stockName.uppercased())")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .lineLimit(1)

                    Spacer()

                    Button(action: close) {
                        HStack(spacing: 4) {
                            Text("Back to controls")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            Image(systemName: "chevron.down").font(.system(size: 9.5))
                        }
                        .foregroundStyle(FilmIdentity.signal)
                        .frame(minHeight: 30)
                    }
                }
                .padding(.horizontal, margin)

                VStack(spacing: 4) {
                    sprocketRow(count: sprocketCount)
                    ScrollViewReader { reader in
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 6) {
                                ForEach(Array(roll.frames.enumerated()), id: \.element) { i, id in
                                    if let s = library.byID[id] {
                                        let active = id == session.id
                                        let picked = library.index.picks.contains(id)
                                        let override = !roll.follows(s)
                                        Button {
                                            close()
                                            library.open(s)
                                        } label: {
                                            ContactImage(session: s, fill: true)
                                                .frame(width: max(92, h * 1.48), height: h)
                                                .clipped()
                                                .overlay {
                                                    if active { ProofOutline() }
                                                    else { Rectangle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7) }
                                                }
                                                .overlay(alignment: .bottomLeading) {
                                                    HStack(spacing: 4) {
                                                        Text(String(format: "%02dA", i + 1))
                                                            .foregroundStyle(Color(red: 1.0, green: 0.812, blue: 0.478))
                                                        if override {
                                                            Text(s.filmName)
                                                                .foregroundStyle(FilmIdentity.signal)
                                                                .lineLimit(1)
                                                        }
                                                    }
                                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                                    .padding(.horizontal, 4.5).padding(.vertical, 1.5)
                                                    .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 2.5))
                                                    .padding(4)
                                                }
                                                .overlay(alignment: .topTrailing) {
                                                    if picked {
                                                        Image(systemName: "flag.fill")
                                                            .font(.system(size: 9))
                                                            .foregroundStyle(FilmIdentity.signal)
                                                            .shadow(color: .black, radius: 2)
                                                            .padding(5)
                                                    }
                                                }
                                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                                .contentShape(Rectangle())
                                        }
                                        .accessibilityLabel("Frame \(i + 1)")
                                        .accessibilityAddTraits(active ? .isSelected : [])
                                        .id(id)
                                    }
                                }
                            }
                            .padding(.horizontal, margin)
                        }
                        .onAppear { reader.scrollTo(session.id, anchor: .center) }
                    }
                    sprocketRow(count: sprocketCount)
                }
                .padding(.vertical, 4)
                .background(Color(red: 0.043, green: 0.043, blue: 0.055))
            }
        }
    }

    private func sprocketRow(count: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { _ in
                Spacer(minLength: 4)
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 8, height: 3.5)
                Spacer(minLength: 4)
            }
        }
        .padding(.horizontal, 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
