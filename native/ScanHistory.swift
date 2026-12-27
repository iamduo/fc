import Foundation

/// Comparison layouts for Pin & Compare across history steps, named proofs, or another frame.
enum ProofCompareLayout: String, CaseIterable, Identifiable, Codable {
    case sideBySide = "Side by side"
    case stacked = "Stacked"
    case wipe = "Wipe"

    var id: String { rawValue }
}

/// Availability diagnostic when reproducing a saved proof or history snapshot.
enum ProofAvailability: Equatable {
    case available
    case unavailable(reason: String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var reason: String? {
        if case .unavailable(let r) = self { return r }
        return nil
    }
}

/// One persisted committed edit step for a frame.
/// Continuous drags sharing the same `coalesceKey` within `coalesceWindow` collapse into one entry.
struct FrameHistoryEntry: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var timestamp: Date = Date()
    var label: String
    var coalesceKey: String? = nil
    var stockID: String
    var stockName: String
    var outputID: String
    var outputLabel: String
    var hasScan: Bool
    var variantID: String? = nil
    var virtualFingerprint: String? = nil
    /// JSON-encoded platform `Edit` snapshot (Mac or iPad).
    var editData: Data
    /// Optional frozen Lab Tech decision JSON so restoration matches the original metered proof.
    var decisionData: Data? = nil

    func availability(
        originalExists: Bool,
        knownStockIDs: Set<String>,
        availableVariants: Set<String>
    ) -> ProofAvailability {
        if !originalExists {
            return .unavailable(reason: "Original photograph file is missing or unreachable.")
        }
        if virtualFingerprint == nil && !knownStockIDs.contains(stockID) {
            return .unavailable(reason: "Film stock ‘\(stockName)’ (\(stockID)) is unavailable in this installation.")
        }
        if let v = variantID, !v.isEmpty, !availableVariants.contains(v) {
            return .unavailable(reason: "Required stock variant pack ‘\(v)’ is unavailable.")
        }
        return .available
    }
}

/// Explicit frozen proof snapshot for one photograph. Kept until explicitly removed.
struct NamedProof: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var created: Date = Date()
    var modified: Date = Date()
    var schemaVersion: Int
    var sourceName: String
    var stockID: String
    var stockName: String
    var outputID: String
    var outputLabel: String
    var hasScan: Bool
    var variantID: String? = nil
    var virtualFingerprint: String? = nil
    /// JSON-encoded platform `Edit` snapshot (fully self-contained; deleting a preset never affects it).
    var editData: Data
    /// Frozen Lab Tech decision JSON captured when the proof was saved.
    var decisionData: Data? = nil

    func availability(
        originalExists: Bool,
        knownStockIDs: Set<String>,
        availableVariants: Set<String>
    ) -> ProofAvailability {
        if !originalExists {
            return .unavailable(reason: "Original photograph ‘\(sourceName)’ is missing or unreachable.")
        }
        if virtualFingerprint == nil && !knownStockIDs.contains(stockID) {
            return .unavailable(reason: "Film stock ‘\(stockName)’ (\(stockID)) is unavailable.")
        }
        if let v = variantID, !v.isEmpty, !availableVariants.contains(v) {
            return .unavailable(reason: "Required stock variant pack ‘\(v)’ is unavailable.")
        }
        return .available
    }
}

/// Per-frame persisted history + named proofs container.
struct FrameHistoryRecord: Codable, Equatable {
    static let maxRecentEntries = 64
    static let dragCoalesceWindow: TimeInterval = 2.5

    var entries: [FrameHistoryEntry] = []
    var proofs: [NamedProof] = []

    /// Append a committed edit step, collapsing continuous drags with the same `coalesceKey`.
    mutating func record(_ entry: FrameHistoryEntry) {
        if let last = entries.first, last.editData == entry.editData && last.decisionData == entry.decisionData {
            return
        }
        if let key = entry.coalesceKey, !key.isEmpty,
           let last = entries.first,
           last.coalesceKey == key,
           entry.timestamp.timeIntervalSince(last.timestamp) <= Self.dragCoalesceWindow {
            entries[0] = entry
        } else {
            entries.insert(entry, at: 0)
            if entries.count > Self.maxRecentEntries {
                entries.removeLast(entries.count - Self.maxRecentEntries)
            }
        }
    }

    func uniqueProofName(for proposed: String, excludingID: String? = nil) -> String {
        let clean = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = clean.isEmpty ? "Proof" : clean
        let taken = Set(proofs.filter { $0.id != excludingID }.map { $0.name.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while true {
            let candidate = "\(base) (\(n))"
            if !taken.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }

    @discardableResult
    mutating func addProof(_ proof: NamedProof) -> NamedProof {
        var copy = proof
        copy.name = uniqueProofName(for: copy.name)
        proofs.insert(copy, at: 0)
        return copy
    }

    mutating func renameProof(id: String, to newName: String) {
        guard let i = proofs.firstIndex(where: { $0.id == id }) else { return }
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        proofs[i].name = uniqueProofName(for: clean, excludingID: id)
        proofs[i].modified = Date()
    }

    @discardableResult
    mutating func duplicateProof(id: String) -> NamedProof? {
        guard let src = proofs.first(where: { $0.id == id }) else { return nil }
        var dup = src
        dup.id = UUID().uuidString
        dup.name = uniqueProofName(for: "\(src.name) copy")
        dup.created = Date()
        dup.modified = dup.created
        proofs.insert(dup, at: 0)
        return dup
    }

    mutating func deleteProof(id: String) {
        proofs.removeAll { $0.id == id }
    }
}

/// Persistent multi-frame store for recent history and named proofs.
struct ProofHistoryStore: Codable, Equatable {
    var schema: Int = 1
    var frames: [String: FrameHistoryRecord] = [:]

    func record(for frameID: String) -> FrameHistoryRecord {
        frames[frameID] ?? FrameHistoryRecord()
    }

    mutating func appendHistory(frameID: String, entry: FrameHistoryEntry) {
        var rec = frames[frameID] ?? FrameHistoryRecord()
        rec.record(entry)
        frames[frameID] = rec
    }

    @discardableResult
    mutating func saveProof(frameID: String, proof: NamedProof) -> NamedProof {
        var rec = frames[frameID] ?? FrameHistoryRecord()
        let saved = rec.addProof(proof)
        frames[frameID] = rec
        return saved
    }

    mutating func renameProof(frameID: String, id: String, to name: String) {
        frames[frameID]?.renameProof(id: id, to: name)
    }

    @discardableResult
    mutating func duplicateProof(frameID: String, id: String) -> NamedProof? {
        guard var rec = frames[frameID] else { return nil }
        let dup = rec.duplicateProof(id: id)
        frames[frameID] = rec
        return dup
    }

    mutating func deleteProof(frameID: String, id: String) {
        frames[frameID]?.deleteProof(id: id)
    }

    mutating func removeFrame(frameID: String) {
        frames.removeValue(forKey: frameID)
    }

    static func defaultURL(appFolder: String) -> URL {
        URL.applicationSupportDirectory
            .appendingPathComponent(appFolder, isDirectory: true)
            .appendingPathComponent("proof-history-v1.json")
    }

    static func load(from url: URL) -> ProofHistoryStore {
        guard let data = try? Data(contentsOf: url),
              let store = try? JSONDecoder().decode(ProofHistoryStore.self, from: data) else {
            return ProofHistoryStore()
        }
        return store
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}

/// Active pinned comparison baseline shown beside the working image.
/// Never modified when the photographer edits the working photograph.
struct PinnedProofRef: Equatable, Identifiable {
    enum SourceKind: String, Equatable {
        case namedProof = "Named proof"
        case historyStep = "History"
        case otherFrame = "Other frame"
    }

    let id: String
    let kind: SourceKind
    let frameID: String
    let title: String
    let subtitle: String
    let editData: Data
    let decisionData: Data?
    /// True when the pinned reference has the same original frame & crop (linked zoom/pan eligible).
    let sameComposition: Bool
}
