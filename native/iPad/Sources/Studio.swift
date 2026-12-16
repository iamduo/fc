import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@main struct FilmComputerPad: App {
    var body: some Scene {
        WindowGroup { Library() }
    }
}

private struct Library: View {
    @State private var sessions: [Session] = []
    @State private var selected = ""
    @State private var roll = false
    @State private var problem: String?
    @State private var loaded = false
    private var current: Session? { sessions.first { $0.id == selected } ?? sessions.first }

    var body: some View {
        Group {
            if let session = current {
                Studio(session: session) { roll = true }
                    .id(session.id)
                    .popover(isPresented: $roll, attachmentAnchor: .point(UnitPoint(x: 0.13, y: 0.04))) {
                        collection
                    }
            } else if loaded {
                VStack(spacing: 32) {
                    HStack { Mark(); Text("Film Computer").font(.title.weight(.semibold)) }
                    collection.frame(maxWidth: 420)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.surround)
            } else { ProgressView() }
        }
        .task {
            guard !loaded else { return }
            do {
                sessions = try Frame.load().map(Session.init)
                if !Session.testing { selected = UserDefaults.standard.string(forKey: "filmcomputer.selected") ?? "" }
            } catch { problem = error.localizedDescription }
            loaded = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            Task { await Darkroom.shared.discard() }
        }
        .alert("Photographs", isPresented: Binding(get: { problem != nil }, set: { _ in problem = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .tint(.marker).preferredColorScheme(.dark)
    }
    var collection: some View {
        Roll(sessions: $sessions, selected: current) { session in
            selected = session.id
            if !Session.testing { UserDefaults.standard.set(selected, forKey: "filmcomputer.selected") }
            roll = false
        }
    }
}

struct Studio: View {
    let session: Session
    let openRoll: () -> Void
    @State var mode = Mode.develop
    @State private var zoom = Zoom()
    @State private var immersive = false
    @State private var finish = false
    @State private var share = false
    @State private var viewport: CGSize = .zero
    @State private var problem: String?

    var body: some View {
        GeometryReader { geo in
            let layout = Layout(size: geo.size)
            VStack(spacing: 0) {
                if !immersive {
                    bar(layout)
                    Rectangle().fill(Color.rule).frame(height: 0.5)
                }
                switch mode {
                case .develop:
                    LightTable(session: session, layout: layout,
                               immersive: immersive, zoom: $zoom)
                        .id(session.id)
                        .background(GeometryReader { canvas in
                            Color.clear.onChange(of: canvas.size, initial: true) { _, size in
                                viewport = size
                            }
                        })
                        .padding(.horizontal, immersive ? 0 : layout.margin)
                        .padding(.vertical, immersive ? 0 : (layout.short ? 8 : 16))
                    if !immersive {
                        Rectangle().fill(Color.rule).frame(height: 0.5).padding(.horizontal, layout.margin)
                        Deck(session: session, layout: layout, zoom: $zoom, viewport: viewport)
                            .id(session.id)
                            .padding(.bottom, layout.short ? 10 : 20)
                    }
                case .compare:
                    Wipe(session: session, layout: layout)
                case .strips:
                    Strips(session: session, layout: layout, mode: $mode)
                }
            }
            .overlay(alignment: .topTrailing) {
                if immersive {
                    symbol("arrow.down.right.and.arrow.up.left", "Show tools") { immersive = false }
                        .background(.black.opacity(0.6), in: Circle()).padding(20)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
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

    func bar(_ layout: Layout) -> some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: layout.compact ? 0 : 6) {
                    if layout.width >= 385 { Mark() }
                    if layout.width > 950 || layout.compact && layout.width > 520 {
                        Text("Film Computer").tracking(-0.65)
                            .font(.system(size: layout.width > 1140 ? 21 : 18, weight: .semibold))
                    }
                    symbol("photo.stack", "Photographs") { openRoll() }
                        .keyboardShortcut("o")
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        symbol("arrow.uturn.backward", "Undo", enabled: session.canUndo) { session.undo() }
                            .keyboardShortcut("z")
                        symbol("arrow.uturn.forward", "Redo", enabled: session.canRedo) { session.redo() }
                            .keyboardShortcut("z", modifiers: [.command, .shift])
                        if layout.width > 360 { Rectangle().fill(Color.rule).frame(width: 1, height: 21).padding(.horizontal, 7) }
                        if mode == .develop {
                            symbol("arrow.up.left.and.arrow.down.right", "Hide tools") { immersive = true }
                        }
                        symbol("slider.horizontal.3", "Film finish") { finish = true }
                            .popover(isPresented: $finish) {
                                FinishPanel(session: session)
                            }
                        symbol("square.and.arrow.up", "Export") { share = true }
                            .popover(isPresented: $share) {
                                ExportPanel(session: session)
                            }
                    }
                }
                if !layout.compact { modes(layout) }
            }
            .padding(.leading, layout.margin).padding(.trailing, max(8, layout.margin - 10))
            .frame(maxHeight: .infinity)
            if layout.compact { modes(layout) }
        }
        .frame(height: layout.bar)
    }

    func modes(_ layout: Layout) -> some View {
        HStack(spacing: layout.width > 880 ? 22 : 4) {
            ForEach(Mode.allCases) { page in
                let selected = page == mode
                Button { mode = page } label: {
                    Text(page.rawValue)
                        .font(.system(size: layout.width > 940 ? 17 : 15, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : .silver)
                        .padding(.horizontal, 6)
                        .frame(height: 46).contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected { Rectangle().fill(Color.marker).frame(height: 3).padding(.horizontal, 6) }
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
}

private struct Mark: View {
    var body: some View {
        Canvas { context, size in
            for i in 0..<3 {
                let x = CGFloat(i) * 8
                var path = Path()
                path.addLines([CGPoint(x: x, y: 18), CGPoint(x: x + 8, y: 0),
                               CGPoint(x: x + 13.5, y: 0), CGPoint(x: x + 5.5, y: 18)])
                path.closeSubpath()
                context.fill(path, with: .color(i == 2 ? .marker : .white))
            }
        }.frame(width: 30, height: 18).accessibilityHidden(true)
    }
}

private struct PickedPhoto: Transferable {
    let url: URL
    let name: String
    static var transferRepresentation: some TransferRepresentation {
        // Prefer the sensor file when Photos offers both a RAW and a rendered image.
        FileRepresentation(importedContentType: .rawImage) { item in try copy(item.file) }
        FileRepresentation(importedContentType: .image) { item in try copy(item.file) }
    }
    private static func copy(_ file: URL) throws -> PickedPhoto {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(file.pathExtension)
        try FileManager.default.copyItem(at: file, to: temp)
        return PickedPhoto(url: temp, name: file.deletingPathExtension().lastPathComponent)
    }
}

private struct Roll: View {
    @Binding var sessions: [Session]
    let selected: Session?
    let pick: (Session) -> Void
    @State private var files = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var working = false
    @State private var error: String?
    @State private var removing: Session?
    @State private var notices = false
    @State private var actions: String?

    var body: some View {
        ToolPanel(width: 412) {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    PanelHeading(title: "Photographs")
                    if working { ProgressView().controlSize(.small) }
                    Button { notices = true } label: {
                        Image(systemName: "info.circle").font(.system(size: 18))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.foregroundStyle(Color.silver).accessibilityLabel("Software credits")
                }
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photos, matching: .images, preferredItemEncoding: .current) {
                        importAction("Photos", symbol: "photo")
                    }
                    Button { files = true } label: { importAction("Files", symbol: "folder") }
                }.disabled(working)
                if let error { Text(error).font(.footnote).foregroundStyle(Color.marker) }
                if sessions.isEmpty {
                    Text("Choose an image from Photos or open a camera RAW from Files.")
                        .font(.subheadline).foregroundStyle(Color.silver).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack {
                        SectionCaption("On this iPad")
                        Spacer()
                        Text("\(sessions.count)").font(.caption.monospacedDigit()).foregroundStyle(Color.silver)
                    }.padding(.top, 6)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(sessions.enumerated()), id: \.element.id) { position, s in
                                Divider()
                                row(s, position: position)
                            }
                        }
                    }
                    .frame(height: min(352, CGFloat(sessions.count) * 85 + (actions == nil ? 0 : 46)))
                    .scrollBounceBehavior(.basedOnSize)
                    Text("To restore a recipe, select its original and open the .film.json in Files.")
                        .font(.footnote).foregroundStyle(Color.silver).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(20)
        }
        .fileImporter(isPresented: $files, allowedContentTypes: [.image, .rawImage, .json, .data], allowsMultipleSelection: true) { result in
            perform {
                let urls = try result.get()
                var latest = selected
                for url in urls.sorted(by: { $0.pathExtension != "json" && $1.pathExtension == "json" }) {
                    if url.pathExtension.lowercased() == "json" {
                        guard let s = latest else { throw Failure("Import the original first.") }
                        let edit = try await Darkroom.shared.readRecipe(url, for: s.frame)
                        s.update(replay: true) { $0 = edit }
                    } else {
                        latest = add(try await Darkroom.shared.importPhoto(url))
                    }
                }
                return latest
            }
        }
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            perform {
                var latest: Session?
                for item in items {
                    guard let photo = try await item.loadTransferable(type: PickedPhoto.self) else {
                        throw Failure("Photos could not provide the original. Select the camera file in Files.")
                    }
                    defer { try? FileManager.default.removeItem(at: photo.url) }
                    latest = add(try await Darkroom.shared.importPhoto(photo.url, name: photo.name))
                }
                return latest
            }
        }
        .confirmationDialog("Remove the local copy and its edits? Your original will stay in place.",
                            isPresented: .init(get: { removing != nil }, set: { _ in removing = nil }),
                            titleVisibility: .visible, presenting: removing) { s in
            Button("Remove from roll", role: .destructive) {
                do {
                    try FileManager.default.removeItem(at: s.frame.folder)
                    UserDefaults.standard.removeObject(forKey: s.frame.editKey)
                    sessions.removeAll { $0.id == s.id }
                    actions = nil
                } catch { self.error = error.localizedDescription }
            }
        }
        .sheet(isPresented: $notices) {
            NavigationStack {
                ScrollView {
                    Text("RAW decoding uses LibRaw 0.22.2 under the CDDL.")
                    Link("LibRaw source code", destination: URL(string: "https://www.libraw.org/data/LibRaw-0.22.2.tar.gz")!)
                    ForEach(["COPYRIGHT", "LICENSE.CDDL"], id: \.self) { name in
                        Text((try? String(contentsOf: Catalog.folder.appendingPathComponent("LibRaw-\(name).txt"),
                                          encoding: .utf8)) ?? "").font(.footnote)
                    }
                }.padding().navigationTitle("Software credits").toolbar { Button("Done") { notices = false } }
            }
        }
    }
    private func importAction(_ title: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Color.marker)
            Text(title)
        }.font(.system(size: 16, weight: .medium))
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
    }

    private func row(_ s: Session, position: Int) -> some View {
        let active = s.id == selected?.id
        let showingActions = actions == s.id
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                Button { pick(s) } label: {
                    HStack(spacing: 12) {
                        PrintThumbnail(print: s.printView(), width: 86, height: 60, selected: active)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.frame.name).font(.system(size: 16, weight: .medium))
                                .foregroundStyle(active ? Color.marker : .white)
                            Text(s.stock.name).font(.subheadline)
                            Text("\(s.frame.width) × \(s.frame.height)  ·  \(s.frame.raw ? "RAW" : "SDR")")
                                .font(.caption.monospacedDigit())
                        }.lineLimit(1).truncationMode(.middle).foregroundStyle(Color.silver)
                        Spacer(minLength: 0)
                    }.frame(height: 84).contentShape(Rectangle())
                }
                .accessibilityIdentifier("frame-\(position)")
                .accessibilityAddTraits(active ? .isSelected : [])
                Button { actions = showingActions ? nil : s.id } label: {
                    Image(systemName: showingActions ? "xmark" : "ellipsis")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .foregroundStyle(showingActions ? Color.marker : .silver)
                .accessibilityLabel("Actions for " + s.frame.name)
                .accessibilityIdentifier("actions-\(position)")
            }
            if showingActions {
                HStack(spacing: 20) {
                    Button("Reset edits") {
                        s.update { $0 = Edit() }
                        actions = nil
                    }.frame(minHeight: 44)
                    Spacer()
                    if !s.frame.example {
                        Button("Remove from roll", role: .destructive) { removing = s }
                            .foregroundStyle(Color.red).frame(minHeight: 44)
                    }
                }.font(.subheadline.weight(.medium))
            }
        }
    }

    func add(_ frame: Frame) -> Session {
        if let s = sessions.first(where: { $0.id == frame.id }) { return s }
        let s = Session(frame)
        sessions.insert(s, at: 0)
        return s
    }
    func perform(_ action: @escaping @MainActor () async throws -> Session?) {
        working = true
        error = nil
        Task { @MainActor in
            defer { working = false }
            do { if let session = try await action() { pick(session) } }
            catch { self.error = error.localizedDescription }
        }
    }
}
