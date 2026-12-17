import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// A separate serial worker keeps browsing from replacing the active RAW decode.
// Memory + disk cache avoids re-decoding RAWs across scrolls, tabs and launches.
actor ContactPrinter {
    static let shared = ContactPrinter()
    private let engine = PipeEngine()
    private let cache = NSCache<NSString, NSImage>()
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("FilmComputer/ContactSheet-v1")

    init() { cache.totalCostLimit = 128 * 1024 * 1024 }

    private static func digestKey(_ frame: MacFrame) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = try encoder.encode(frame)
        let values = try frame.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        if let date = values.contentModificationDate { data.append(try encoder.encode(date)) }
        if let size = values.fileSize { data.append(try encoder.encode(size)) }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func cached(_ frame: MacFrame) -> NSImage? {
        guard let key = try? Self.digestKey(frame) else { return nil }
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let url = folder?.appendingPathComponent(key + ".jpg"),
           let data = try? Data(contentsOf: url),
           let img = NSImage(data: data) {
            cache.setObject(img, forKey: key as NSString, cost: data.count * 4)
            return img
        }
        return nil
    }

    func store(_ frame: MacFrame, image: NSImage) {
        guard let key = try? Self.digestKey(frame) else { return }
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: key as NSString, cost: max(1, cost))
        guard let folder, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let url = folder.appendingPathComponent(key + ".jpg")
        if FileManager.default.fileExists(atPath: url.path) { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        let opts: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.9,
            kCGImageDestinationImageMaxPixelSize: 480
        ]
        CGImageDestinationAddImage(dst, cg, opts as CFDictionary)
        if CGImageDestinationFinalize(dst) {
            try? (out as Data).write(to: url, options: .atomic)
        }
    }

    func image(_ frame: MacFrame) throws -> NSImage {
        try Task.checkCancellation()
        let key = try Self.digestKey(frame)
        if let result = cache.object(forKey: key as NSString) { return result }
        if let url = folder?.appendingPathComponent(key + ".jpg"),
           let data = try? Data(contentsOf: url),
           let img = NSImage(data: data) {
            cache.setObject(img, forKey: key as NSString, cost: data.count * 4)
            return img
        }
        var job: Object = ["source": frame.id, "settings": frame.edit.json, "mode": "current",
                           "edge": 480, "linear_surface": true, "contact": true]
        job["frozen"] = frame.frozen
        let (reply, bytes) = try engine.call(job)
        guard let result = try proofImages(bytes, reply: reply).first else { throw Problem("Missing contact print") }
        cache.setObject(result, forKey: key as NSString, cost: bytes.first?.count ?? 0)
        store(frame, image: result)
        return result
    }
}

private struct PrintCard: View {
    let frame: MacFrame
    let picked, selected: Bool
    @ViewState private var image: NSImage?
    @ViewState private var failed = false
    var body: some View {
        ZStack {
            Color.white.opacity(0.035)
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else if failed { Label("Unavailable", systemImage: "photo.badge.exclamationmark") }
            else { ProgressView().controlSize(.small) }
        }
        .overlay(alignment: .topTrailing) {
            if picked { Image(systemName: "flag.fill").padding(6).background(.black.opacity(0.65)).padding(5) }
        }
        .overlay { if selected { Rectangle().strokeBorder(accent, lineWidth: 2) } }
        .task(id: frame) {
            failed = false
            if let hit = await ContactPrinter.shared.cached(frame) {
                if !Task.isCancelled { image = hit }
                return
            }
            image = nil
            do {
                try await Task.sleep(for: .milliseconds(30))
                let result = try await ContactPrinter.shared.image(frame)
                if !Task.isCancelled { image = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct Gallery: View {
    @ObservedObject var m: Studio
    let inset: CGFloat
    @ViewState private var tab = 0
    @ViewState private var width = 235.0
    @ViewState private var selecting = false
    @ViewState private var selection: Set<String> = []
    @ViewState private var name = ""
    @ViewState private var renaming = false
    @ViewState private var removal: [String] = []
    var index: LibraryIndex { m.library.index }
    var roll: FilmRoll? { m.sheet }
    var frames: [String] {
        if let roll { return roll.frames.filter { tab != 2 || index.picks.contains($0) } }
        if tab == 2 { return m.library.order.filter(index.picks.contains) }
        if tab == 1 { return m.library.order }
        let members = Set(index.rolls.flatMap(\.frames))
        return m.library.order.filter { !members.contains($0) }
    }
    var columns: [GridItem] { [GridItem(.adaptive(minimum: width), spacing: 18)] }
    func done() { selecting = false; selection.removeAll() }
    @ViewBuilder func actions(_ ids: [String]) -> some View {
        Button(Set(ids).isSubset(of: index.picks) ? "Unpick" : "Pick") { m.pickFrames(ids); done() }
        Menu("Set film") {
            ForEach(selectableStocks, id: \.0) { stock in
                Button(stock.1) { m.setFilm(stock.0, ids: ids); done() }
            }
            if let roll {
                Button("Follow roll") { m.setFilm(roll.stockID, ids: ids, individual: false); done() }
            }
        }
        Menu("Move to") {
            Button("New roll") { m.createRoll(ids); done() }
            ForEach(index.rolls.filter { $0.id != roll?.id }) { item in
                Button(item.name) { m.move(ids, to: item.id); done() }
            }
            Button("Singles") { m.move(ids, to: nil); done() }
        }
        Button("Remove…") { removal = ids }
    }
    var toolbar: some View {
        HStack(spacing: 18) {
            if let roll {
                Button { m.browse() } label: { Label("Photographs", systemImage: "chevron.left") }
                Text(roll.name).font(.title3.bold()).lineLimit(1)
                Button { name = roll.name; renaming = true } label: { Image(systemName: "pencil") }.help("Rename roll")
                Menu {
                    ForEach(selectableStocks, id: \.0) { stock in
                        Button(stock.1) { m.setDefault(stock.0, roll: roll) }
                    }
                } label: {
                    Text(selectableStocks.first { $0.0 == roll.stockID }?.1 ?? "Roll stock")
                }.fixedSize().help("Change stock for frames following this roll")
                if let id = (roll.recent + roll.frames).first(where: { tab != 2 || index.picks.contains($0) }) {
                    Button("Resume") { m.develop(id) }
                }
            } else {
                Wordmark(size: 17)
                Button("Sample") { m.sample() }
            }
            Spacer()
            Slider(value: $width, in: 150...380).frame(width: 92).accessibilityLabel("Thumbnail size")
            Button(selecting ? "Done" : "Select") { if selecting { done() } else { selecting = true } }
            Button { m.open() } label: { Label(roll == nil ? "Import" : "Add frames", systemImage: "plus") }
                .buttonStyle(.plain).foregroundStyle(.black).fontWeight(.medium)
                .padding(.horizontal, 12).padding(.vertical, 7).background(accent, in: RoundedRectangle(cornerRadius: 6))
        }.padding(.leading, inset).padding(.trailing, 28).frame(height: 58)
    }
    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 22) {
                if roll == nil { tabButton(0, "Library") }
                tabButton(1, "All frames")
                tabButton(2, "Picks")
                Spacer()
                if selecting {
                    let ids = frames.filter(selection.contains)
                    Button("Select all") { selection = Set(frames) }
                    Text("\(ids.count) selected").foregroundStyle(silver)
                    Group { actions(ids) }.disabled(ids.isEmpty).fixedSize()
                }
            }.frame(height: 52).padding(.horizontal, 28)
            if !m.libraryIssue.isEmpty {
                Text(m.libraryIssue).foregroundStyle(accent).padding()
            }
            if m.library.order.isEmpty {
                Spacer()
                Image(systemName: "rectangle.stack").font(.system(size: 38, weight: .light)).foregroundStyle(silver)
                Text("Photographs").font(.largeTitle.weight(.medium)).padding(.top, 14)
                Text("Drop one photograph to develop it, or several to start a roll.").foregroundStyle(silver).padding(8)
                Button("Choose photographs…") { m.open() }.buttonStyle(.bordered).controlSize(.large).padding()
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if tab == 0 && roll == nil && !index.rolls.isEmpty {
                            Text("Rolls").font(.title2.weight(.medium))
                            LazyVGrid(columns: columns, spacing: 22) {
                                ForEach(index.rolls) { roll in
                                    if let id = roll.recent.first ?? roll.frames.first, let cover = m.library.frames[id] {
                                        Button { m.browse(roll.id) } label: {
                                            VStack(alignment: .leading, spacing: 8) {
                                                PrintCard(frame: cover, picked: false, selected: false)
                                                    .aspectRatio(1.6, contentMode: .fit)
                                                    .background(Color.white.opacity(0.16).offset(y: -4).padding(.horizontal, 7))
                                                HStack {
                                                    Text(roll.name).lineLimit(1)
                                                    Spacer()
                                                    Text("\(roll.frames.count) frames").foregroundStyle(silver)
                                                }
                                            }
                                        }
                                    }
                                }
                            }.padding(.bottom, 12)
                        }
                        if tab == 0 && roll == nil && !frames.isEmpty { Text("Singles").font(.title2.weight(.medium)) }
                        if frames.isEmpty && tab == 2 { Text("No picks yet").foregroundStyle(silver) }
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(frames, id: \.self) { id in
                                if let frame = m.library.frames[id] { card(frame) }
                            }
                        }
                    }.padding(28)
                }
            }
        }
        .buttonStyle(.plain).background(graphite).foregroundStyle(.white).tint(accent)
        .preferredColorScheme(.dark).ignoresSafeArea().frame(minWidth: 1000, minHeight: 680)
        .onChange(of: m.sheetID, initial: true) { tab = roll == nil ? 0 : 1; done() }
        .confirmationDialog("Remove the selected frames and their edits from the library? Your original files will stay in place.",
                            isPresented: Binding(get: { !removal.isEmpty }, set: { if !$0 { removal = [] } }),
                            titleVisibility: .visible, presenting: removal) { ids in
            Button("Remove from Library", role: .destructive) { m.forget(ids); done() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename roll", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let i = index.rolls.firstIndex(where: { $0.id == roll?.id }), !name.trimmingCharacters(in: .whitespaces).isEmpty {
                    m.library.index.rolls[i].name = name
                    m.persist()
                }
            }
        }
    }
    func tabButton(_ value: Int, _ title: String) -> some View {
        Button { tab = value; done() } label: {
            Text(title).foregroundStyle(tab == value ? .white : silver).frame(height: 40)
                .overlay(alignment: .bottom) { if tab == value { Rectangle().fill(accent).frame(height: 2) } }
        }
    }
    func card(_ frame: MacFrame) -> some View {
        let id = frame.id
        let picked = index.picks.contains(id)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if selecting {
                    if selection.remove(id) == nil { selection.insert(id) }
                } else { m.develop(id) }
            } label: {
                PrintCard(frame: frame, picked: false, selected: selection.contains(id))
                    .aspectRatio(1.48, contentMode: .fit)
            }.contextMenu { actions([id]) }
            HStack {
                Text(frame.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { m.pickFrames([id]) } label: { Image(systemName: picked ? "flag.fill" : "flag").foregroundStyle(picked ? accent : silver) }
            }
            Text(frame.edit.stockName).font(.caption)
                .foregroundStyle(roll.map { !frame.follows($0) } == true ? accent : silver)
        }
    }
}

struct FrameNavigation: View {
    @ObservedObject var m: Studio
    var body: some View {
        HStack(spacing: 12) {
            Button { m.browse(m.currentRoll?.id) } label: { Image(systemName: "square.grid.2x2") }
                .help("Photographs").keyboardShortcut("l")
            if let id = m.currentID {
                if let roll = m.currentRoll, let i = roll.frames.firstIndex(of: id) {
                    Button { m.advance(-1) } label: { Image(systemName: "chevron.left") }
                        .keyboardShortcut(.leftArrow, modifiers: .option).disabled(i == 0)
                    Button { m.tray.toggle() } label: {
                        Text("\(i + 1) / \(roll.frames.count)").monospacedDigit().foregroundStyle(m.tray ? accent : .white)
                    }.help("Filmstrip")
                    Button { m.advance(1) } label: { Image(systemName: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: .option).disabled(i == roll.frames.count - 1)
                } else {
                    Menu {
                        Button("New roll") { m.createRoll([id]) }
                        ForEach(m.library.index.rolls) { item in Button(item.name) { m.move([id], to: item.id) } }
                    } label: { Image(systemName: "rectangle.stack.badge.plus") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Add to roll")
                }
                Button { m.pickFrames([id]) } label: {
                    Image(systemName: m.library.index.picks.contains(id) ? "flag.fill" : "flag")
                }.help("Toggle pick").keyboardShortcut("f")
            }
        }
    }
}

struct Filmstrip: View {
    @ObservedObject var m: Studio
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(m.currentRoll?.frames ?? [], id: \.self) { id in
                        if let frame = m.library.frames[id] {
                            Button { m.develop(id) } label: {
                                PrintCard(frame: frame, picked: m.library.index.picks.contains(id), selected: m.currentID == id)
                                    .frame(width: 164, height: 116)
                            }.buttonStyle(.plain).help(frame.url.lastPathComponent).id(id)
                        }
                    }
                }.padding(.horizontal, 24)
            }.onAppear { if let id = m.currentID { proxy.scrollTo(id, anchor: .center) } }
        }
    }
}
