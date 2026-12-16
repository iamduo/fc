import SwiftUI

struct GroupRequest: Identifiable {
    let id = UUID()
    var photos: [Session] = []
    var rename: FilmRoll?
}

struct GroupPanel: View {
    let request: GroupRequest
    @Environment(PhotoLibrary.self) private var library
    @Environment(Intake.self) private var intake
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var name = ""
    @State private var creating = false
    private var choosing: Bool { !request.photos.isEmpty && !creating }
    private var title: String { request.rename != nil ? "Rename roll" : choosing ? "Add to roll" : "New roll" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if choosing {
                        Text("Each photograph keeps its film and adjustments.")
                            .font(.subheadline).foregroundStyle(Color.silver)
                        ForEach(library.rolls) { roll in
                            Button {
                                library.group(request.photos, into: roll)
                                dismiss()
                            } label: {
                                HStack {
                                    if let s = library.members(roll).first {
                                        ContactImage(session: s, fill: true).frame(width: 92, height: 62)
                                    }
                                    Text(roll.name).lineLimit(1)
                                    Spacer()
                                    Text("\(roll.frames.count)").font(.caption.monospaced()).foregroundStyle(Color.silver)
                                    Image(systemName: "chevron.right").font(.caption)
                                }.contentShape(Rectangle())
                            }
                            Divider()
                        }
                        Button { creating = true } label: {
                            Label("Create a new roll", systemImage: "plus").frame(minHeight: 44)
                        }.foregroundStyle(Color.marker)
                    } else {
                        TextField("Roll name", text: $name).textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("roll-name")
                        if request.rename == nil && request.photos.isEmpty {
                            Button {
                                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                                intake.newName = title.isEmpty ? library.nextName : title
                                intake.pendingImport = true
                                intake.recipe = nil
                                dismiss()
                            } label: {
                                Label("Import photographs", systemImage: "plus").frame(minHeight: 44)
                            }.foregroundStyle(Color.marker)
                            if !library.singles.isEmpty {
                                SectionCaption("Choose singles")
                                LazyVStack(spacing: 12) {
                                    ForEach(library.singles) { s in
                                        Button {
                                            if !selected.insert(s.id).inserted { selected.remove(s.id) }
                                        } label: {
                                            HStack(spacing: 16) {
                                                ContactImage(session: s, fill: true).frame(width: 98, height: 66)
                                                Text(s.frame.name).lineLimit(1)
                                                Spacer()
                                                Image(systemName: selected.contains(s.id) ? "checkmark.circle.fill" : "circle")
                                                    .foregroundStyle(selected.contains(s.id) ? Color.marker : .silver)
                                            }.contentShape(Rectangle())
                                        }.accessibilityLabel(s.frame.name).accessibilityIdentifier("choose-" + s.id)
                                    }
                                }
                            }
                        }
                    }
                }.padding(24).buttonStyle(.plain).foregroundStyle(.white)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !choosing {
                    ToolbarItem(placement: .confirmationAction) {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        Button(request.rename == nil ? "Create" : "Save") {
                            if let roll = request.rename { library.rename(roll, to: clean) }
                            else {
                                let items = request.photos.isEmpty ? library.singles.filter { selected.contains($0.id) } : request.photos
                                library.group(items, name: clean)
                            }
                            dismiss()
                        }.disabled(clean.isEmpty || (request.rename == nil && request.photos.isEmpty && selected.isEmpty))
                    }
                }
            }
        }
        .onAppear { name = request.rename?.name ?? library.nextName }
        .presentationDetents([.medium, .large])
    }
}

struct Overrides: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let roll: FilmRoll

    var body: some View {
        NavigationStack {
            List(library.members(roll).filter { !roll.follows($0) }) { s in
                Button {
                    dismiss()
                    library.open(s)
                } label: {
                    HStack(spacing: 16) {
                        ContactImage(session: s, fill: true).frame(width: 96, height: 64)
                        FrameLabel(session: s, number: roll.frames.firstIndex(of: s.id), roll: roll)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                }
            }.navigationTitle("Individual stocks").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }.presentationDetents([.medium, .large])
    }
}

struct FrameTray: View {
    @Environment(PhotoLibrary.self) private var library
    let roll: FilmRoll
    let session: Session
    let close: () -> Void

    var body: some View {
        GeometryReader { geo in
            let margin: CGFloat = geo.size.width < 600 ? 14 : 24
            let h = max(48, min(132, geo.size.height - 83))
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
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 7) {
                            ForEach(Array(roll.frames.enumerated()), id: \.element) { i, id in
                                if let s = library.byID[id] {
                                    Button {
                                        close()
                                        library.open(s)
                                    } label: {
                                        VStack(spacing: 5) {
                                            ContactImage(session: s, fill: true).frame(height: h)
                                                .overlay {
                                                    if id == session.id { Rectangle().strokeBorder(Color.marker, lineWidth: 2) }
                                                }
                                            HStack(spacing: 4) {
                                                FrameLabel(session: s, number: i, roll: roll)
                                                Spacer(minLength: 0)
                                                if library.index.picks.contains(id) {
                                                    Image(systemName: "flag.fill").font(.caption).foregroundStyle(Color.marker)
                                                }
                                            }
                                        }.frame(width: max(104, h * 1.5)).contentShape(Rectangle())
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
