import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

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

@MainActor @Observable final class Intake {
    var files = false
    var photos = false
    var items: [PhotosPickerItem] = []
    var showChoices = false
    var progress: String?
    var canStop = false
    private var stopped = false

    func stop() {
        stopped = true
        canStop = false
        progress = "Finishing current photograph…"
    }
    enum Source { case photos, files }
    var recipe: Session?
    var newName: String?
    var newStockID: String?
    var pendingImport = false
    var pendingSource: Source?

    enum Input {
        case file(URL)
        case photo(PhotosPickerItem)
        var isRecipe: Bool {
            if case .file(let url) = self { return url.pathExtension.lowercased() == "json" }
            return false
        }

        func read() async throws -> Frame {
            switch self {
            case .file(let url): return try await Darkroom.shared.importPhoto(url)
            case .photo(let item):
                guard let photo = try await item.loadTransferable(type: PickedPhoto.self) else {
                    throw Failure("Photos could not supply the original. Try the camera file in Files.")
                }
                defer { try? FileManager.default.removeItem(at: photo.url) }
                return try await Darkroom.shared.importPhoto(photo.url, name: photo.name)
            }
        }
    }

    func start(_ inputs: [Input], library: PhotoLibrary) {
        guard !inputs.isEmpty, progress == nil else { return }
        let target = library.sheet
        let name = newName
        let stockID = newStockID
        let plannedStock = stockID.flatMap { id in Catalog.shared.stocks.firstIndex { $0.id == id } }
        let recipient = recipe ?? library.opened
        let files = inputs.filter { !$0.isRecipe }
        let recipes = inputs.filter(\.isRecipe)
        stopped = false
        canStop = files.count > 1
        progress = "Importing…"
        Task(priority: files.count > 1 ? .utility : .userInitiated) {
            defer { canStop = false; progress = nil; recipe = nil; newName = nil; newStockID = nil }
            var imported: [Session] = []
            var fresh = Set<String>()
            var received = Set<String>()
            var errors: [String] = []
            for (offset, input) in files.enumerated() {
                if stopped { break }
                progress = "Importing \(offset + 1) of \(files.count)"
                do {
                    let frame = try await input.read()
                    guard received.insert(frame.id).inserted else { continue }
                    let existing = library.byID[frame.id]
                    if existing == nil { fresh.insert(frame.id) }
                    let s = existing ?? Session(
                        frame,
                        savedData: Session.testing ? nil : UserDefaults.standard.data(forKey: frame.editKey),
                        proofStore: library.proofStore
                    )
                    imported.append(s)
                    // Reuse the just-decoded negative before loading the next
                    // file. A cache miss is harmless and must not fail import.
                    if files.count > 1 || target != nil || name != nil {
                        var edit = s.edit
                        if let stock = target?.stockIndex ?? plannedStock, fresh.contains(s.id) {
                            edit.selectStock(stock)
                        }
                        _ = try? await ContactCache.shared.image(frame, edit: edit)
                    }
                } catch { errors.append(error.localizedDescription) }
            }
            library.finishImport(imported, fresh: fresh, target: target, rollName: name, stockID: stockID)
            for case .file(let url) in recipes where !stopped {
                do {
                    guard let s = imported.last ?? recipient else {
                        throw Failure("Open the original first, then choose Load recipe.")
                    }
                    var edit = try await Darkroom.shared.readRecipe(url, for: s.frame)
                    if library.owner(s) != nil { edit.individualStock = true }
                    s.update(replay: true) { $0 = edit }
                } catch { errors.append(error.localizedDescription) }
            }
            if let message = errors.first {
                library.issue = (errors.count > 1 ? "\(errors.count) files skipped. " : "") + message
            }
        }
    }
}

struct ImportOptions: View {
    @Environment(Intake.self) private var intake
    @Environment(\.opticalLightTable) private var lightTable
    @State private var notices = false

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        ToolPanel(width: 340) {
            VStack(spacing: 12) {
                HStack {
                    PanelHeading(title: "Import")
                    Button { notices = true } label: {
                        Image(systemName: "info.circle").foregroundStyle(p.inkSecondary).frame(width: 44, height: 44)
                    }.accessibilityLabel("Software credits")
                }
                ImportSources()
                Text("For camera RAW, choose the original in Files. Photos may provide a rendered copy.")
                    .foregroundStyle(p.inkSecondary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }.padding(20)
        }
        .sheet(isPresented: $notices) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("RAW decoding uses LibRaw 0.22.2 under the CDDL.").foregroundStyle(p.ink)
                        Link("LibRaw source code", destination: URL(string: "https://www.libraw.org/data/LibRaw-0.22.2.tar.gz")!)
                            .foregroundStyle(p.signal)
                        ForEach(["COPYRIGHT", "LICENSE.CDDL"], id: \.self) { name in
                            Text((try? String(contentsOf: Catalog.folder.appendingPathComponent("LibRaw-\(name).txt"),
                                              encoding: .utf8)) ?? "")
                                .font(.footnote.monospaced())
                                .foregroundStyle(p.inkSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .background(p.bg)
                .navigationTitle("Software credits")
                .toolbar { Button("Done") { notices = false }.foregroundStyle(p.ink) }
            }
            .environment(\.opticalLightTable, lightTable)
            .preferredColorScheme(lightTable ? .light : .dark)
            .tint(p.signal)
        }
    }
}

struct ImportSources: View {
    @Environment(Intake.self) private var intake
    @Environment(\.opticalLightTable) private var lightTable
    var body: some View {
        HStack(spacing: 10) {
            Button {
                intake.showChoices = false
                intake.photos = true
            } label: { importAction("Photos", symbol: "photo") }
            Button {
                intake.showChoices = false
                intake.files = true
            } label: { importAction("Files", symbol: "folder") }
        }
    }
    private func importAction(_ title: String, symbol: String) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(p.coral)
            Text(title).foregroundStyle(p.ink)
        }.font(.system(size: 16, weight: .medium))
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
    }
}

struct Library: View {
    @AppStorage("opticalLightTable") private var lightTable = false
    @State private var library = PhotoLibrary()
    @State private var intake = Intake()
    @State private var loaded = false
    @State private var loadAttempt = 0

    var body: some View {
        @Bindable var intake = intake
        let p = OpticalPalette(lightTable: lightTable)
        Group {
            if !loaded {
                ProgressView()
                    .tint(p.coral)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(p.bg)
            } else if let session = library.opened {
                Studio(session: session).id(session.id)
            } else {
                LibraryBrowser()
            }
        }
        .disabled(intake.progress != nil)
        .overlay {
            if let progress = intake.progress {
                HStack(spacing: 16) {
                    ProgressView()
                    Text(progress).monospacedDigit()
                    if intake.canStop {
                        Button("Stop") { intake.stop() }.frame(minHeight: 44)
                    }
                }.padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .environment(\.opticalLightTable, lightTable)
        .environment(library).environment(intake)
        .environment(library.proofStore).environment(library.presetStore)
        .task(id: loadAttempt) {
            guard !loaded else { return }
            do {
                let frames = try await Task.detached { try Frame.load() }.value
                try library.load(frames)
                loaded = true
            } catch { library.issue = error.localizedDescription }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            // Interrupt both panes before waiting for the render queues to drain.
            pad_zoom_cancel()
            Task {
                await ContactCache.shared.discard()
                await Darkroom.shared.discard()
            }
        }
        .fileImporter(isPresented: $intake.files,
                      allowedContentTypes: intake.recipe == nil ? [.image, .rawImage, .json, .data] : [.json],
                      allowsMultipleSelection: intake.recipe == nil) { result in
            switch result {
            case .success(let urls): intake.start(urls.map(Intake.Input.file), library: library)
            case .failure(let error): library.issue = error.localizedDescription
            }
        } onCancellation: { intake.recipe = nil; intake.newName = nil; intake.newStockID = nil }
        .photosPicker(isPresented: $intake.photos, selection: $intake.items,
                      selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
        .onChange(of: intake.items) { _, items in
            guard !items.isEmpty else { return }
            intake.items = []
            intake.start(items.map(Intake.Input.photo), library: library)
        }
        .alert("Photographs", isPresented: Binding(get: { library.issue != nil }, set: { _ in library.issue = nil })) {
            if loaded { Button("OK", role: .cancel) {} }
            else { Button("Retry") { loadAttempt += 1 } }
        } message: { Text(library.issue ?? "") }
        .tint(p.coral).preferredColorScheme(lightTable ? .light : .dark)
    }
}
