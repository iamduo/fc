import SwiftUI

extension FilmRoll {
    var stockIndex: Int { Catalog.shared.stocks.firstIndex { $0.id == stockID } ?? 0 }
    var stockName: String { Catalog.shared.stocks[stockIndex].name }

    func follows(_ session: Session) -> Bool {
        session.edit.canBeRollStock && session.edit.individualStock != true && session.edit.index == stockIndex
    }
}

@MainActor @Observable final class PhotoLibrary {
    enum Tab: String, CaseIterable { case library = "Library", all = "All frames", picks = "Picks" }
    private(set) var index = LibraryIndex()
    private(set) var sessions: [Session] = []
    private(set) var byID: [String: Session] = [:]
    private(set) var membership: [String: String] = [:]
    private(set) var sheetID: String?
    private(set) var opened: Session?
    var returnTo: String?
    var tab = Tab.library { didSet { returnTo = nil } }
    var onlyPicks = false { didSet { returnTo = nil } }
    var issue: String?
    private let file: URL
    let proofStore: ProofStore
    let presetStore: PresetStore

    // Milestone 7: Contact-sheet state, clipboard, reference finish, protection policy, and group undo
    var primaryFrameID: String?
    var selectedIDs: Set<String> = []
    var pinnedReference: PinnedReferenceFinish?
    var clipboard: ScanClipboard?
    var protectionPolicy: BatchProtectionPolicy {
        didSet {
            if protectionPolicy != oldValue { persistProtectionPolicy() }
        }
    }
    private(set) var batchUndoStack: [BatchUndoOperation] = []
    private(set) var batchRedoStack: [BatchUndoOperation] = []
    private(set) var batchAuditLog: [BatchAuditRecord] = []
    var contactBypassHeld: Bool = false
    /// Optional commit validator hook used in tests to exercise atomic rollback on write failures.
    var batchWriteValidator: ((Session, Edit) throws -> Void)?

    private var protectionFile: URL {
        file.deletingLastPathComponent().appendingPathComponent("batch-protection-v1.json")
    }

    init(file: URL = Frame.root.appendingPathComponent("library-v1.json"),
         proofStore: ProofStore = .shared,
         presetStore: PresetStore = .shared) {
        self.file = file
        self.proofStore = proofStore
        self.presetStore = presetStore
        let policyURL = file.deletingLastPathComponent().appendingPathComponent("batch-protection-v1.json")
        if let data = try? Data(contentsOf: policyURL),
           let saved = try? JSONDecoder().decode(BatchProtectionPolicy.self, from: data) {
            self.protectionPolicy = saved
        } else {
            self.protectionPolicy = BatchProtectionPolicy()
        }
    }

    func persistProtectionPolicy() {
        do {
            try FileManager.default.createDirectory(
                at: protectionFile.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(protectionPolicy).write(to: protectionFile, options: .atomic)
        } catch {
            issue = "Could not save batch protection settings. " + error.localizedDescription
        }
    }

    func recordCommittedBatch(_ operation: BatchUndoOperation) {
        batchUndoStack.append(operation)
        if batchUndoStack.count > 40 { batchUndoStack.removeFirst() }
        batchRedoStack.removeAll()
        batchAuditLog.insert(operation.audit, at: 0)
        if batchAuditLog.count > 80 { batchAuditLog.removeLast() }
    }

    func popBatchUndoOperation() -> BatchUndoOperation? {
        batchUndoStack.popLast()
    }

    func pushBatchUndoOperation(_ operation: BatchUndoOperation) {
        batchUndoStack.append(operation)
    }

    func popBatchRedoOperation() -> BatchUndoOperation? {
        batchRedoStack.popLast()
    }

    func pushBatchRedoOperation(_ operation: BatchUndoOperation) {
        batchRedoStack.append(operation)
    }

    var rolls: [FilmRoll] { index.rolls }
    var singles: [Session] { sessions.filter { membership[$0.id] == nil } }
    var sheet: FilmRoll? { rolls.first { $0.id == sheetID } }
    var editorRoll: FilmRoll? { opened.flatMap { owner($0) } }
    func owner(_ s: Session) -> FilmRoll? {
        guard let id = membership[s.id] else { return nil }
        return rolls.first { $0.id == id }
    }
    func members(_ roll: FilmRoll) -> [Session] { roll.frames.compactMap { byID[$0] } }
    func resume(_ roll: FilmRoll) -> Session? {
        let id = (roll.recent + roll.frames).first { !onlyPicks || index.picks.contains($0) }
        return id.flatMap { byID[$0] }
    }

    func load(_ frames: [Frame]) throws {
        var next = LibraryIndex()
        if FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            do {
                next = try JSONDecoder().decode(LibraryIndex.self, from: data)
            } catch {
                let backup = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".backup")
                try FileManager.default.moveItem(at: file, to: backup)
                issue = "The roll index couldn’t be read. A backup was kept. Your photographs and edits are available in Singles."
            }
        }
        sessions = frames.map { frame in
            Session(frame,
                    savedData: Session.testing ? nil : UserDefaults.standard.data(forKey: frame.editKey),
                    proofStore: proofStore)
        }
        byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let validIDs = Set(byID.keys)
        selectedIDs.formIntersection(validIDs)
        if let pid = primaryFrameID, !validIDs.contains(pid) { primaryFrameID = nil }
        if let ref = pinnedReference, !validIDs.contains(ref.frameID) { pinnedReference = nil }
        next.reconcile(validIDs)
        install(next)
    }

    private func install(_ next: LibraryIndex) {
        if next.rolls != index.rolls {
            membership = Dictionary(uniqueKeysWithValues: next.rolls.flatMap { roll in
                roll.frames.map { ($0, roll.id) }
            })
        }
        index = next
    }

    @discardableResult private func save(_ next: LibraryIndex) -> Bool {
        do {
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
            install(next)
            return true
        } catch {
            issue = "Could not save the Library. " + error.localizedDescription
            return false
        }
    }

    func open(_ session: Session) {
        primaryFrameID = session.id
        if let id = membership[session.id], let i = rolls.firstIndex(where: { $0.id == id }),
           rolls[i].recent.first != session.id {
            var next = index
            next.rolls[i].remember(session.id)
            save(next)
        }
        opened = session
    }

    func close() {
        returnTo = opened?.id
        opened = nil
    }

    func browse(_ roll: FilmRoll? = nil) {
        sheetID = roll?.id
        onlyPicks = false
        opened = nil
    }

    func flag(_ ids: Set<String>, on: Bool) {
        var next = index
        if on { next.picks.formUnion(ids) } else { next.picks.subtract(ids) }
        save(next)
    }

    func toggle(_ s: Session) { flag([s.id], on: !index.picks.contains(s.id)) }

    func rename(_ roll: FilmRoll, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = rolls.firstIndex(where: { $0.id == roll.id }) else { return }
        var next = index
        next.rolls[i].name = clean
        save(next)
    }

    var nextName: String { index.nextRollName }

    // Only new imports inherit a different film automatically. Existing
    // singles keep their developed appearance when joining another shoot.
    func group(_ photos: [Session], into target: FilmRoll? = nil, name: String? = nil,
               stockID: String? = nil, fresh: Set<String> = []) {
        var seen = Set<String>()
        let items = photos.filter { membership[$0.id] == nil && seen.insert($0.id).inserted }
        guard let first = items.first else { return }
        var next = index
        let i: Int
        if let target {
            guard let found = rolls.firstIndex(where: { $0.id == target.id }) else { return }
            i = found
        } else {
            i = 0
            let chosenStock = stockID.flatMap { id in Catalog.shared.stocks.contains { $0.id == id } ? id : nil } ?? first.stock.id
            next.rolls.insert(FilmRoll(id: UUID().uuidString, name: name ?? nextName,
                                       created: Date(), stockID: chosenStock), at: 0)
        }
        next.rolls[i].frames.append(contentsOf: items.map(\.id))
        next.rolls[i].remember(first.id)
        let roll = next.rolls[i]
        guard save(next) else { return }
        for item in items {
            if fresh.contains(item.id) {
                item.useStock(roll.stockIndex, individual: false)
            } else if item.edit.virtual == nil && item.edit.index != roll.stockIndex {
                item.update { $0.individualStock = true }
            }
        }
        tab = .library
        browse(roll)
    }

    func separate(_ ids: Set<String>) {
        var next = index
        next.reconcile(Set(byID.keys).subtracting(ids))
        next.picks = index.picks
        guard save(next) else { return }
        tab = .library
        browse()
    }

    func setDefault(_ stock: Int, for roll: FilmRoll, applyToAll: Bool = false) {
        guard let i = rolls.firstIndex(where: { $0.id == roll.id }) else { return }
        let targets = applyToAll ? members(rolls[i]) : members(rolls[i]).filter(rolls[i].follows)
        if rolls[i].stockIndex != stock {
            var next = index
            next.rolls[i].stockID = Catalog.shared.stocks[stock].id
            guard save(next) else { return }
        }
        for s in targets { s.useStock(stock, individual: false) }
    }

    func relink(_ sessions: [Session], to roll: FilmRoll) {
        guard let current = rolls.first(where: { $0.id == roll.id }) else { return }
        for s in sessions where membership[s.id] == current.id && !current.follows(s) {
            s.useStock(current.stockIndex, individual: false)
        }
    }

    func makeRollDefault(_ stock: Int, for roll: FilmRoll, including session: Session? = nil) {
        guard let current = rolls.first(where: { $0.id == roll.id }) else { return }
        setDefault(stock, for: current)
        if let session, membership[session.id] == current.id {
            session.useStock(stock, individual: false)
        }
    }

    func reset(_ s: Session) {
        let stock = owner(s)?.stockIndex ?? 0
        s.update {
            $0 = .fresh(for: s.frame)
            $0.selectStock(stock)
        }
    }

    func removeLocalCopy(_ s: Session) {
        guard !s.frame.example else { return }
        do {
            try FileManager.default.removeItem(at: s.frame.folder)
            UserDefaults.standard.removeObject(forKey: s.frame.editKey)
            proofStore.removeFrame(frameID: s.id)
            sessions.removeAll { $0.id == s.id }
            byID[s.id] = nil
            selectedIDs.remove(s.id)
            if primaryFrameID == s.id { primaryFrameID = nil }
            if pinnedReference?.frameID == s.id { pinnedReference = nil }
            protectionPolicy.protectedFrames.remove(s.id)
            protectionPolicy.protectedGroups.removeValue(forKey: s.id)
            var next = index
            next.reconcile(Set(byID.keys))
            if !save(next) { install(next) }
            if sheet == nil { browse() }
            Task {
                await ContactCache.shared.remove(s.frame)
                await Darkroom.shared.removeCached(s.frame)
            }
        } catch { issue = error.localizedDescription }
    }

    func finishImport(_ incoming: [Session], fresh: Set<String>, target: FilmRoll?,
                      rollName: String? = nil, stockID: String? = nil) {
        var seen = Set<String>()
        let items = incoming.filter { seen.insert($0.id).inserted }
        guard let first = items.first else { return }
        // Publish the batch once. Otherwise the visible Singles grid can
        // start a second RAW decode while import is preparing its preview.
        let additions = items.filter { byID[$0.id] == nil }
        sessions.insert(contentsOf: additions.reversed(), at: 0)
        for item in additions { byID[item.id] = item }
        if target == nil && rollName == nil && items.count == 1 {
            open(first)
            return
        }
        let eligible = items.filter { membership[$0.id] == nil }
        if !eligible.isEmpty { group(eligible, into: target, name: rollName, stockID: stockID, fresh: fresh) }
        else if let target { browse(target) }
        else if let roll = owner(first) { browse(roll) }
        let skipped = items.filter { membership[$0.id] != nil && membership[$0.id] != sheetID }
        if !skipped.isEmpty {
            issue = "Already in another roll. Move those photographs to Singles first to regroup them."
        }
    }
}

extension Session {
    func useStock(_ index: Int, individual: Bool) {
        update {
            $0.selectStock(index)
            $0.virtual = nil
            $0.individualStock = individual ? true : nil
        }
    }
}
