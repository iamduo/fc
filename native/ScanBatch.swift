import CryptoKit
import Foundation

/// Shared Mac + iPad contact-sheet batch synchronization, relative adjustment,
/// reference matching, protection mask, and single-step group undo engine.
///
/// Guarantees:
/// - Source-bound fields (exposure, Lab Tech analysis/evidence, subjects, crop,
///   RAW profile, filters, optical finish, grain seed, flags, roll membership)
///   are NEVER copied or overwritten by Scan batch actions.
/// - Slides and negatives are NEVER silently switched across material families.
/// - Previews freeze the target list and starting revisions and recheck before Apply.
/// - Commits stage as ONE undoable group operation preserving newer unrelated work.

/// Reusable local clipboard carrying selected Scan fields from one frame.
struct ScanClipboard: Codable, Equatable {
    var sourceFrameID: String
    var sourceName: String
    var sourceMaterial: String
    var sourceOutputID: String
    var fields: [String]
    var finish: ScanFinish
    var copiedAt: Date = Date()

    var includedGroupsSummary: [String] {
        let set = Set(fields)
        return ScanFieldGroup.allCases.compactMap { grp in
            let hits = grp.fields.filter { set.contains($0) }
            if hits.count == grp.fields.count { return grp.title }
            if !hits.isEmpty { return "\(grp.title) (\(hits.count)/\(grp.fields.count))" }
            return nil
        }
    }
}

/// Frozen reference finish pinned on the contact sheet for Match Reference Finish.
struct PinnedReferenceFinish: Codable, Equatable, Identifiable {
    var id: String { frameID }
    var frameID: String
    var title: String
    var material: String
    var stockName: String
    var outputID: String
    var outputLabel: String
    var finish: ScanFinish
    var pinnedAt: Date = Date()
}

enum ScanBatchActionKind: String, CaseIterable, Identifiable, Codable {
    case paste = "Paste settings"
    case syncSelected = "Sync selected settings"
    case adjustSelection = "Adjust selection"
    case matchReference = "Match reference finish"

    var id: String { rawValue }
}

/// Per-frame and default protection rules for batch transfers.
struct BatchProtectionPolicy: Codable, Equatable {
    var protectStockOverrides: Bool = true
    var protectLocks: Bool = true
    var protectPreserveAndSilhouette: Bool = true
    var protectedFrames: Set<String> = []
    /// Per-frame protected Scan field groups (e.g., protect a frame's Color while allowing Tone sync).
    var protectedGroups: [String: Set<ScanFieldGroup>] = [:]

    func isFrameProtected(_ frameID: String) -> Bool {
        protectedFrames.contains(frameID)
    }

    func protectedGroups(for frameID: String) -> Set<ScanFieldGroup> {
        protectedGroups[frameID] ?? []
    }

    mutating func toggleFrameProtection(_ frameID: String) {
        if protectedFrames.contains(frameID) { protectedFrames.remove(frameID) }
        else { protectedFrames.insert(frameID) }
    }

    mutating func toggleGroupProtection(_ group: ScanFieldGroup, for frameID: String) {
        var set = protectedGroups[frameID] ?? []
        if set.contains(group) { set.remove(group) } else { set.insert(group) }
        if set.isEmpty { protectedGroups.removeValue(forKey: frameID) }
        else { protectedGroups[frameID] = set }
    }
}

/// Platform-neutral snapshot of one contact-sheet frame for batch evaluation & revision checks.
struct BatchFrameSnapshot: Equatable, Identifiable {
    let id: String
    let title: String
    let material: String
    let stockID: String
    let stockName: String
    let outputID: String
    let outputLabel: String
    let scan: ScanFinish
    let intent: String
    let locks: [String]
    let isVirtual: Bool
    let isIndividualOverride: Bool
    /// Encoded platform `Edit` + `Decision` bytes used to compute exact revision fingerprints.
    let editData: Data
    let decisionData: Data?

    var revision: String {
        var hasher = SHA256()
        hasher.update(data: editData)
        if let d = decisionData { hasher.update(data: d) }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

struct BatchFieldLimit: Equatable, Identifiable {
    var id: String { field }
    let field: String
    let requested: Double
    let effective: Double
}

enum BatchFrameOutcome: Equatable {
    case changed
    case unchanged
    case limited
    case skipped(reason: String)

    var label: String {
        switch self {
        case .changed: return "Will update"
        case .unchanged: return "Unchanged"
        case .limited: return "Limited"
        case .skipped(let r): return "Skipped · \(r)"
        }
    }

    var isEligible: Bool {
        switch self {
        case .changed, .limited: return true
        case .unchanged, .skipped: return false
        }
    }
}

struct BatchFrameProposal: Equatable, Identifiable {
    var id: String { frameID }
    let frameID: String
    let title: String
    let stockLabel: String
    let startRevision: String
    let beforeScan: ScanFinish
    let afterScan: ScanFinish
    let beforeOutputID: String
    let afterOutputID: String
    let outcome: BatchFrameOutcome
    let protectedFields: [String]
    let limitedFields: [BatchFieldLimit]
    var excluded: Bool = false

    var willApply: Bool { !excluded && outcome.isEligible }
}

/// Frozen batch proposal ready for review, exclusion, stale-revision recheck, and atomic apply.
struct BatchProposal: Equatable {
    let action: ScanBatchActionKind
    let summaryTitle: String
    let sourceLabel: String
    let includeOutput: Bool
    var items: [BatchFrameProposal]
    var staleFrameIDs: [String] = []

    var changedCount: Int { items.filter { !$0.excluded && $0.outcome == .changed }.count }
    var limitedCount: Int { items.filter { !$0.excluded && $0.outcome == .limited }.count }
    var unchangedCount: Int { items.filter { !$0.excluded && $0.outcome == .unchanged }.count }
    var skippedCount: Int {
        items.filter {
            if case .skipped = $0.outcome { return true }
            return false
        }.count
    }
    var excludedCount: Int { items.filter(\.excluded).count }
    var applyCount: Int { items.filter(\.willApply).count }

    /// Recheck every applyable target against live snapshots before committing.
    mutating func recheckRevisions(against liveByID: [String: BatchFrameSnapshot]) -> [String] {
        var stale: [String] = []
        for item in items where item.willApply {
            guard let live = liveByID[item.frameID], live.revision == item.startRevision else {
                stale.append(item.frameID)
                continue
            }
        }
        staleFrameIDs = stale
        return stale
    }
}

/// One frame's reversible edit record inside a single-step group undo operation.
struct BatchUndoFrameDelta: Codable, Equatable {
    let frameID: String
    let title: String
    let beforeEditData: Data
    let beforeDecisionData: Data?
    let beforeRevision: String
    let afterEditData: Data
    let afterDecisionData: Data?
    let afterRevision: String
    let summary: String
}

/// Per-frame audit trail retained for every committed batch operation.
struct BatchAuditRecord: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var timestamp: Date = Date()
    var actionTitle: String
    var sourceLabel: String
    var affectedFrames: Int
    var frameSummaries: [String: String]
}

/// Atomic group operation that undoes and redoes in ONE step while preserving newer unrelated work.
struct BatchUndoOperation: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var timestamp: Date = Date()
    var label: String
    var deltas: [BatchUndoFrameDelta]
    var audit: BatchAuditRecord
}

/// Shared evaluation engine for Copy/Paste, Sync Selected, Relative Adjust, and Match Reference Finish.
enum ScanBatchEngine {
    static let protectedIntents: Set<String> = ["preserve", "silhouette"]
    static let negativeOutputs: Set<String> = ["endura", "crystal_archive", "kodak_2383", "lab_scan_m", "drum_scan"]

    static func evaluate(
        action: ScanBatchActionKind,
        targets: [BatchFrameSnapshot],
        policy: BatchProtectionPolicy,
        sourceLabel: String,
        sourceScan: ScanFinish? = nil,
        sourceMaterial: String? = nil,
        sourceOutputID: String? = nil,
        fields: [String]? = nil,
        deltas: [String: Double]? = nil,
        includeOutput: Bool = false
    ) -> BatchProposal {
        let selectedFields = fields.map { f in f.filter { ScanFieldGroup.allFieldSet.contains($0) } }
            ?? ScanFieldGroup.allFields
        var items: [BatchFrameProposal] = []

        for target in targets {
            if let reason = skipReason(
                for: target,
                policy: policy,
                requireMaterialMatch: action == .matchReference ? sourceMaterial : nil
            ) {
                items.append(BatchFrameProposal(
                    frameID: target.id,
                    title: target.title,
                    stockLabel: "\(target.stockName) · \(target.outputLabel)",
                    startRevision: target.revision,
                    beforeScan: target.scan,
                    afterScan: target.scan,
                    beforeOutputID: target.outputID,
                    afterOutputID: target.outputID,
                    outcome: .skipped(reason: reason),
                    protectedFields: [],
                    limitedFields: []
                ))
                continue
            }

            let blockedGroups = policy.protectedGroups(for: target.id)
            let blockedFields = Set(blockedGroups.flatMap(\.fields))
            var next = target.scan
            var nextOutput = target.outputID
            var protectedHit: [String] = []
            var limited: [BatchFieldLimit] = []

            switch action {
            case .paste, .syncSelected, .matchReference:
                guard let src = sourceScan else { break }
                let applyFields = (action == .matchReference) ? ScanFieldGroup.allFields : selectedFields
                for f in applyFields {
                    if blockedFields.contains(f) {
                        protectedHit.append(f)
                        continue
                    }
                    if let v = src.fieldValue(f) {
                        next.setFieldValue(v, for: f)
                    }
                }
                if action == .matchReference, includeOutput, let srcOut = sourceOutputID,
                   target.material == "negative", negativeOutputs.contains(srcOut) {
                    nextOutput = srcOut
                }

            case .adjustSelection:
                for (f, delta) in (deltas ?? [:]) {
                    guard ScanFieldGroup.allFieldSet.contains(f), delta.isFinite, abs(delta) > 1e-9 else { continue }
                    if blockedFields.contains(f) {
                        protectedHit.append(f)
                        continue
                    }
                    guard let base = target.scan.fieldValue(f),
                          let bounds = ScanFieldGroup.bounds(for: f) else { continue }
                    let req = base + delta
                    let eff = min(bounds.upperBound, max(bounds.lowerBound, req))
                    if abs(eff - req) > 1e-6 {
                        limited.append(BatchFieldLimit(field: f, requested: req, effective: eff))
                    }
                    next.setFieldValue(eff, for: f)
                }
            }

            enforceBoundaries(&next)
            let changed = (next != target.scan) || (nextOutput != target.outputID)
            let outcome: BatchFrameOutcome = !changed ? .unchanged : (limited.isEmpty ? .changed : .limited)

            items.append(BatchFrameProposal(
                frameID: target.id,
                title: target.title,
                stockLabel: "\(target.stockName) · \(target.outputLabel)",
                startRevision: target.revision,
                beforeScan: target.scan,
                afterScan: next,
                beforeOutputID: target.outputID,
                afterOutputID: nextOutput,
                outcome: outcome,
                protectedFields: protectedHit,
                limitedFields: limited
            ))
        }

        return BatchProposal(
            action: action,
            summaryTitle: action.rawValue,
            sourceLabel: sourceLabel,
            includeOutput: includeOutput,
            items: items
        )
    }

    static func skipReason(
        for target: BatchFrameSnapshot,
        policy: BatchProtectionPolicy,
        requireMaterialMatch: String?
    ) -> String? {
        if !ScanSupport.canOpenScanWorkspace(material: target.material) {
            return "\(target.stockName) does not support Finish"
        }
        if target.material == "reversal" && target.outputID == "lightbox" {
            return "Slide is on untouched Lightbox"
        }
        if let reqMat = requireMaterialMatch, reqMat != target.material {
            return "Incompatible material (\(target.material) vs \(reqMat))"
        }
        if policy.isFrameProtected(target.id) {
            return "Frame is protected"
        }
        if policy.protectStockOverrides && (target.isVirtual || target.isIndividualOverride) {
            return "Custom or override stock protected"
        }
        if policy.protectLocks && !target.locks.isEmpty {
            return "Locked edit protected"
        }
        if policy.protectPreserveAndSilhouette && protectedIntents.contains(target.intent) {
            return "\(target.intent.capitalized) intent protected"
        }
        return nil
    }

    static func enforceBoundaries(_ s: inout ScanFinish) {
        if s.black_clip >= s.white_clip - 1.0 {
            s.black_clip = max(0.0, min(s.black_clip, s.white_clip - 1.0))
        }
        if s.blacks >= s.whites - 1.0 {
            s.blacks = max(0.0, min(s.blacks, s.whites - 1.0))
        }
        if s.shadow_end >= s.highlight_start - 0.05 {
            let mid = 0.5 * (s.shadow_end + s.highlight_start)
            s.shadow_end = max(0.10, min(0.55, mid - 0.025))
            s.highlight_start = max(0.45, min(0.90, mid + 0.025))
        }
    }

    /// Count eligible targets (excluding the optional primary frame if requested).
    static func eligibleTargetCount(
        in targets: [BatchFrameSnapshot],
        policy: BatchProtectionPolicy,
        excludingFrameID: String? = nil,
        requireMaterialMatch: String? = nil
    ) -> Int {
        targets.filter { t in
            if let ex = excludingFrameID, t.id == ex { return false }
            return skipReason(for: t, policy: policy, requireMaterialMatch: requireMaterialMatch) == nil
        }.count
    }
}
