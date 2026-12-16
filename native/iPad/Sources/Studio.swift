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
                        collection.frame(idealWidth: 385, idealHeight: 500)
                            .presentationCompactAdaptation(.popover)
                    }
            } else if loaded {
                VStack(spacing: 32) {
                    HStack { Mark(); Text("Film Computer").font(.title.weight(.semibold)) }
                    collection.frame(maxWidth: 420, maxHeight: 330)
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
                                if zoom.showingPixels { zoom = Zoom() }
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
                                FinishPanel(session: session).presentationCompactAdaptation(.popover)
                            }
                        symbol("square.and.arrow.up", "Export") { share = true }
                            .popover(isPresented: $share) {
                                ExportPanel(session: session).presentationCompactAdaptation(.popover)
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

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text("Photographs").font(.title3.weight(.semibold))
                HStack {
                    PhotosPicker(selection: $photos, matching: .images, preferredItemEncoding: .current) {
                        Label("Photos", systemImage: "photo")
                    }
                    Button { files = true } label: { Label("Files", systemImage: "folder") }
                    if working { ProgressView() }
                }.buttonStyle(.bordered).controlSize(.large).disabled(working)
                if let error { Text(error).foregroundStyle(.orange) }
                ForEach(Array(sessions.enumerated()), id: \.element.id) { position, s in
                    Button { pick(s) } label: {
                        HStack(spacing: 14) {
                            s.printView().aspectRatio(s.frame.aspect, contentMode: .fill)
                                .frame(width: 92, height: 64).clipped()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(s.frame.name).fontWeight(.medium).lineLimit(1)
                                Text(s.stock.name).foregroundStyle(Color.silver)
                                Text("\(s.frame.width) × \(s.frame.height)  ·  \(s.frame.raw ? "RAW" : "SDR")")
                                    .font(.caption.monospacedDigit()).foregroundStyle(Color.silver)
                            }
                            Spacer()
                            if s.id == selected?.id { Image(systemName: "checkmark").foregroundStyle(Color.marker) }
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("frame-\(position)")
                    .contextMenu {
                        Button("Reset edits") { s.update { $0 = Edit() } }
                        if !s.frame.example {
                            Button("Remove from roll", role: .destructive) { removing = s }
                        }
                    }
                }
                Divider()
                Text("Import originals from Photos or Files. Open a .film.json from Files with its original selected.")
                Text("Drag the brackets to inspect an area. Sweep the five crops and lift to apply. Slide away to cancel.")
                    .foregroundStyle(Color.silver)
                Button("Software credits") { notices = true }
            }.font(.subheadline).padding(22)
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
