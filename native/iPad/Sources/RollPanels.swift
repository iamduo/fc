import SwiftUI

struct GroupRequest: Identifiable {
    let id = UUID()
    var photos: [Session] = []
    var rename: FilmRoll?
}

private var panelSurface: Color { FilmIdentity.panel }

private func orderedStocks() -> [Stock] {
    let stocks = Catalog.shared.stocks
    let nonNeutral = stocks.filter { $0.id != "neutral" }.sorted { a, b in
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
    return nonNeutral + stocks.filter { $0.id == "neutral" }
}

private struct RollNameField: View {
    @Binding var text: String
    var placeholder = "Roll name"
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Color.silver.opacity(0.6)))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .tint(.marker)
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
                        .foregroundStyle(Color.silver.opacity(0.75))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear name")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(focused.wrappedValue ? Color.marker : Color.rule, lineWidth: focused.wrappedValue ? 1.5 : 0.75)
        )
    }
}

private struct RollStripPreview: View {
    let sessions: [Session]
    var height: CGFloat = 46

    var body: some View {
        HStack(spacing: 2) {
            ForEach(sessions.prefix(3)) { s in
                ContactImage(session: s, fill: true)
                    .frame(width: height * 1.15, height: height)
                    .clipped()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.rule, lineWidth: 0.5))
    }
}

struct RenameRollPanel: View {
    let roll: FilmRoll
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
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
        let members = library.members(roll)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if !members.isEmpty {
                    RollStripPreview(sessions: members, height: 42)
                } else {
                    StockRule(diverged: false).frame(height: 38)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Rename roll")
                        .font(.system(size: 18, weight: .semibold)).tracking(-0.3)
                    Text("\(roll.frames.count) \(roll.frames.count == 1 ? "frame" : "frames")  ·  \(roll.stockName)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color.silver)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                RollNameField(text: $name, focused: $focused, onSubmit: commit)
                if clean.isEmpty {
                    Text("Enter a name for this roll.")
                        .font(.caption).foregroundStyle(Color.marker)
                }
            }
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Text("Cancel")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.silver)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                Button(action: commit) {
                    Text("Save")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canSave ? .black : Color.silver.opacity(0.6))
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(canSave ? Color.marker : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(!canSave)
            }
        }
        .padding(20)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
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
        Group {
            if let roll = request.rename {
                RenameRollPanel(roll: roll)
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if choosing {
                addToRollBody
            } else {
                newRollBody
            }
        }
        .background(panelSurface.ignoresSafeArea())
        .presentationBackground(panelSurface)
        .presentationDragIndicator(.visible)
        .presentationDetents(detents)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .tint(.marker)
        .preferredColorScheme(.dark)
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
        if request.rename != nil { return [.height(244)] }
        if choosing { return library.rolls.count <= 3 ? [.medium] : [.medium, .large] }
        if !request.photos.isEmpty || library.singles.isEmpty { return [.medium, .large] }
        return [.large]
    }

    private var addToRollBody: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                StockRule(diverged: false).frame(height: 42)
                PanelHeading(title: "Add to roll",
                             caption: "\(request.photos.count) \(request.photos.count == 1 ? "photograph" : "photographs") · Keeps film and edits")
                Button { dismiss() } label: {
                    Text("Cancel").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.silver)
                        .frame(minHeight: 44).padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            Rectangle().fill(Color.rule).frame(height: 0.5)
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
                                    Text(roll.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                    Text("\(roll.stockName)  ·  \(roll.frames.count) \(roll.frames.count == 1 ? "frame" : "frames")")
                                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.silver)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.silver)
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.5))
                            .contentShape(Rectangle())
                        }
                    }
                    Button {
                        creating = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { nameFocused = true }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").foregroundStyle(Color.marker)
                            Text("Create a new roll").font(.system(size: 16, weight: .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 14).frame(height: 52)
                        .background(Color.marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.35), lineWidth: 0.75))
                        .contentShape(Rectangle())
                    }
                }
                .padding(24)
            }
        }
    }

    private var newRollBody: some View {
        let stocks = orderedStocks()
        let singles = library.singles
        let allSelected = !singles.isEmpty && selected.count == singles.count
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: sizeClass == .compact ? 3 : 4)

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if !request.photos.isEmpty && !library.rolls.isEmpty {
                    Button { creating = false } label: {
                        Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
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
            Rectangle().fill(Color.rule).frame(height: 0.5)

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
                                    .foregroundStyle(Color.silver)
                            }
                        }
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(stocks) { stock in
                                    let active = stock.id == stockID
                                    Button { stockID = stock.id } label: {
                                        HStack(spacing: 8) {
                                            Capsule()
                                                .fill(active ? Color.marker : Color.white.opacity(0.22))
                                                .frame(width: 2.5, height: 18)
                                            Text(stock.name)
                                                .font(.system(size: 14, weight: active ? .semibold : .regular))
                                                .foregroundStyle(active ? .white : Color.silver)
                                        }
                                        .padding(.horizontal, 12).frame(height: 40)
                                        .background(active ? Color.white.opacity(0.11) : Color.white.opacity(0.04),
                                                    in: RoundedRectangle(cornerRadius: 7))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 7)
                                                .strokeBorder(active ? Color.marker : Color.rule, lineWidth: active ? 1.25 : 0.5)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        Text("New imports inherit this stock. Existing singles keep their current look.")
                            .font(.caption).foregroundStyle(Color.silver)
                    }

                    if request.photos.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionCaption("Import into roll")
                            HStack(spacing: 10) {
                                sourceButton("Photos", symbol: "photo") { startImport(.photos) }
                                sourceButton("Files", symbol: "folder") { startImport(.files) }
                            }
                        }

                        if !singles.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .firstTextBaseline) {
                                    SectionCaption("Or choose singles")
                                    Text(selected.isEmpty ? "\(singles.count)" : "\(selected.count) of \(singles.count)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(selected.isEmpty ? Color.silver : Color.marker)
                                    Spacer()
                                    Button(allSelected ? "Clear" : "Select all") {
                                        selected = allSelected ? [] : Set(singles.map(\.id))
                                    }
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Color.marker)
                                    .frame(minHeight: 34)
                                }
                                LazyVGrid(columns: columns, spacing: 10) {
                                    ForEach(singles) { s in
                                        let picked = selected.contains(s.id)
                                        Button {
                                            if !selected.insert(s.id).inserted { selected.remove(s.id) }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 5) {
                                                Color.surround
                                                    .aspectRatio(1.48, contentMode: .fit)
                                                    .overlay { ContactImage(session: s, fill: true) }
                                                    .clipped()
                                                    .overlay {
                                                        if picked {
                                                            Color.black.opacity(0.18)
                                                            Rectangle().strokeBorder(Color.marker, lineWidth: 2.5)
                                                        } else {
                                                            Rectangle().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                                                        }
                                                    }
                                                    .overlay(alignment: .topTrailing) {
                                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                                            .font(.system(size: 19, weight: .medium))
                                                            .foregroundStyle(picked ? Color.marker : .white.opacity(0.85))
                                                            .shadow(color: .black.opacity(0.65), radius: 3)
                                                            .padding(7)
                                                    }
                                                Text(s.frame.name)
                                                    .font(.caption)
                                                    .foregroundStyle(picked ? .white : Color.silver)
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
                                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.rule, lineWidth: 0.5))
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                }
                .padding(24)
            }

            Rectangle().fill(Color.rule).frame(height: 0.5)
            HStack(spacing: 12) {
                Button { dismiss() } label: {
                    Text("Cancel")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.silver)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                Spacer()
                let chosenCount = request.photos.isEmpty ? selected.count : request.photos.count
                if chosenCount > 0 {
                    Text("\(chosenCount) \(chosenCount == 1 ? "frame" : "frames")")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Color.silver)
                }
                Button(action: createRoll) {
                    Text("Create")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(canCreate ? .black : Color.silver.opacity(0.55))
                        .padding(.horizontal, 26).frame(height: 44)
                        .background(canCreate ? Color.marker : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(!canCreate)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }

    private func sourceButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Color.marker)
                Text(title).font(.system(size: 15, weight: .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
    }
}

struct Overrides: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let roll: FilmRoll

    private var currentRoll: FilmRoll {
        library.rolls.first { $0.id == roll.id } ?? roll
    }

    var body: some View {
        let activeRoll = currentRoll
        let list = library.members(activeRoll).filter { !activeRoll.follows($0) }
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                StockRule(diverged: true).frame(height: 42)
                PanelHeading(title: "Individual stocks",
                             caption: "Roll default: \(activeRoll.stockName)")
                Button { dismiss() } label: {
                    Text("Done").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.silver)
                        .frame(minHeight: 44).padding(.horizontal, 6)
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            Rectangle().fill(Color.rule).frame(height: 0.5)
            if list.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").font(.title).foregroundStyle(Color.marker)
                    Text("All frames follow \(activeRoll.stockName).")
                        .foregroundStyle(Color.silver)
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
                            .foregroundStyle(Color.marker)
                            .padding(.horizontal, 14).frame(height: 46)
                            .background(Color.marker.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.35), lineWidth: 0.75))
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
                                            FrameLabel(session: s, number: index, roll: activeRoll)
                                            Text(s.frame.name)
                                                .font(.caption).foregroundStyle(Color.silver).lineLimit(1)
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
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12).frame(height: 36)
                                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.5))
                                }
                                .accessibilityLabel("Follow roll for \(s.frame.name)")
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.5))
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
        .background(panelSurface.ignoresSafeArea())
        .presentationBackground(panelSurface)
        .presentationDragIndicator(.visible)
        .presentationDetents([.medium, .large])
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .tint(.marker)
        .preferredColorScheme(.dark)
        .onChange(of: list.isEmpty) { _, empty in if empty { dismiss() } }
    }
}

struct FrameTray: View {
    @Environment(PhotoLibrary.self) private var library
    let roll: FilmRoll
    let session: Session
    let close: () -> Void

    @ViewBuilder private func trayStack<Content: View>(vertical: Bool, @ViewBuilder content: () -> Content) -> some View {
        if vertical { LazyVStack(spacing: 12, content: content) }
        else { LazyHStack(spacing: 7, content: content) }
    }

    var body: some View {
        GeometryReader { geo in
            let margin: CGFloat = geo.size.width < 600 ? 14 : 24
            let vertical = geo.size.height > geo.size.width
            let h = vertical ? (geo.size.width - 2 * margin) * 0.60 : max(48, min(132, geo.size.height - 83))
            VStack(spacing: 0) {
                HStack {
                    Button { library.browse(roll) } label: {
                        Label(roll.name, systemImage: "square.grid.2x2")
                            .lineLimit(1).frame(minHeight: 44)
                    }.accessibilityLabel("Contact sheet")
                    Spacer()
                    Button(action: close) {
                        HStack { Text("Back to controls"); Image(systemName: "chevron.down").font(.caption) }
                            .frame(minHeight: 44)
                    }.foregroundStyle(Color.marker)
                }.padding(.horizontal, margin)
                ScrollViewReader { reader in
                    ScrollView(vertical ? .vertical : .horizontal) {
                        trayStack(vertical: vertical) {
                            ForEach(Array(roll.frames.enumerated()), id: \.element) { i, id in
                                if let s = library.byID[id] {
                                    Button {
                                        close()
                                        library.open(s)
                                    } label: {
                                        VStack(spacing: 5) {
                                            ContactImage(session: s, fill: true).frame(height: h)
                                                .overlay {
                                                    if id == session.id { ProofOutline() }
                                                }
                                            HStack(spacing: 4) {
                                                FrameLabel(session: s, number: i, roll: roll)
                                                Spacer(minLength: 0)
                                                if library.index.picks.contains(id) {
                                                    Image(systemName: "flag.fill").font(.caption).foregroundStyle(Color.marker)
                                                }
                                            }
                                        }.frame(width: vertical ? geo.size.width - 2 * margin : max(104, h * 1.5)).contentShape(Rectangle())
                                    }
                                    .accessibilityLabel("Frame \(i + 1)")
                                    .accessibilityAddTraits(id == session.id ? .isSelected : [])
                                    .id(id)
                                }
                            }
                        }.padding(.horizontal, margin)
                    }.scrollIndicators(.hidden)
                        .onAppear { reader.scrollTo(session.id, anchor: .center) }
                }
            }
        }
    }
}
