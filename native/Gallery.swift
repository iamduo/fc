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

    private static func digestKey(_ frame: MacFrame, bypassScan: Bool = false) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data = try encoder.encode(frame)
        if bypassScan { data.append(contentsOf: [0x42, 0x59, 0x50]) }
        let values = try frame.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        if let date = values.contentModificationDate { data.append(try encoder.encode(date)) }
        if let size = values.fileSize { data.append(try encoder.encode(size)) }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func cached(_ frame: MacFrame, bypassScan: Bool = false) -> NSImage? {
        guard let key = try? Self.digestKey(frame, bypassScan: bypassScan) else { return nil }
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if !bypassScan, let url = folder?.appendingPathComponent(key + ".jpg"),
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

    func image(_ frame: MacFrame, bypassScan: Bool = false) throws -> NSImage {
        try Task.checkCancellation()
        let key = try Self.digestKey(frame, bypassScan: bypassScan)
        if let result = cache.object(forKey: key as NSString) { return result }
        if !bypassScan, let url = folder?.appendingPathComponent(key + ".jpg"),
           let data = try? Data(contentsOf: url),
           let img = NSImage(data: data) {
            cache.setObject(img, forKey: key as NSString, cost: data.count * 4)
            return img
        }
        var settings = frame.edit.json
        if bypassScan { settings.removeValue(forKey: "scan") }
        var job: Object = ["source": frame.id, "settings": settings, "mode": "current",
                           "edge": 480, "linear_surface": true, "contact": true]
        if bypassScan { job["bypass_scan"] = true }
        job["frozen"] = frame.frozen
        let (reply, bytes) = try engine.call(job)
        guard let result = try proofImages(bytes, reply: reply).first else { throw Problem("Missing contact print") }
        cache.setObject(result, forKey: key as NSString, cost: bytes.first?.count ?? 0)
        if !bypassScan { store(frame, image: result) }
        return result
    }
}

private struct PrintCardKey: Equatable {
    let frame: MacFrame
    let bypass: Bool
}

private struct PrintCard: View {
    let frame: MacFrame
    let picked, selected: Bool
    var primary: Bool = false
    var pinnedRef: Bool = false
    var protectedBadge: Bool = false
    var bypassScan: Bool = false
    var fill = false
    @ViewState private var image: NSImage?
    @ViewState private var failed = false
    var body: some View {
        ZStack {
            Color(white: 0.095)
            if let image {
                if fill {
                    GeometryReader { geo in
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                    }
                } else {
                    Image(nsImage: image).resizable().scaledToFit()
                }
            }
            else if failed { Label("Unavailable", systemImage: "photo.badge.exclamationmark").foregroundStyle(silver) }
            else { ProgressView().controlSize(.small) }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 4) {
                if primary {
                    Text("Primary").font(.system(size: 9, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(accent, in: RoundedRectangle(cornerRadius: 3))
                }
                if pinnedRef {
                    Text("Ref").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(accent, lineWidth: 1))
                }
                if protectedBadge {
                    Image(systemName: "lock.shield.fill").font(.system(size: 10)).foregroundStyle(.white)
                        .padding(3).background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                }
            }.padding(5)
        }
        .overlay(alignment: .topTrailing) {
            if picked { Image(systemName: "flag.fill").foregroundStyle(accent).padding(6).background(.black.opacity(0.65)).padding(5) }
        }
        .overlay {
            if primary { Rectangle().strokeBorder(.white, lineWidth: 2) }
            else if selected { Rectangle().strokeBorder(accent, lineWidth: 2) }
        }
        .task(id: PrintCardKey(frame: frame, bypass: bypassScan)) {
            failed = false
            let useBypass = bypassScan && frame.edit.activeScan != nil
            if let hit = await ContactPrinter.shared.cached(frame, bypassScan: useBypass) {
                if !Task.isCancelled { image = hit }
                return
            }
            if !useBypass { image = nil }
            do {
                try await Task.sleep(for: .milliseconds(25))
                let result = try await ContactPrinter.shared.image(frame, bypassScan: useBypass)
                if !Task.isCancelled { image = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct MacRollCover: View {
    @ObservedObject var m: Studio
    let roll: FilmRoll
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let covers = roll.frames.prefix(3).compactMap { m.library.frames[$0] }
        let stockName = selectableStocks.first { $0.0 == roll.stockID }?.1 ?? roll.stockID
        let pickCount = roll.frames.filter { m.library.index.picks.contains($0) }.count
        return VStack(alignment: .leading, spacing: 0) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if let first = covers.first {
                        PrintCard(frame: first, picked: false, selected: false, fill: true)
                            .frame(width: covers.count == 1 ? geo.size.width : (geo.size.width - 2) * 0.64)
                    }
                    if covers.count > 1 {
                        VStack(spacing: 2) {
                            ForEach(covers.dropFirst()) { frame in
                                PrintCard(frame: frame, picked: false, selected: false, fill: true)
                            }
                        }
                    }
                }
            }
            .aspectRatio(1.68, contentMode: .fit)
            .background(p.photoWell)
            .clipped()

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(roll.name)
                        .font(.system(size: 15.5, weight: .medium))
                        .tracking(-0.3)
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                    Text("\(roll.created.formatted(date: .abbreviated, time: .omitted).uppercased())  ·  \(roll.frames.count) \(roll.frames.count == 1 ? "FRAME" : "FRAMES")\(pickCount > 0 ? "  ·  \(pickCount) PICKS" : "")")
                        .font(.system(size: 9.5, design: .monospaced))
                        .tracking(0.7)
                        .foregroundStyle(p.inkSecondary)
                }
                Spacer(minLength: 4)
                HStack(spacing: 7) {
                    StockRule(diverged: false).frame(height: 14)
                    Text(stockName.uppercased())
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(0.7)
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(p.rail, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(p.line, lineWidth: 0.85))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct Gallery: View {
    @ObservedObject var m: Studio
    let inset: CGFloat
    @AppStorage("opticalLightTable") private var lightTable = false
    @ViewState private var tab = 0
    @ViewState private var density = 1
    @ViewState private var selecting = false
    @ViewState private var renamingHeader = false
    @ViewState private var renamingRoll: FilmRoll?
    @ViewState private var showingOverrides = false
    @ViewState private var newRollIDs: [String]?
    @ViewState private var removal: [String] = []
    @ViewState private var copySyncSheetMode: ScanBatchActionKind? = nil
    @ViewState private var showAdjustSheet = false
    @ViewState private var showLightingGroupsSheet = false
    @ViewState private var showBatchExportSheet = false
    @ViewState private var activeProposal: BatchProposal? = nil
    @ViewState private var lastProposalBuilder: (() -> BatchProposal?)? = nil
    @ViewState private var matchIncludeOutput = false

    var index: LibraryIndex { m.library.index }
    var roll: FilmRoll? { m.sheet }
    var cardWidth: Double { [175.0, 235.0, 325.0][min(2, max(0, density))] }
    var frames: [String] {
        if let roll { return roll.frames.filter { tab != 2 || index.picks.contains($0) } }
        if tab == 2 { return m.library.order.filter(index.picks.contains) }
        if tab == 1 { return m.library.order }
        let members = Set(index.rolls.flatMap(\.frames))
        return m.library.order.filter { !members.contains($0) }
    }
    var selectedOrderedIDs: [String] { frames.filter(m.contactSelection.contains) }
    var activePrimaryID: String? {
        if let p = m.primaryFrameID, frames.contains(p) { return p }
        return selectedOrderedIDs.first ?? frames.first
    }
    var columns: [GridItem] { [GridItem(.adaptive(minimum: cardWidth), spacing: 18)] }
    func done() { selecting = false; m.contactSelection.removeAll() }
    private func openPreview(_ builder: @escaping () -> BatchProposal?) {
        if let p = builder() {
            lastProposalBuilder = builder
            activeProposal = p
        }
    }
    @ViewBuilder func actions(_ ids: [String]) -> some View {
        Button(Set(ids).isSubset(of: index.picks) ? "Unpick" : "Pick") { m.pickFrames(ids); done() }
        if ids.count == 1, let id = ids.first {
            Button("Set as primary") { m.primaryFrameID = id }
            Button("Pin as reference finish") { m.pinReferenceFinish(from: id) }
            Button("Copy Finish settings…") { m.primaryFrameID = id; copySyncSheetMode = .paste }
            let isProt = m.protectionPolicy.isFrameProtected(id)
            Button(isProt ? "Unprotect frame" : "Protect frame") { m.toggleFrameProtection(id) }
            Menu("Protect group") {
                ForEach(ScanFieldGroup.allCases) { grp in
                    let on = m.protectionPolicy.protectedGroups(for: id).contains(grp)
                    Button((on ? "✓ " : "") + grp.title) { m.toggleGroupProtection(grp, for: id) }
                }
            }
            Divider()
        }
        Menu("Set film") {
            ForEach(stockGroups, id: \.0) { group in
                if group.0 == "Under Review" {
                    Menu("Under Review") {
                        ForEach(underReviewSubgroups, id: \.0) { category, items in
                            Section(category.title) {
                                ForEach(items, id: \.0) { stock in
                                    Button(stock.1) { m.setFilm(stock.0, ids: ids); done() }
                                }
                            }
                        }
                    }
                } else {
                    Section(group.0) {
                        ForEach(group.1, id: \.0) { stock in
                            Button(stock.1) { m.setFilm(stock.0, ids: ids); done() }
                        }
                    }
                }
            }
            if let roll {
                Divider()
                Button("Follow roll") { m.setFilm(roll.stockID, ids: ids, individual: false); done() }
                if ids.count == 1, let id = ids.first, let frame = m.library.frames[id],
                   !frame.follows(roll), frame.edit.canBeRollStock, frame.edit.stockID != roll.stockID {
                    Button("Make \(frame.edit.stockName) roll default") {
                        m.makeRollDefault(frame.edit.stockID, for: roll, including: id)
                        done()
                    }
                }
            }
        }
        Menu("Move to") {
            Button("New roll…") { newRollIDs = ids; done() }
            ForEach(index.rolls.filter { $0.id != roll?.id }) { item in
                Button(item.name) { m.move(ids, to: item.id); done() }
            }
            Button("Singles") { m.move(ids, to: nil); done() }
        }
        Button("Remove…") { removal = ids }
    }
    var densityStepper: some View {
        HStack(spacing: 4) {
            Button { density = max(0, density - 1) } label: {
                Image(systemName: "minus").font(.caption).frame(width: 24, height: 24).contentShape(Rectangle())
            }.disabled(density <= 0).opacity(density <= 0 ? 0.35 : 1).accessibilityLabel("Smaller frames")
            ForEach(0..<3, id: \.self) { i in
                Rectangle().fill(i <= density ? accent : hairline).frame(width: 16, height: 2.5)
            }
            Button { density = min(2, density + 1) } label: {
                Image(systemName: "plus").font(.caption).frame(width: 24, height: 24).contentShape(Rectangle())
            }.disabled(density >= 2).opacity(density >= 2 ? 0.35 : 1).accessibilityLabel("Larger frames")
        }
        .help("Adjust thumbnail density")
    }
    var toolbar: some View {
        HStack(spacing: 12) {
            if let roll {
                Button { m.browse() } label: { Label("Library", systemImage: "chevron.left").lineLimit(1).fixedSize() }
                Button { renamingHeader = true } label: {
                    HStack(spacing: 6) {
                        Text(roll.name).font(.title3.bold()).lineLimit(1)
                        Image(systemName: "pencil").font(.caption).foregroundStyle(silver)
                    }.contentShape(Rectangle())
                }.help("Rename roll")
                .popover(isPresented: $renamingHeader, arrowEdge: .bottom) {
                    MacRenameRollPanel(m: m, roll: roll) { renamingHeader = false }
                }
                let rollStockName = selectableStocks.first { $0.0 == roll.stockID }?.1 ?? "Roll stock"
                let overrides = roll.frames.filter { m.library.frames[$0]?.follows(roll) == false }
                Menu {
                    ForEach(stockGroups, id: \.0) { group in
                        if group.0 == "Under Review" {
                            Menu("Under Review") {
                                ForEach(underReviewSubgroups, id: \.0) { category, items in
                                    Section(category.title) {
                                        ForEach(items, id: \.0) { stock in
                                            Button(stock.1) { m.setDefault(stock.0, roll: roll) }
                                        }
                                    }
                                }
                            }
                        } else {
                            Section(group.0) {
                                ForEach(group.1, id: \.0) { stock in
                                    Button(stock.1) { m.setDefault(stock.0, roll: roll) }
                                }
                            }
                        }
                    }
                    if !overrides.isEmpty {
                        Divider()
                        Text("\(overrides.count) individual \(overrides.count == 1 ? "override" : "overrides")")
                        Button("Apply \(rollStockName) to all frames") { m.relink(overrides, to: roll) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        StockRule(diverged: false).frame(height: 14)
                        Text(rollStockName)
                    }
                }.fixedSize().help("Change stock for frames following this roll")
                if !overrides.isEmpty {
                    Button { showingOverrides = true } label: {
                        Text("\(overrides.count) \(overrides.count == 1 ? "override" : "overrides")")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(accent.opacity(0.35), lineWidth: 0.75))
                    }
                    .popover(isPresented: $showingOverrides, arrowEdge: .bottom) {
                        MacOverridesPanel(m: m, roll: roll) { showingOverrides = false }
                    }
                }
                if let id = (roll.recent + roll.frames).first(where: { tab != 2 || index.picks.contains($0) }) {
                    Button("Resume") { m.develop(id) }
                }
            } else {
                Wordmark(size: 17)
                Button("Sample") { m.sample() }.foregroundStyle(silver)
            }
            Spacer()
            if !frames.isEmpty {
                Text("Bypass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(m.contactBypassHeld ? accent : silver)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(m.contactBypassHeld ? accent.opacity(0.20) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !m.contactBypassHeld { m.contactBypassHeld = true } }
                            .onEnded { _ in m.contactBypassHeld = false }
                    )
                    .help("Press and hold to compare neighboring frames without Finish adjustments")
            }
            if let lastUndo = m.batchUndoStack.last {
                Button { _ = m.undoLastBatch() } label: {
                    Label("Undo \(lastUndo.label)", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11))
                }.help("Undo last batch operation in one step (preserving newer unrelated edits)")
            }
            if let lastRedo = m.batchRedoStack.last {
                Button { _ = m.redoLastBatch() } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                        .font(.system(size: 11))
                }.help("Redo \(lastRedo.label)")
            }
            OpticalModeToggle(lightTable: $lightTable)
            Hairline(vertical: true).frame(height: 18)
            densityStepper
            if !frames.isEmpty {
                Button("Batch Export…") { showBatchExportSheet = true }
                    .font(.system(size: 12)).lineLimit(1).fixedSize()
            }
            Button(selecting ? "Done" : "Select") { if selecting { done() } else { selecting = true } }
                .lineLimit(1).fixedSize()
                .foregroundStyle(selecting ? OpticalPalette(lightTable: lightTable).coral : OpticalPalette(lightTable: lightTable).ink)
            Hairline(vertical: true).frame(height: 20)
            Button { m.open() } label: {
                let p = OpticalPalette(lightTable: lightTable)
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                    Text(roll == nil ? "Import" : "Add").fontWeight(.semibold)
                }
                .lineLimit(1).fixedSize()
                .foregroundStyle(p.invInk)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(p.invBg, in: RoundedRectangle(cornerRadius: 6))
            }
        }.padding(.leading, inset).padding(.trailing, 28).frame(height: 58).background(OpticalPalette(lightTable: lightTable).rail)
    }
    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Hairline()
            HStack(spacing: 22) {
                if roll == nil { tabButton(0, "Library") }
                tabButton(1, "All frames")
                tabButton(2, "Picks")
                Spacer()
                if !frames.isEmpty {
                    let ids = selectedOrderedIDs
                    let targetIDs = ids.isEmpty ? (activePrimaryID.map { [$0] } ?? []) : ids
                    let eligible = m.eligibleBatchTargets(in: targetIDs)
                    HStack(spacing: 10) {
                        if let ref = m.pinnedReference {
                            HStack(spacing: 4) {
                                Text("Ref: \(ref.title)").font(.system(size: 11)).foregroundStyle(accent).lineLimit(1)
                                Button { m.unpinReferenceFinish() } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 10)).foregroundStyle(silver)
                                }
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(accent.opacity(0.14), in: Capsule())
                        }
                        if selecting {
                            Button("Select all") { m.contactSelection = Set(frames) }
                            Text("\(ids.count) selected · \(eligible) eligible").font(.system(size: 11)).foregroundStyle(silver)
                        } else if let primary = activePrimaryID, let pf = m.library.frames[primary] {
                            Text("Primary: \(pf.url.lastPathComponent)").font(.system(size: 11)).foregroundStyle(silver).lineLimit(1)
                            Button("Develop primary") { m.develop(primary) }.font(.system(size: 11))
                        }
                        Menu("Batch Finish") {
                            if let p = activePrimaryID {
                                Button("Copy settings from primary…") { copySyncSheetMode = .paste }
                                Button("Pin primary as reference") { m.pinReferenceFinish(from: p) }
                            }
                            if m.scanClipboard != nil {
                                Button("Paste clipboard to \(targetIDs.count) frame(s)…") {
                                    openPreview { m.proposePaste(to: targetIDs) }
                                }
                            }
                            if let p = activePrimaryID, targetIDs.filter({ $0 != p }).count > 0 {
                                Button("Sync selected settings from primary…") { copySyncSheetMode = .syncSelected }
                            }
                            Button("Adjust selection (relative)…") { showAdjustSheet = true }
                                .disabled(targetIDs.isEmpty)
                            Button("Lighting groups (opt-in)…") { showLightingGroupsSheet = true }
                                .disabled(frames.isEmpty)
                            if m.pinnedReference != nil {
                                Divider()
                                Button("Match reference finish…") {
                                    matchIncludeOutput = false
                                    openPreview { m.proposeMatchReference(to: targetIDs, includeOutput: false) }
                                }
                                Button("Match reference + output choice…") {
                                    matchIncludeOutput = true
                                    openPreview { m.proposeMatchReference(to: targetIDs, includeOutput: true) }
                                }
                            }
                        }
                        .menuStyle(.borderedButton).fixedSize()
                        if selecting {
                            Group { actions(ids) }.disabled(ids.isEmpty).fixedSize()
                        }
                    }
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
                            HStack {
                                Text("Rolls").font(.title2.weight(.medium))
                                Text(String(format: "%02d", index.rolls.count))
                                    .font(.caption.monospaced()).foregroundStyle(silver)
                                Spacer()
                                Button { newRollIDs = [] } label: {
                                    Label("New roll", systemImage: "plus.square.on.square")
                                        .foregroundStyle(silver).contentShape(Rectangle())
                                }
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: max(300, cardWidth * 1.45)), spacing: 22)], spacing: 22) {
                                ForEach(index.rolls) { roll in
                                    Button { m.browse(roll.id) } label: {
                                        MacRollCover(m: m, roll: roll)
                                    }
                                    .contextMenu {
                                        Button("Rename roll…") { renamingRoll = roll }
                                    }
                                }
                            }.padding(.bottom, 12)
                        }
                        if tab == 0 && roll == nil && !frames.isEmpty {
                            if !index.rolls.isEmpty { Hairline() }
                            HStack {
                                Text("Singles").font(.title2.weight(.medium))
                                Text(String(format: "%02d", frames.count))
                                    .font(.caption.monospaced()).foregroundStyle(silver)
                                Spacer()
                                if index.rolls.isEmpty {
                                    Button { newRollIDs = [] } label: {
                                        Label("New roll", systemImage: "plus.square.on.square")
                                            .foregroundStyle(silver).contentShape(Rectangle())
                                    }
                                }
                            }
                        }
                        if frames.isEmpty && tab == 2 { Text("No picks yet").foregroundStyle(silver) }
                        LazyVGrid(columns: columns, spacing: 20) {
                            ForEach(Array(frames.enumerated()), id: \.element) { idx, id in
                                if let frame = m.library.frames[id] {
                                    let frameNumber = roll.flatMap { $0.frames.firstIndex(of: id) } ?? (tab == 1 ? m.library.owner(id)?.frames.firstIndex(of: id) : nil)
                                    card(frame, number: frameNumber ?? (roll != nil ? idx : nil))
                                }
                            }
                        }
                    }.padding(28)
                }
            }
        }
        .buttonStyle(.plain)
        .background(OpticalPalette(lightTable: lightTable).bg)
        .foregroundStyle(OpticalPalette(lightTable: lightTable).ink)
        .tint(OpticalPalette(lightTable: lightTable).coral)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .ignoresSafeArea().frame(minWidth: 1000, minHeight: 680)
        .onChange(of: m.sheetID, initial: true) { tab = roll == nil ? 0 : 1; done() }
        .background {
            // Arrow keys move Primary focus while strictly preserving selection!
            Button("Prev primary") { m.stepPrimaryFrame(by: -1, in: frames) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("Next primary") { m.stepPrimaryFrame(by: 1, in: frames) }
                .keyboardShortcut(.rightArrow, modifiers: [])
        }
        .confirmationDialog("Remove the selected frames and their edits from the library? Your original files will stay in place.",
                            isPresented: Binding(get: { !removal.isEmpty }, set: { if !$0 { removal = [] } }),
                            titleVisibility: .visible, presenting: removal) { ids in
            Button("Remove from Library", role: .destructive) { m.forget(ids); done() }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $renamingRoll) { target in
            MacRenameRollPanel(m: m, roll: target) { renamingRoll = nil }
        }
        .sheet(isPresented: Binding(get: { newRollIDs != nil }, set: { if !$0 { newRollIDs = nil } })) {
            MacNewRollSheet(m: m, initialIDs: newRollIDs ?? []) { newRollIDs = nil }
        }
        .sheet(item: $copySyncSheetMode) { mode in
            if let primary = activePrimaryID {
                MacBatchCopySyncSheet(
                    m: m, mode: mode, primaryID: primary,
                    targetIDs: selectedOrderedIDs.isEmpty ? frames : selectedOrderedIDs
                ) { prop in
                    let capturedTargets = selectedOrderedIDs.isEmpty ? frames : selectedOrderedIDs
                    lastProposalBuilder = { m.proposeSyncSelected(from: primary, to: capturedTargets, fields: ScanFieldGroup.allFields) }
                    activeProposal = prop
                }
            }
        }
        .sheet(isPresented: $showAdjustSheet) {
            let targets = selectedOrderedIDs.isEmpty ? (activePrimaryID.map { [$0] } ?? []) : selectedOrderedIDs
            MacBatchAdjustSheet(m: m, targetIDs: targets) { prop in
                lastProposalBuilder = { prop }
                activeProposal = prop
            }
        }
        .sheet(isPresented: $showLightingGroupsSheet) {
            let targets = selectedOrderedIDs.isEmpty ? frames : selectedOrderedIDs
            MacLightingGroupsSheet(m: m, frameIDs: targets)
        }
        .sheet(isPresented: $showBatchExportSheet) {
            let defaultScope: BatchExportScope = !selectedOrderedIDs.isEmpty ? .selection : (roll != nil ? .roll : (tab == 2 ? .picks : .selection))
            MacBatchExportSheet(m: m, defaultScope: defaultScope, rollOverride: roll,
                                explicitSelectionIDs: selectedOrderedIDs.isEmpty ? frames : selectedOrderedIDs)
        }
        .sheet(isPresented: Binding(get: { activeProposal != nil }, set: { if !$0 { activeProposal = nil } })) {
            if let prop = activeProposal {
                MacBatchPreviewSheet(
                    m: m,
                    proposal: Binding(
                        get: { activeProposal ?? prop },
                        set: { activeProposal = $0 }
                    ),
                    onRefresh: { lastProposalBuilder?() }
                )
            }
        }
    }
    func tabButton(_ value: Int, _ title: String) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return Button { tab = value; done() } label: {
            Text(title).fontWeight(tab == value ? .semibold : .regular)
                .foregroundStyle(tab == value ? p.ink : p.inkSecondary).frame(height: 40)
                .overlay(alignment: .bottom) { if tab == value { NavigationRule() } }
        }.accessibilityAddTraits(tab == value ? .isSelected : [])
    }
    func card(_ frame: MacFrame, number: Int? = nil) -> some View {
        let id = frame.id
        let picked = index.picks.contains(id)
        let isPrimary = activePrimaryID == id
        let isPinnedRef = m.pinnedReference?.frameID == id
        let isProtected = m.protectionPolicy.isFrameProtected(id)
            || !m.protectionPolicy.protectedGroups(for: id).isEmpty
            || (m.protectionPolicy.protectLocks && !frame.edit.locks.isEmpty)
            || (m.protectionPolicy.protectPreserveAndSilhouette && ScanBatchEngine.protectedIntents.contains(frame.edit.intent))
            || (m.protectionPolicy.protectStockOverrides && (frame.edit.virtual != nil || frame.individual))
        let isSelected = m.contactSelection.contains(id)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                m.primaryFrameID = id
                if selecting {
                    if m.contactSelection.remove(id) == nil { m.contactSelection.insert(id) }
                } else { m.develop(id) }
            } label: {
                PrintCard(frame: frame, picked: false, selected: isSelected,
                          primary: isPrimary, pinnedRef: isPinnedRef, protectedBadge: isProtected,
                          bypassScan: m.contactBypassHeld)
                    .aspectRatio(1.48, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        if selecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(isSelected ? accent : .white.opacity(0.85))
                                .shadow(color: .black.opacity(0.65), radius: 3)
                                .padding(7)
                        }
                    }
            }.contextMenu { actions([id]) }
            HStack(spacing: 6) {
                if let number {
                    Text(String(format: "%02d", number + 1))
                        .font(.caption.monospaced()).foregroundStyle(silver)
                }
                Text(frame.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                if !selecting {
                    Button { m.pickFrames([id]) } label: {
                        Image(systemName: picked ? "flag.fill" : "flag").foregroundStyle(picked ? accent : silver)
                    }
                }
            }
            Text(frame.edit.versionedName).font(.caption)
                .foregroundStyle(roll.map { !frame.follows($0) } == true ? accent : silver)
        }
    }
}

private struct MacOverridesPanel: View {
    @ObservedObject var m: Studio
    let roll: FilmRoll
    let close: () -> Void

    var body: some View {
        let currentRoll = m.library.index.rolls.first { $0.id == roll.id } ?? roll
        let stockName = selectableStocks.first { $0.0 == currentRoll.stockID }?.1 ?? currentRoll.stockID
        let list = currentRoll.frames.filter { m.library.frames[$0]?.follows(currentRoll) == false }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                StockRule(diverged: true).frame(height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Individual stocks").font(.headline)
                    Text("Roll default: \(stockName)").font(.caption).foregroundStyle(silver)
                }
                Spacer()
                Button("Done") { close() }.buttonStyle(.plain).foregroundStyle(silver)
            }
            Hairline()
            if list.isEmpty {
                Text("All frames follow \(stockName).").font(.callout).foregroundStyle(silver).padding(.vertical, 8)
            } else {
                Button {
                    m.relink(list, to: currentRoll)
                    close()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.counterclockwise")
                        Text("Apply \(stockName) to all \(list.count) \(list.count == 1 ? "override" : "overrides")")
                            .fontWeight(.medium)
                        Spacer()
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10).frame(height: 36)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(accent.opacity(0.35), lineWidth: 0.75))
                }.buttonStyle(.plain)

                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(list, id: \.self) { id in
                            if let frame = m.library.frames[id] {
                                let num = currentRoll.frames.firstIndex(of: id)
                                HStack(spacing: 10) {
                                    Button {
                                        close()
                                        m.develop(id)
                                    } label: {
                                        HStack(spacing: 10) {
                                            PrintCard(frame: frame, picked: false, selected: false, fill: true)
                                                .frame(width: 64, height: 42).clipShape(RoundedRectangle(cornerRadius: 4))
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    if let num { Text(String(format: "%02d", num + 1)).font(.caption.monospaced()).foregroundStyle(silver) }
                                                    Text(frame.edit.versionedName).font(.caption.weight(.medium)).foregroundStyle(accent)
                                                }
                                                Text(frame.url.lastPathComponent).font(.caption2).foregroundStyle(silver).lineLimit(1)
                                            }
                                            Spacer(minLength: 0)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Button("Follow roll") {
                                        m.relink([id], to: currentRoll)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10).frame(height: 28)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(hairline, lineWidth: 0.5))
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(hairline, lineWidth: 0.5))
                            }
                        }
                    }
                }.frame(maxHeight: 280)
            }
        }
        .padding(18).frame(width: 360)
        .background(FilmIdentity.panel).foregroundStyle(.white).preferredColorScheme(.dark)
        .onChange(of: list.isEmpty) { _, empty in if empty { close() } }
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
                        .keyboardShortcut(.leftArrow, modifiers: .option).disabled(i == 0).opacity(i == 0 ? 0.35 : 1)
                    Button { m.tray.toggle() } label: {
                        Text("\(i + 1) / \(roll.frames.count)").monospacedDigit().foregroundStyle(m.tray ? accent : .white)
                    }.help("Filmstrip")
                    Button { m.advance(1) } label: { Image(systemName: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: .option).disabled(i == roll.frames.count - 1).opacity(i == roll.frames.count - 1 ? 0.35 : 1)
                } else {
                    Menu {
                        Button("New roll") { m.createRoll([id]) }
                        ForEach(m.library.index.rolls) { item in Button(item.name) { m.move([id], to: item.id) } }
                    } label: { Image(systemName: "rectangle.stack.badge.plus") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Add to roll")
                }
                Button { m.pickFrames([id]) } label: {
                    let picked = m.library.index.picks.contains(id)
                    Image(systemName: picked ? "flag.fill" : "flag").foregroundStyle(picked ? accent : .white)
                }.help("Toggle pick").keyboardShortcut("f")
            }
        }
    }
}

struct Filmstrip: View {
    @ObservedObject var m: Studio

    private var sprockets: some View {
        HStack(spacing: 10) {
            ForEach(0..<32, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 9, height: 3.5)
            }
        }
        .frame(maxWidth: .infinity)
    }

    var body: some View {
        VStack(spacing: 5) {
            sprockets
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 7) {
                        ForEach(Array((m.currentRoll?.frames ?? []).enumerated()), id: \.element) { idx, id in
                            if let frame = m.library.frames[id] {
                                let active = m.currentID == id
                                Button { m.develop(id) } label: {
                                    ZStack(alignment: .bottomLeading) {
                                        PrintCard(frame: frame, picked: false, selected: false, fill: true)
                                            .frame(width: 112, height: 70)
                                            .clipped()
                                        Text(String(format: "%02dA", idx + 1))
                                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(Color(red: 1.0, green: 0.81, blue: 0.48))
                                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                                            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 2.5))
                                            .padding(4)
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if m.library.index.picks.contains(id) {
                                            Image(systemName: "flag.fill")
                                                .font(.system(size: 8.5))
                                                .foregroundStyle(FilmIdentity.signal)
                                                .padding(4)
                                        }
                                    }
                                    .overlay {
                                        if active { ProofOutline() }
                                        else { Rectangle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7) }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                                }.buttonStyle(.plain).help(frame.url.lastPathComponent).id(id)
                                    .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }
                    }.padding(.horizontal, 8)
                }.onAppear { if let id = m.currentID { proxy.scrollTo(id, anchor: .center) } }
            }
            .frame(height: 72)
            sprockets
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(red: 0.043, green: 0.043, blue: 0.055).opacity(0.92), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8))
    }
}

private struct MacRollNameField: View {
    @Binding var text: String
    var placeholder = "Roll name"
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .focused(focused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(silver.opacity(0.75))
                }.buttonStyle(.plain).help("Clear")
            }
        }
        .padding(.horizontal, 12).frame(height: 36)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(focused.wrappedValue ? accent : hairline, lineWidth: focused.wrappedValue ? 1.5 : 0.75)
        )
    }
}

private struct MacRenameRollPanel: View {
    @ObservedObject var m: Studio
    let roll: FilmRoll
    let close: () -> Void
    @ViewState private var name = ""
    @FocusState private var focused: Bool

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !clean.isEmpty && clean != roll.name }
    private var stockName: String { selectableStocks.first { $0.0 == roll.stockID }?.1 ?? roll.stockID }

    private func commit() {
        guard canSave else { return }
        m.renameRoll(roll, to: clean)
        close()
    }

    var body: some View {
        let covers = roll.frames.prefix(3).compactMap { m.library.frames[$0] }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if !covers.isEmpty {
                    HStack(spacing: 2) {
                        ForEach(covers) { frame in
                            PrintCard(frame: frame, picked: false, selected: false, fill: true)
                                .frame(width: 44, height: 34).clipped()
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(hairline, lineWidth: 0.5))
                } else {
                    StockRule(diverged: false).frame(height: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rename roll").font(.headline)
                    Text("\(roll.frames.count) \(roll.frames.count == 1 ? "frame" : "frames")  ·  \(stockName)")
                        .font(.caption.monospaced()).foregroundStyle(silver).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 5) {
                MacRollNameField(text: $name, focused: $focused, onSubmit: commit)
                if clean.isEmpty {
                    Text("Enter a name for this roll.").font(.caption).foregroundStyle(accent)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button { close() } label: {
                    Text("Cancel").foregroundStyle(silver)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Button { commit() } label: {
                    Text("Save").fontWeight(.semibold)
                        .foregroundStyle(canSave ? .black : silver.opacity(0.55))
                        .padding(.horizontal, 16).frame(height: 32)
                        .background(canSave ? accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).disabled(!canSave).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 340)
        .background(FilmIdentity.panel)
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .onAppear {
            name = roll.name
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }
}

private struct MacNewRollSheet: View {
    @ObservedObject var m: Studio
    let initialIDs: [String]
    let close: () -> Void
    @ViewState private var name = ""
    @ViewState private var stockID = "negative"
    @ViewState private var selected: Set<String> = []
    @ViewState private var showUnderReview = false
    @FocusState private var focused: Bool

    private var singles: [MacFrame] {
        let members = Set(m.library.index.rolls.flatMap(\.frames))
        return m.library.order.filter { !members.contains($0) }.compactMap { m.library.frames[$0] }
    }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCreate: Bool { !clean.isEmpty && (!initialIDs.isEmpty || !selected.isEmpty) }

    private func create() {
        guard canCreate else { return }
        let ids = initialIDs.isEmpty ? singles.map(\.id).filter(selected.contains) : initialIDs
        m.createRoll(ids, name: clean, stockID: stockID)
        close()
    }

    private func importIntoRoll() {
        m.pendingRollName = clean.isEmpty ? m.library.index.nextRollName : clean
        m.pendingRollStock = stockID
        close()
        DispatchQueue.main.async { m.open() }
    }

    private func rollStockGrid(_ items: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.0) { stock in
                let active = stock.0 == stockID
                Button { stockID = stock.0 } label: {
                    HStack(spacing: 7) {
                        Capsule().fill(active ? accent : Color.white.opacity(0.22)).frame(width: 2.5, height: 14)
                        Text(stock.1).font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .white : silver).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(active ? Color.white.opacity(0.11) : Color.white.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(active ? accent : hairline, lineWidth: active ? 1.25 : 0.5))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    var body: some View {
        let items = singles
        let allSelected = !items.isEmpty && selected.count == items.count
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                StockRule(diverged: false).frame(height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("New roll").font(.title3.weight(.semibold))
                    Text(initialIDs.isEmpty
                         ? "Name the roll, choose a default stock, and add frames."
                         : "\(initialIDs.count) \(initialIDs.count == 1 ? "photograph" : "photographs") ready to group.")
                        .font(.caption).foregroundStyle(silver)
                }
                Spacer()
            }
            .padding(20)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        SmallCap("Name")
                        MacRollNameField(text: $name, focused: $focused, onSubmit: create)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        SmallCap("Roll stock")
                        ForEach(stockGroups, id: \.0) { group in
                            let isReview = group.0 == "Under Review"
                            VStack(alignment: .leading, spacing: 6) {
                                if isReview {
                                    Button { showUnderReview.toggle() } label: {
                                        HStack {
                                            Text("\(group.0.uppercased()) (\(group.1.count))")
                                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(silver)
                                            Spacer()
                                            Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                                .font(.system(size: 10, weight: .semibold)).foregroundStyle(silver)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                } else {
                                    Text(group.0.uppercased())
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(silver)
                                }
                                if !isReview || showUnderReview {
                                    if isReview {
                                        VStack(alignment: .leading, spacing: 10) {
                                            ForEach(underReviewSubgroups, id: \.0) { category, items in
                                                VStack(alignment: .leading, spacing: 6) {
                                                    Text("\(category.title.uppercased()) (\(items.count))")
                                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                                        .foregroundStyle(silver.opacity(0.75))
                                                    rollStockGrid(items)
                                                }
                                            }
                                        }
                                    } else {
                                        rollStockGrid(group.1)
                                    }
                                }
                            }
                        }
                        Text("New imports inherit this stock. Existing singles keep their current look.")
                            .font(.caption).foregroundStyle(silver)
                    }
                    if initialIDs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            SmallCap("Import into roll")
                            Button(action: importIntoRoll) {
                                HStack(spacing: 8) {
                                    Image(systemName: "plus").foregroundStyle(accent)
                                    Text("Choose photographs…").fontWeight(.medium)
                                    Spacer()
                                }
                                .padding(.horizontal, 12).frame(height: 38)
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(hairline, lineWidth: 0.5))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    SmallCap("Or choose singles")
                                    Text(selected.isEmpty ? "\(items.count)" : "\(selected.count) of \(items.count)")
                                        .font(.caption.monospaced()).foregroundStyle(selected.isEmpty ? silver : accent)
                                    Spacer()
                                    Button(allSelected ? "Clear" : "Select all") {
                                        selected = allSelected ? [] : Set(items.map(\.id))
                                    }.buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(accent)
                                }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 10) {
                                    ForEach(items) { frame in
                                        let picked = selected.contains(frame.id)
                                        Button {
                                            if !selected.insert(frame.id).inserted { selected.remove(frame.id) }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 4) {
                                                PrintCard(frame: frame, picked: false, selected: picked)
                                                    .aspectRatio(1.48, contentMode: .fit)
                                                    .overlay(alignment: .topTrailing) {
                                                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                                            .foregroundStyle(picked ? accent : .white.opacity(0.85))
                                                            .shadow(radius: 2).padding(5)
                                                    }
                                                Text(frame.url.lastPathComponent)
                                                    .font(.caption2).foregroundStyle(picked ? .white : silver)
                                                    .lineLimit(1).truncationMode(.middle)
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            SmallCap("Included frames")
                            ScrollView(.horizontal) {
                                HStack(spacing: 8) {
                                    ForEach(initialIDs.compactMap { m.library.frames[$0] }) { frame in
                                        PrintCard(frame: frame, picked: false, selected: false, fill: true)
                                            .frame(width: 96, height: 64).clipped()
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            Hairline()
            HStack(spacing: 10) {
                Button { close() } label: {
                    Text("Cancel").foregroundStyle(silver)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Spacer()
                let count = initialIDs.isEmpty ? selected.count : initialIDs.count
                if count > 0 {
                    Text("\(count) \(count == 1 ? "frame" : "frames")")
                        .font(.caption.monospaced()).foregroundStyle(silver)
                }
                Button { create() } label: {
                    Text("Create").fontWeight(.semibold)
                        .foregroundStyle(canCreate ? .black : silver.opacity(0.55))
                        .padding(.horizontal, 18).frame(height: 34)
                        .background(canCreate ? accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).disabled(!canCreate).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: initialIDs.isEmpty && !items.isEmpty ? 560 : 380)
        .background(FilmIdentity.panel)
        .foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
        .onAppear {
            name = m.library.index.nextRollName
            stockID = initialIDs.first.flatMap { m.library.frames[$0]?.edit.stockID }
                ?? items.first?.edit.stockID
                ?? "negative"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }
}
