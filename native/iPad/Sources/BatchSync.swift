import SwiftUI

enum BatchCommitError: LocalizedError, Equatable {
    case staleRevisions([String])
    case encodingFailed(String)
    case missingFrame(String)
    case commitFailed(String)

    var errorDescription: String? {
        switch self {
        case .staleRevisions(let ids):
            let noun = ids.count == 1 ? "1 frame changed" : "\(ids.count) frames changed"
            return "\(noun) during review. Refresh the preview before applying."
        case .encodingFailed(let title):
            return "Could not capture edit snapshot for ‘\(title)’."
        case .missingFrame(let id):
            return "Frame ‘\(id)’ is no longer available in the library."
        case .commitFailed(let message):
            return "Batch update failed and was rolled back: \(message)"
        }
    }
}

struct BatchReviewSession: Identifiable {
    let id = UUID()
    var proposal: BatchProposal
    let refresh: () -> BatchProposal?
}

// MARK: - PhotoLibrary Milestone 7 Batch Engine Integration

extension PhotoLibrary {
    var primarySession: Session? {
        primaryFrameID.flatMap { byID[$0] }
    }

    func setPrimary(_ id: String?) {
        if let id {
            if byID[id] != nil { primaryFrameID = id }
        } else {
            primaryFrameID = nil
        }
    }

    /// Moves the primary frame within `ordered` while preserving `selectedIDs`.
    @discardableResult
    func movePrimary(by step: Int, in ordered: [Session]) -> Session? {
        guard !ordered.isEmpty else { return nil }
        let currentIndex = primaryFrameID.flatMap { pid in ordered.firstIndex { $0.id == pid } } ?? 0
        let nextIndex = max(0, min(ordered.count - 1, currentIndex + step))
        let target = ordered[nextIndex]
        primaryFrameID = target.id
        return target
    }

    func ensurePrimary(in ordered: [Session]) {
        guard !ordered.isEmpty else { return }
        if let pid = primaryFrameID, ordered.contains(where: { $0.id == pid }) { return }
        primaryFrameID = ordered.first?.id
    }

    func toggleFrameProtection(_ frameID: String) {
        var policy = protectionPolicy
        policy.toggleFrameProtection(frameID)
        protectionPolicy = policy
    }

    func toggleGroupProtection(_ group: ScanFieldGroup, for frameID: String) {
        var policy = protectionPolicy
        policy.toggleGroupProtection(group, for: frameID)
        protectionPolicy = policy
    }

    func batchSnapshot(for session: Session) -> BatchFrameSnapshot {
        let edit = session.edit
        let decision = session.activeDecision
        let editData = (try? ProofCoding.encodeEdit(edit)) ?? Data()
        let decisionData = decision.flatMap { try? ProofCoding.encodeDecision($0) }
        let isOverride: Bool = {
            if let roll = owner(session) {
                return !roll.follows(session)
            }
            return edit.individualStock == true || edit.stockVariant != nil
        }()
        return BatchFrameSnapshot(
            id: session.id,
            title: session.frame.name,
            material: edit.scanMaterial,
            stockID: edit.parentStock.id,
            stockName: edit.stockName,
            outputID: edit.scanOutputID,
            outputLabel: edit.outputCaption,
            scan: edit.activeScan ?? .identity,
            intent: edit.intent.rawValue,
            locks: edit.pins.map(\.id).sorted(),
            isVirtual: edit.virtual != nil,
            isIndividualOverride: isOverride,
            editData: editData,
            decisionData: decisionData
        )
    }

    private func orderedSnapshots(for ids: [String]) -> [BatchFrameSnapshot] {
        var seen = Set<String>()
        return ids.compactMap { id in
            guard seen.insert(id).inserted, let session = byID[id] else { return nil }
            return batchSnapshot(for: session)
        }
    }

    func eligibleTargetCount(
        in ids: [String],
        excludingFrameID: String? = nil,
        requireMaterialMatch: String? = nil
    ) -> Int {
        ScanBatchEngine.eligibleTargetCount(
            in: orderedSnapshots(for: ids),
            policy: protectionPolicy,
            excludingFrameID: excludingFrameID,
            requireMaterialMatch: requireMaterialMatch
        )
    }

    func isEffectivelyProtected(_ session: Session) -> Bool {
        let snap = batchSnapshot(for: session)
        if ScanBatchEngine.skipReason(for: snap, policy: protectionPolicy, requireMaterialMatch: nil) != nil {
            return true
        }
        return !protectionPolicy.protectedGroups(for: session.id).isEmpty
    }

    func protectionBadgeReason(for session: Session) -> String? {
        let snap = batchSnapshot(for: session)
        if let skip = ScanBatchEngine.skipReason(for: snap, policy: protectionPolicy, requireMaterialMatch: nil) {
            return skip
        }
        let groups = protectionPolicy.protectedGroups(for: session.id)
        if !groups.isEmpty {
            let names = ScanFieldGroup.allCases.filter { groups.contains($0) }.map(\.title)
            return "Protected groups: \(names.joined(separator: ", "))"
        }
        return nil
    }

    func copyScanSettings(from session: Session, fields: [String]) {
        guard session.edit.supportsScan else {
            issue = "Select a Scan-compatible photograph to copy Scan settings."
            return
        }
        let chosen = Set(fields.filter { ScanFieldGroup.allFieldSet.contains($0) })
        let ordered = ScanFieldGroup.allFields.filter { chosen.contains($0) }
        guard !ordered.isEmpty else { return }
        clipboard = ScanClipboard(
            sourceFrameID: session.id,
            sourceName: session.frame.name,
            sourceMaterial: session.edit.scanMaterial,
            sourceOutputID: session.edit.scanOutputID,
            fields: ordered,
            finish: session.edit.activeScan ?? .identity
        )
    }

    func pinReferenceFinish(from session: Session) {
        guard session.edit.supportsScan else {
            issue = "Only a Scan-compatible photograph can be pinned as a reference finish."
            return
        }
        pinnedReference = PinnedReferenceFinish(
            frameID: session.id,
            title: session.frame.name,
            material: session.edit.scanMaterial,
            stockName: session.edit.stockName,
            outputID: session.edit.scanOutputID,
            outputLabel: session.edit.outputCaption,
            finish: session.edit.activeScan ?? .identity
        )
    }

    func unpinReferenceFinish() {
        pinnedReference = nil
    }

    func proposePaste(to targetIDs: [String]) -> BatchProposal? {
        guard let clip = clipboard else { return nil }
        return ScanBatchEngine.evaluate(
            action: .paste,
            targets: orderedSnapshots(for: targetIDs),
            policy: protectionPolicy,
            sourceLabel: clip.sourceName,
            sourceScan: clip.finish,
            sourceMaterial: clip.sourceMaterial,
            sourceOutputID: clip.sourceOutputID,
            fields: clip.fields,
            includeOutput: false
        )
    }

    func proposeSyncSelected(from primaryID: String, to targetIDs: [String], fields: [String]) -> BatchProposal? {
        guard let primary = byID[primaryID], primary.edit.supportsScan else { return nil }
        let chosen = Set(fields.filter { ScanFieldGroup.allFieldSet.contains($0) })
        let orderedFields = ScanFieldGroup.allFields.filter { chosen.contains($0) }
        guard !orderedFields.isEmpty else { return nil }
        let filteredTargets = targetIDs.filter { $0 != primaryID }
        return ScanBatchEngine.evaluate(
            action: .syncSelected,
            targets: orderedSnapshots(for: filteredTargets),
            policy: protectionPolicy,
            sourceLabel: primary.frame.name,
            sourceScan: primary.edit.activeScan ?? .identity,
            sourceMaterial: primary.edit.scanMaterial,
            sourceOutputID: primary.edit.scanOutputID,
            fields: orderedFields,
            includeOutput: false
        )
    }

    func proposeAdjustSelection(
        targetIDs: [String],
        deltas: [String: Double],
        sourceLabel: String
    ) -> BatchProposal {
        ScanBatchEngine.evaluate(
            action: .adjustSelection,
            targets: orderedSnapshots(for: targetIDs),
            policy: protectionPolicy,
            sourceLabel: sourceLabel,
            deltas: deltas,
            includeOutput: false
        )
    }

    func proposeMatchReference(to targetIDs: [String], includeOutput: Bool = false) -> BatchProposal? {
        guard let ref = pinnedReference else { return nil }
        return ScanBatchEngine.evaluate(
            action: .matchReference,
            targets: orderedSnapshots(for: targetIDs),
            policy: protectionPolicy,
            sourceLabel: ref.title,
            sourceScan: ref.finish,
            sourceMaterial: ref.material,
            sourceOutputID: ref.outputID,
            includeOutput: includeOutput
        )
    }

    /// Computes the exact target `Edit` that a `BatchFrameProposal` would produce
    /// while leaving every source-bound field untouched.
    func previewEdit(for session: Session, applying item: BatchFrameProposal, includeOutput: Bool) -> Edit {
        var next = session.edit
        let outputChanged = includeOutput
            && next.parentStock.paper
            && item.afterOutputID != item.beforeOutputID
            && ScanBatchEngine.negativeOutputs.contains(item.afterOutputID)
        if outputChanged {
            next.preserveScanIfSupported()
            let defaultPaper = next.parentStock.defaultPaper ?? "endura"
            next.paper = (item.afterOutputID == defaultPaper) ? nil : item.afterOutputID
            next.restoreScanForCurrentOutput()
            if next.assisted, let prevDecision = session.activeDecision {
                next.frozen = prevDecision
            }
        }
        next.storeScan(item.afterScan.isIdentity ? nil : item.afterScan)
        return next
    }

    @discardableResult
    func commitBatchProposal(_ proposal: inout BatchProposal) throws -> BatchUndoOperation? {
        var liveByID: [String: BatchFrameSnapshot] = [:]
        for item in proposal.items {
            if let session = byID[item.frameID] {
                liveByID[item.frameID] = batchSnapshot(for: session)
            }
        }
        let stale = proposal.recheckRevisions(against: liveByID)
        if !stale.isEmpty {
            throw BatchCommitError.staleRevisions(stale)
        }

        let applyItems = proposal.items.filter(\.willApply)
        guard !applyItems.isEmpty else { return nil }

        struct StagedFrame {
            let session: Session
            let title: String
            let beforeEdit: Edit
            let beforeDecision: Decision?
            let beforeEditData: Data
            let beforeDecisionData: Data?
            let beforeRevision: String
            let afterEdit: Edit
            let afterDecision: Decision?
            let summary: String
        }

        var staged: [StagedFrame] = []
        staged.reserveCapacity(applyItems.count)

        for item in applyItems {
            guard let session = byID[item.frameID], let liveSnap = liveByID[item.frameID] else {
                throw BatchCommitError.missingFrame(item.frameID)
            }
            let beforeEdit = session.edit
            let beforeDecision = session.activeDecision
            let afterEdit = previewEdit(for: session, applying: item, includeOutput: proposal.includeOutput)
            // Validate deterministic encoding up front before touching any session.
            guard (try? ProofCoding.encodeEdit(beforeEdit)) != nil,
                  (try? ProofCoding.encodeEdit(afterEdit)) != nil else {
                throw BatchCommitError.encodingFailed(session.frame.name)
            }
            let outputChanged = proposal.includeOutput && item.afterOutputID != item.beforeOutputID
            let afterDecision: Decision? = {
                if let frozen = afterEdit.frozen { return frozen }
                if outputChanged { return nil }
                return beforeDecision
            }()
            staged.append(StagedFrame(
                session: session,
                title: item.title,
                beforeEdit: beforeEdit,
                beforeDecision: beforeDecision,
                beforeEditData: liveSnap.editData,
                beforeDecisionData: liveSnap.decisionData,
                beforeRevision: liveSnap.revision,
                afterEdit: afterEdit,
                afterDecision: afterDecision,
                summary: batchDeltaSummary(for: item, includeOutput: proposal.includeOutput)
            ))
        }

        var applied: [StagedFrame] = []
        applied.reserveCapacity(staged.count)
        do {
            for stage in staged {
                if let validator = batchWriteValidator {
                    try validator(stage.session, stage.afterEdit)
                }
                stage.session.applyBatchState(
                    stage.afterEdit,
                    decision: stage.afterDecision,
                    historyLabel: nil,
                    recordHistory: false
                )
                applied.append(stage)
            }
        } catch {
            // Atomic rollback: restore every previously staged frame cleanly.
            for stage in applied.reversed() {
                stage.session.applyBatchState(
                    stage.beforeEdit,
                    decision: stage.beforeDecision,
                    historyLabel: nil,
                    recordHistory: false
                )
            }
            throw BatchCommitError.commitFailed(error.localizedDescription)
        }

        // All frames committed cleanly: record persistent history, undo deltas, and audit trail.
        var deltas: [BatchUndoFrameDelta] = []
        deltas.reserveCapacity(applied.count)
        var frameSummaries: [String: String] = [:]
        for stage in applied {
            stage.session.recordHistory(
                label: "\(proposal.summaryTitle) · \(stage.summary)",
                coalesceKey: nil,
                editOverride: stage.afterEdit,
                decisionOverride: stage.afterDecision
            )
            let afterSnap = batchSnapshot(for: stage.session)
            deltas.append(BatchUndoFrameDelta(
                frameID: stage.session.id,
                title: stage.title,
                beforeEditData: stage.beforeEditData,
                beforeDecisionData: stage.beforeDecisionData,
                beforeRevision: stage.beforeRevision,
                afterEditData: afterSnap.editData,
                afterDecisionData: afterSnap.decisionData,
                afterRevision: afterSnap.revision,
                summary: stage.summary
            ))
            frameSummaries[stage.session.id] = stage.summary
        }

        let label = "\(proposal.summaryTitle) (\(deltas.count) \(deltas.count == 1 ? "frame" : "frames"))"
        let audit = BatchAuditRecord(
            actionTitle: proposal.summaryTitle,
            sourceLabel: proposal.sourceLabel,
            affectedFrames: deltas.count,
            frameSummaries: frameSummaries
        )
        let operation = BatchUndoOperation(label: label, deltas: deltas, audit: audit)
        recordCommittedBatch(operation)
        return operation
    }

    /// Undoes the entire last committed batch in ONE step while preserving any frame
    /// whose live revision changed due to newer unrelated edits.
    @discardableResult
    func undoLastBatch() -> (undone: Int, preservedNewer: [String]) {
        guard let op = popBatchUndoOperation() else { return (0, []) }
        var undone = 0
        var preservedNewer: [String] = []

        for delta in op.deltas {
            guard let session = byID[delta.frameID] else {
                preservedNewer.append(delta.frameID)
                continue
            }
            let live = batchSnapshot(for: session)
            guard live.revision == delta.afterRevision else {
                preservedNewer.append(delta.frameID)
                continue
            }
            guard let beforeEdit = try? ProofCoding.decodeEdit(delta.beforeEditData) else {
                preservedNewer.append(delta.frameID)
                continue
            }
            let beforeDecision = delta.beforeDecisionData.flatMap { try? ProofCoding.decodeDecision($0) }
            session.applyBatchState(
                beforeEdit,
                decision: beforeDecision,
                historyLabel: "Undo batch · \(op.label)",
                recordHistory: true
            )
            undone += 1
        }

        if undone > 0 {
            pushBatchRedoOperation(op)
        }
        return (undone, preservedNewer)
    }

    /// Redoes the last undone batch in ONE step while preserving any frame
    /// whose live revision diverged from `beforeRevision`.
    @discardableResult
    func redoLastBatch() -> (redone: Int, preservedNewer: [String]) {
        guard let op = popBatchRedoOperation() else { return (0, []) }
        var redone = 0
        var preservedNewer: [String] = []

        for delta in op.deltas {
            guard let session = byID[delta.frameID] else {
                preservedNewer.append(delta.frameID)
                continue
            }
            let live = batchSnapshot(for: session)
            guard live.revision == delta.beforeRevision else {
                preservedNewer.append(delta.frameID)
                continue
            }
            guard let afterEdit = try? ProofCoding.decodeEdit(delta.afterEditData) else {
                preservedNewer.append(delta.frameID)
                continue
            }
            let afterDecision = delta.afterDecisionData.flatMap { try? ProofCoding.decodeDecision($0) }
            session.applyBatchState(
                afterEdit,
                decision: afterDecision,
                historyLabel: "Redo batch · \(op.label)",
                recordHistory: true
            )
            redone += 1
        }

        if redone > 0 {
            pushBatchUndoOperation(op)
        }
        return (redone, preservedNewer)
    }

    func batchFieldDiffs(for item: BatchFrameProposal, includeOutput: Bool) -> [String] {
        var parts: [String] = []
        if includeOutput && item.afterOutputID != item.beforeOutputID {
            let fromLabel = ScanOutputLabels.title(for: item.beforeOutputID)
            let toLabel = ScanOutputLabels.title(for: item.afterOutputID)
            parts.append("Output \(fromLabel) → \(toLabel)")
        }
        let limitedByField = Dictionary(uniqueKeysWithValues: item.limitedFields.map { ($0.field, $0) })
        for field in ScanFieldGroup.allFields {
            guard let beforeVal = item.beforeScan.fieldValue(field),
                  let afterVal = item.afterScan.fieldValue(field),
                  abs(afterVal - beforeVal) > 1e-6 else { continue }
            let name = ScanFieldGroup.label(for: field)
            let formattedBefore = formatBatchValue(beforeVal, field: field)
            let formattedAfter = formatBatchValue(afterVal, field: field)
            if limitedByField[field] != nil {
                parts.append("\(name) \(formattedBefore) → \(formattedAfter) (limit)")
            } else {
                parts.append("\(name) \(formattedBefore) → \(formattedAfter)")
            }
        }
        return parts
    }

    func batchDeltaSummary(for item: BatchFrameProposal, includeOutput: Bool) -> String {
        let diffs = batchFieldDiffs(for: item, includeOutput: includeOutput)
        if diffs.isEmpty { return "No Scan changes" }
        if diffs.count <= 3 { return diffs.joined(separator: ", ") }
        return diffs.prefix(3).joined(separator: ", ") + " +\(diffs.count - 3) more"
    }
}

func formatBatchValue(_ value: Double, field: String) -> String {
    if let control = ScanControl(rawValue: field) {
        return control.format(value, compact: true)
    }
    return String(format: "%.2f", value)
}

func formatBatchDelta(_ delta: Double, field: String) -> String {
    let val = abs(delta) < 1e-9 ? 0.0 : delta
    switch field {
    case "exposure":
        return String(format: "%+.2f EV", val)
    case "warmth", "tint", "shadows_warmth", "shadows_tint",
         "midtones_warmth", "midtones_tint", "highlights_warmth", "highlights_tint":
        return String(format: "%+.2f", val)
    case "saturation":
        return String(format: "%+.0f%%", val)
    default:
        return String(format: "%+.0f", val)
    }
}

// MARK: - Reusable Group & Individual Field Selector

private struct ScanFieldSelectorView: View {
    let referenceFinish: ScanFinish
    @Binding var selectedFields: Set<String>
    @State private var expandedGroups: Set<ScanFieldGroup> = []

    private var changedFields: Set<String> {
        Set(ScanFieldGroup.allFields.filter { field in
            guard let v = referenceFinish.fieldValue(field),
                  let idVal = ScanFinish.identity.fieldValue(field) else { return false }
            return abs(v - idVal) > 1e-6
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quickChip("All Scan") { selectedFields = ScanFieldGroup.allFieldSet }
                    quickChip("Changed (\(changedFields.count))", enabled: !changedFields.isEmpty) {
                        selectedFields = changedFields
                    }
                    quickChip("Tone") {
                        selectedFields = Set(ScanFieldGroup.tone.fields + ScanFieldGroup.advancedTone.fields)
                    }
                    quickChip("Color") {
                        selectedFields = Set(ScanFieldGroup.color.fields + ScanFieldGroup.tonalColor.fields)
                    }
                    quickChip("Detail") {
                        selectedFields = Set(ScanFieldGroup.detail.fields)
                    }
                    quickChip("Clear") { selectedFields.removeAll() }
                }
            }

            VStack(spacing: 8) {
                ForEach(ScanFieldGroup.allCases) { group in
                    let groupFields = group.fields
                    let selectedInGroup = groupFields.filter { selectedFields.contains($0) }.count
                    let allSelected = selectedInGroup == groupFields.count
                    let someSelected = selectedInGroup > 0 && !allSelected
                    let isExpanded = expandedGroups.contains(group)

                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Button {
                                if allSelected {
                                    selectedFields.subtract(groupFields)
                                } else {
                                    selectedFields.formUnion(groupFields)
                                }
                            } label: {
                                Image(systemName: allSelected ? "checkmark.square.fill" : (someSelected ? "minus.square.fill" : "square"))
                                    .font(.system(size: 18))
                                    .foregroundStyle(selectedInGroup > 0 ? Color.marker : Color.silver)
                                    .frame(width: 32, height: 36)
                            }
                            .accessibilityLabel("\(allSelected ? "Uncheck" : "Check") \(group.title)")

                            Button {
                                if isExpanded { expandedGroups.remove(group) }
                                else { expandedGroups.insert(group) }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(group.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white)
                                    Text("\(selectedInGroup)/\(groupFields.count)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(selectedInGroup > 0 ? Color.marker : Color.silver)
                                    Spacer()
                                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                        .font(.caption)
                                        .foregroundStyle(Color.silver)
                                }
                                .frame(minHeight: 38)
                                .contentShape(Rectangle())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)

                        if isExpanded {
                            Divider().overlay(Color.rule)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                ForEach(groupFields, id: \.self) { field in
                                    let checked = selectedFields.contains(field)
                                    let val = referenceFinish.fieldValue(field) ?? 0
                                    let changed = changedFields.contains(field)
                                    Button {
                                        if checked { selectedFields.remove(field) }
                                        else { selectedFields.insert(field) }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 14))
                                                .foregroundStyle(checked ? Color.marker : Color.silver.opacity(0.7))
                                            Text(ScanFieldGroup.label(for: field))
                                                .font(.system(size: 13, weight: changed ? .semibold : .regular))
                                                .foregroundStyle(checked ? .white : Color.silver)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text(formatBatchValue(val, field: field))
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(changed ? Color.marker : Color.silver.opacity(0.8))
                                        }
                                        .padding(.horizontal, 10)
                                        .frame(height: 34)
                                        .background(checked ? Color.marker.opacity(0.11) : Color.white.opacity(0.03),
                                                    in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .accessibilityAddTraits(checked ? .isSelected : [])
                                }
                            }
                            .padding(10)
                        }
                    }
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.rule, lineWidth: 0.5))
                }
            }
        }
    }

    private func quickChip(_ title: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(enabled ? .white : Color.silver.opacity(0.45))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.rule, lineWidth: 0.5))
        }
        .disabled(!enabled)
    }
}

// MARK: - Copy Scan Settings Sheet

struct BatchCopySheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let source: Session
    var pasteTargets: [String] = []
    var onCopyAndPreviewPaste: ((BatchReviewSession) -> Void)? = nil

    @State private var selectedFields: Set<String> = []

    private var sourceFinish: ScanFinish { source.edit.activeScan ?? .identity }

    private var orderedChosen: [String] {
        ScanFieldGroup.allFields.filter { selectedFields.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ContactImage(session: source, fill: true)
                    .frame(width: 56, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.rule, lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Copy Scan settings").font(.system(size: 19, weight: .semibold))
                    Text("\(source.frame.name) · \(source.filmName) · \(source.edit.outputCaption)")
                        .font(.caption).foregroundStyle(Color.silver).lineLimit(1)
                }
                Spacer()
                Button("Close") { dismiss() }.foregroundStyle(Color.silver).frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)

            Divider().overlay(Color.rule)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Choose Scan groups or individual values to store on the local clipboard. Source exposure, Lab Tech analysis, crop, seed, and locks are never copied.")
                        .font(.subheadline).foregroundStyle(Color.silver)
                    ScanFieldSelectorView(referenceFinish: sourceFinish, selectedFields: $selectedFields)
                }
                .padding(20)
            }

            Divider().overlay(Color.rule)

            HStack(spacing: 12) {
                Text("\(orderedChosen.count) fields selected")
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.silver)
                Spacer()
                if !pasteTargets.isEmpty, let onCopyAndPreviewPaste {
                    Button {
                        library.copyScanSettings(from: source, fields: orderedChosen)
                        let targets = pasteTargets
                        if let prop = library.proposePaste(to: targets) {
                            let review = BatchReviewSession(proposal: prop) {
                                library.proposePaste(to: targets)
                            }
                            dismiss()
                            onCopyAndPreviewPaste(review)
                        }
                    } label: {
                        Text("Copy & Preview Paste")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 42)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.75))
                    }
                    .disabled(orderedChosen.isEmpty)
                    .opacity(orderedChosen.isEmpty ? 0.45 : 1)
                }
                Button {
                    library.copyScanSettings(from: source, fields: orderedChosen)
                    dismiss()
                } label: {
                    Text("Copy")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 42)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(orderedChosen.isEmpty)
                .opacity(orderedChosen.isEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .onAppear {
            let changed = Set(ScanFieldGroup.allFields.filter { f in
                guard let v = sourceFinish.fieldValue(f),
                      let idVal = ScanFinish.identity.fieldValue(f) else { return false }
                return abs(v - idVal) > 1e-6
            })
            selectedFields = changed.isEmpty ? ScanFieldGroup.allFieldSet : changed
        }
    }
}

// MARK: - Sync Selected Settings Sheet

struct BatchSyncSettingsSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let primary: Session
    let targetIDs: [String]
    let onPreview: (BatchReviewSession) -> Void

    @State private var selectedFields: Set<String> = []

    private var primaryFinish: ScanFinish { primary.edit.activeScan ?? .identity }
    private var orderedChosen: [String] { ScanFieldGroup.allFields.filter { selectedFields.contains($0) } }
    private var nonPrimaryTargets: [String] { targetIDs.filter { $0 != primary.id } }

    var body: some View {
        let eligible = library.eligibleTargetCount(in: nonPrimaryTargets)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ContactImage(session: primary, fill: true)
                    .frame(width: 56, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.marker, lineWidth: 1.5))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync selected settings").font(.system(size: 19, weight: .semibold))
                    Text("From primary: \(primary.frame.name) · \(eligible) of \(nonPrimaryTargets.count) targets eligible")
                        .font(.caption).foregroundStyle(Color.silver).lineLimit(1)
                }
                Spacer()
                Button("Close") { dismiss() }.foregroundStyle(Color.silver).frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)

            Divider().overlay(Color.rule)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Replaces only checked Scan settings from the primary frame. Every target keeps its own film exposure, Lab Tech analysis, crop, seed, and locks.")
                        .font(.subheadline).foregroundStyle(Color.silver)
                    ScanFieldSelectorView(referenceFinish: primaryFinish, selectedFields: $selectedFields)
                }
                .padding(20)
            }

            Divider().overlay(Color.rule)

            HStack(spacing: 12) {
                Text("\(orderedChosen.count) fields · \(eligible) eligible")
                    .font(.caption.monospacedDigit()).foregroundStyle(Color.silver)
                Spacer()
                Button("Cancel") { dismiss() }
                    .foregroundStyle(Color.silver)
                    .padding(.horizontal, 14).frame(height: 42)
                Button {
                    let pid = primary.id
                    let ids = targetIDs
                    let fields = orderedChosen
                    if let prop = library.proposeSyncSelected(from: pid, to: ids, fields: fields) {
                        let review = BatchReviewSession(proposal: prop) {
                            library.proposeSyncSelected(from: pid, to: ids, fields: fields)
                        }
                        dismiss()
                        onPreview(review)
                    }
                } label: {
                    Text("Preview Sync")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20).frame(height: 42)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(orderedChosen.isEmpty || nonPrimaryTargets.isEmpty)
                .opacity((orderedChosen.isEmpty || nonPrimaryTargets.isEmpty) ? 0.45 : 1)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .onAppear {
            let changed = Set(ScanFieldGroup.allFields.filter { f in
                guard let v = primaryFinish.fieldValue(f),
                      let idVal = ScanFinish.identity.fieldValue(f) else { return false }
                return abs(v - idVal) > 1e-6
            })
            selectedFields = changed.isEmpty ? Set(["contrast", "saturation"]) : changed
        }
    }
}

// MARK: - Relative Adjust Selection Sheet

struct BatchAdjustSelectionSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let targetIDs: [String]
    let onPreview: (BatchReviewSession) -> Void

    private struct AdjustControlSpec: Identifiable {
        let field: String
        let title: String
        let range: ClosedRange<Double>
        let step: Double
        var id: String { field }
    }

    private let specs: [AdjustControlSpec] = [
        .init(field: "exposure", title: "Scan EV", range: -1.50...1.50, step: 0.05),
        .init(field: "midtones", title: "Midtones", range: -50...50, step: 1),
        .init(field: "contrast", title: "Contrast", range: -50...50, step: 1),
        .init(field: "shadows", title: "Shadows", range: -50...50, step: 1),
        .init(field: "highlights", title: "Highlights", range: -50...50, step: 1),
        .init(field: "warmth", title: "Scan Warmth", range: -0.30...0.30, step: 0.01),
        .init(field: "tint", title: "Scan Tint", range: -0.25...0.25, step: 0.01),
        .init(field: "saturation", title: "Saturation", range: -50...50, step: 1),
    ]

    @State private var deltas: [String: Double] = [:]

    private var activeDeltas: [String: Double] {
        deltas.filter { abs($0.value) > 1e-6 }
    }

    private var sourceSummary: String {
        let items = specs.compactMap { spec -> String? in
            guard let v = activeDeltas[spec.field] else { return nil }
            return "\(spec.title) \(formatBatchDelta(v, field: spec.field))"
        }
        return items.isEmpty ? "Relative nudge" : items.joined(separator: ", ")
    }

    var body: some View {
        let eligible = library.eligibleTargetCount(in: targetIDs)
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Adjust selection").font(.system(size: 19, weight: .semibold))
                    Text("\(eligible) of \(targetIDs.count) selected targets eligible")
                        .font(.caption).foregroundStyle(Color.silver)
                }
                Spacer()
                if !activeDeltas.isEmpty {
                    Button("Reset") { deltas.removeAll() }
                        .font(.subheadline).foregroundStyle(Color.marker)
                        .padding(.trailing, 8)
                }
                Button("Close") { dismiss() }.foregroundStyle(Color.silver).frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)

            Divider().overlay(Color.rule)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Adds a relative offset to each eligible frame’s starting Scan values. Any frame reaching a safe limit is clamped and highlighted in Preview before applying.")
                        .font(.subheadline).foregroundStyle(Color.silver)

                    ForEach(specs) { spec in
                        let value = deltas[spec.field] ?? 0.0
                        let active = abs(value) > 1e-6
                        VStack(spacing: 6) {
                            HStack {
                                Text(spec.title)
                                    .font(.system(size: 14.5, weight: active ? .semibold : .medium))
                                Spacer()
                                Button {
                                    let next = max(spec.range.lowerBound, ((value - spec.step) * 1000).rounded() / 1000)
                                    deltas[spec.field] = abs(next) < 1e-6 ? 0 : next
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .font(.system(size: 18)).foregroundStyle(Color.silver)
                                        .frame(width: 32, height: 32)
                                }
                                Text(formatBatchDelta(value, field: spec.field))
                                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(active ? Color.marker : Color.silver)
                                    .frame(minWidth: 74, alignment: .center)
                                Button {
                                    let next = min(spec.range.upperBound, ((value + spec.step) * 1000).rounded() / 1000)
                                    deltas[spec.field] = abs(next) < 1e-6 ? 0 : next
                                } label: {
                                    Image(systemName: "plus.circle")
                                        .font(.system(size: 18)).foregroundStyle(Color.silver)
                                        .frame(width: 32, height: 32)
                                }
                            }
                            Slider(
                                value: Binding(
                                    get: { deltas[spec.field] ?? 0.0 },
                                    set: { raw in
                                        let snapped = (raw / spec.step).rounded() * spec.step
                                        deltas[spec.field] = abs(snapped) < 1e-6 ? 0 : snapped
                                    }
                                ),
                                in: spec.range
                            )
                            .tint(Color.marker)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(active ? Color.marker.opacity(0.08) : Color.white.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(active ? Color.marker.opacity(0.35) : Color.rule, lineWidth: 0.5))
                    }
                }
                .padding(20)
            }

            Divider().overlay(Color.rule)

            HStack(spacing: 12) {
                Text(activeDeltas.isEmpty ? "Choose one or more adjustments" : sourceSummary)
                    .font(.caption).foregroundStyle(Color.silver).lineLimit(1)
                Spacer()
                Button("Cancel") { dismiss() }
                    .foregroundStyle(Color.silver)
                    .padding(.horizontal, 14).frame(height: 42)
                Button {
                    let ids = targetIDs
                    let currentDeltas = activeDeltas
                    let label = sourceSummary
                    let prop = library.proposeAdjustSelection(targetIDs: ids, deltas: currentDeltas, sourceLabel: label)
                    let review = BatchReviewSession(proposal: prop) {
                        library.proposeAdjustSelection(targetIDs: ids, deltas: currentDeltas, sourceLabel: label)
                    }
                    dismiss()
                    onPreview(review)
                } label: {
                    Text("Preview Adjustment")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20).frame(height: 42)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(activeDeltas.isEmpty || targetIDs.isEmpty)
                .opacity((activeDeltas.isEmpty || targetIDs.isEmpty) ? 0.45 : 1)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }
}

// MARK: - Match Reference Finish Sheet

struct BatchMatchReferenceSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let reference: PinnedReferenceFinish
    let targetIDs: [String]
    let onPreview: (BatchReviewSession) -> Void

    @State private var includeOutput = false

    private var nonIdentityFields: [String] {
        ScanFieldGroup.allFields.compactMap { field in
            guard let v = reference.finish.fieldValue(field),
                  let idVal = ScanFinish.identity.fieldValue(field),
                  abs(v - idVal) > 1e-6 else { return nil }
            return "\(ScanFieldGroup.label(for: field)) \(formatBatchValue(v, field: field))"
        }
    }

    var body: some View {
        let compatible = library.eligibleTargetCount(in: targetIDs, requireMaterialMatch: reference.material)
        let refSession = library.byID[reference.frameID]
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Match reference finish").font(.system(size: 19, weight: .semibold))
                    Text("\(compatible) compatible of \(targetIDs.count) targets")
                        .font(.caption).foregroundStyle(Color.silver)
                }
                Spacer()
                Button("Close") { dismiss() }.foregroundStyle(Color.silver).frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)

            Divider().overlay(Color.rule)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        if let refSession {
                            let frozenEdit: Edit = {
                                var e = refSession.edit
                                e.storeScan(reference.finish.isIdentity ? nil : reference.finish)
                                return e
                            }()
                            ContactImage(session: refSession, fill: true, editOverride: frozenEdit)
                                .frame(width: 96, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.marker, lineWidth: 1.5))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.marker)
                                Text("Pinned reference").font(.caption.weight(.semibold)).foregroundStyle(Color.marker)
                            }
                            Text(reference.title).font(.system(size: 17, weight: .semibold))
                            Text("\(reference.stockName) · \(reference.outputLabel) · \(reference.material.capitalized)")
                                .font(.caption.monospaced()).foregroundStyle(Color.silver)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.5))

                    VStack(alignment: .leading, spacing: 6) {
                        SectionCaption("Frozen finish summary")
                        if nonIdentityFields.isEmpty {
                            Text("Identity (unadjusted Scan finish)")
                                .font(.subheadline).foregroundStyle(Color.silver)
                        } else {
                            Text(nonIdentityFields.joined(separator: "  ·  "))
                                .font(.caption.monospaced()).foregroundStyle(.white.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if reference.material == "negative" {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Include output choice")
                                        .font(.system(size: 15, weight: .semibold))
                                    Text("Switch compatible negative targets to \(reference.outputLabel) while holding their Lab Tech decisions.")
                                        .font(.caption).foregroundStyle(Color.silver)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 12)
                                Toggle("", isOn: $includeOutput)
                                    .labelsHidden()
                                    .tint(Color.marker)
                                    .accessibilityLabel("Include output choice")
                            }
                        }
                        .padding(14)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.5))
                    }

                    Text("Replaces compatible Scan settings from this frozen reference. Each target keeps its own film exposure, Lab Tech analysis, crop, grain seed, and locks. Slides and negatives are never switched across families.")
                        .font(.caption).foregroundStyle(Color.silver)
                }
                .padding(20)
            }

            Divider().overlay(Color.rule)

            HStack(spacing: 12) {
                Button("Unpin reference") {
                    library.unpinReferenceFinish()
                    dismiss()
                }
                .font(.subheadline).foregroundStyle(Color.silver)
                Spacer()
                Button("Cancel") { dismiss() }
                    .foregroundStyle(Color.silver)
                    .padding(.horizontal, 14).frame(height: 42)
                Button {
                    let ids = targetIDs
                    let incOut = includeOutput
                    if let prop = library.proposeMatchReference(to: ids, includeOutput: incOut) {
                        let review = BatchReviewSession(proposal: prop) {
                            library.proposeMatchReference(to: ids, includeOutput: incOut)
                        }
                        dismiss()
                        onPreview(review)
                    }
                } label: {
                    Text("Preview Match")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20).frame(height: 42)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(targetIDs.isEmpty)
                .opacity(targetIDs.isEmpty ? 0.45 : 1)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }
}

// MARK: - Batch Preview & Review Sheet

struct BatchPreviewSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let review: BatchReviewSession
    let onCommitted: (BatchUndoOperation) -> Void

    @State private var proposal: BatchProposal
    @State private var errorMessage: String?
    @State private var expandedProtectID: String?

    init(review: BatchReviewSession, onCommitted: @escaping (BatchUndoOperation) -> Void) {
        self.review = review
        self.onCommitted = onCommitted
        _proposal = State(initialValue: review.proposal)
    }

    private func refreshProposal() {
        let excludedIDs = Set(proposal.items.filter(\.excluded).map(\.frameID))
        if var refreshed = review.refresh() {
            for i in refreshed.items.indices {
                if excludedIDs.contains(refreshed.items[i].frameID) {
                    refreshed.items[i].excluded = true
                }
            }
            proposal = refreshed
            errorMessage = nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(proposal.summaryTitle).font(.system(size: 20, weight: .semibold))
                    HStack(spacing: 6) {
                        Text("Source: \(proposal.sourceLabel)")
                        if proposal.includeOutput {
                            Text("· Including output").foregroundStyle(Color.marker)
                        }
                    }
                    .font(.caption).foregroundStyle(Color.silver)
                }
                Spacer()
                Button {
                    refreshProposal()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Refresh")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
                .accessibilityIdentifier("batch-refresh")
            }
            .padding(.horizontal, 20).padding(.vertical, 14)

            // Summary counts bar
            HStack(spacing: 8) {
                countPill("Changed", proposal.changedCount, tint: Color.marker)
                countPill("Limited", proposal.limitedCount, tint: .orange)
                countPill("Unchanged", proposal.unchangedCount, tint: Color.silver)
                countPill("Skipped", proposal.skippedCount, tint: Color.silver.opacity(0.8))
                if proposal.excludedCount > 0 {
                    countPill("Excluded", proposal.excludedCount, tint: Color.silver.opacity(0.7))
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.bottom, 12)

            if !proposal.staleFrameIDs.isEmpty || errorMessage != nil {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(errorMessage ?? "\(proposal.staleFrameIDs.count) frame(s) changed during review. Refresh before applying.")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Refresh now") { refreshProposal() }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color.orange.opacity(0.18))
            }

            Divider().overlay(Color.rule)

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(proposal.items.indices, id: \.self) { idx in
                        proposalRow(index: idx)
                    }
                }
                .padding(16)
            }

            Divider().overlay(Color.rule)

            HStack(spacing: 12) {
                Button("Cancel") { dismiss() }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.silver)
                    .padding(.horizontal, 16).frame(height: 44)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("batch-cancel")

                Spacer()

                Text(proposal.applyCount == 0 ? "No eligible changes" : "Will update \(proposal.applyCount) \(proposal.applyCount == 1 ? "frame" : "frames") in 1 undoable step")
                    .font(.caption).foregroundStyle(Color.silver)

                Button {
                    do {
                        if let op = try library.commitBatchProposal(&proposal) {
                            onCommitted(op)
                            dismiss()
                        } else {
                            dismiss()
                        }
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                } label: {
                    Text(proposal.applyCount == 0 ? "Apply" : "Apply (\(proposal.applyCount))")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 44)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(proposal.applyCount == 0)
                .opacity(proposal.applyCount == 0 ? 0.45 : 1)
                .accessibilityIdentifier("batch-apply")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private func countPill(_ label: String, _ count: Int, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(label).font(.caption).foregroundStyle(Color.silver)
            Text("\(count)").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(count > 0 ? tint : Color.silver)
        }
        .padding(.horizontal, 9).frame(height: 26)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.rule, lineWidth: 0.5))
    }

    @ViewBuilder
    private func proposalRow(index idx: Int) -> some View {
        let item = proposal.items[idx]
        let session = library.byID[item.frameID]
        let isStale = proposal.staleFrameIDs.contains(item.frameID)
        let isProtectedFrame = library.protectionPolicy.isFrameProtected(item.frameID)
        let protectedGroups = library.protectionPolicy.protectedGroups(for: item.frameID)
        let diffs = library.batchFieldDiffs(for: item, includeOutput: proposal.includeOutput)

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                if item.outcome.isEligible {
                    Button {
                        proposal.items[idx].excluded.toggle()
                    } label: {
                        Image(systemName: item.excluded ? "square" : "checkmark.square.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(item.excluded ? Color.silver : Color.marker)
                            .frame(width: 30, height: 34)
                    }
                    .accessibilityLabel(item.excluded ? "Include \(item.title)" : "Exclude \(item.title)")
                } else {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.silver.opacity(0.45))
                        .frame(width: 30, height: 34)
                }

                // Before / After thumbnails
                if let session {
                    let afterEdit = library.previewEdit(for: session, applying: item, includeOutput: proposal.includeOutput)
                    HStack(spacing: 4) {
                        ContactImage(session: session, fill: true, editOverride: session.edit)
                            .frame(width: 56, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.rule, lineWidth: 0.5))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(item.willApply ? Color.marker : Color.silver.opacity(0.45))
                        ContactImage(session: session, fill: true, editOverride: afterEdit)
                            .frame(width: 56, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(item.willApply ? Color.marker.opacity(0.65) : Color.rule, lineWidth: 0.75))
                    }
                    .opacity(item.excluded ? 0.45 : 1)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 14.5, weight: .semibold))
                            .lineLimit(1)
                        outcomeBadge(item: item, isStale: isStale)
                    }
                    Text(item.stockLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.silver)
                        .lineLimit(1)
                    if !diffs.isEmpty {
                        Text(diffs.prefix(4).joined(separator: " · ") + (diffs.count > 4 ? " +\(diffs.count - 4) more" : ""))
                            .font(.caption)
                            .foregroundStyle(item.excluded ? Color.silver.opacity(0.55) : .white.opacity(0.88))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                // Protect frame & protect groups buttons
                HStack(spacing: 6) {
                    Button {
                        library.toggleFrameProtection(item.frameID)
                        refreshProposal()
                    } label: {
                        Image(systemName: isProtectedFrame ? "lock.shield.fill" : "lock.shield")
                            .font(.system(size: 15))
                            .foregroundStyle(isProtectedFrame ? Color.marker : Color.silver)
                            .frame(width: 34, height: 34)
                            .background(isProtectedFrame ? Color.marker.opacity(0.14) : Color.white.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel(isProtectedFrame ? "Unprotect \(item.title)" : "Protect \(item.title)")

                    Button {
                        expandedProtectID = (expandedProtectID == item.frameID) ? nil : item.frameID
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 13))
                            if !protectedGroups.isEmpty {
                                Text("\(protectedGroups.count)")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                        .foregroundStyle(protectedGroups.isEmpty ? Color.silver : Color.marker)
                        .padding(.horizontal, 7).frame(height: 34)
                        .background(protectedGroups.isEmpty ? Color.white.opacity(0.05) : Color.marker.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityLabel("Protect Scan groups on \(item.title)")
                }
            }

            if !item.limitedFields.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(item.limitedFields) { lim in
                        Text("Limit reached · \(ScanFieldGroup.label(for: lim.field)): requested \(formatBatchValue(lim.requested, field: lim.field)) → effective \(formatBatchValue(lim.effective, field: lim.field))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.leading, 40)
            }

            if !item.protectedFields.isEmpty {
                let labels = item.protectedFields.prefix(4).map(ScanFieldGroup.label(for:)).joined(separator: ", ")
                let suffix = item.protectedFields.count > 4 ? " +\(item.protectedFields.count - 4) more" : ""
                Text("Protected fields untouched: \(labels)\(suffix)")
                    .font(.caption)
                    .foregroundStyle(Color.silver)
                    .padding(.leading, 40)
            }

            if expandedProtectID == item.frameID {
                HStack(spacing: 6) {
                    Text("Protect groups:").font(.caption).foregroundStyle(Color.silver)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ScanFieldGroup.allCases) { group in
                                let on = protectedGroups.contains(group)
                                Button {
                                    library.toggleGroupProtection(group, for: item.frameID)
                                    refreshProposal()
                                } label: {
                                    Text(group.title)
                                        .font(.caption.weight(on ? .semibold : .regular))
                                        .foregroundStyle(on ? .black : .white)
                                        .padding(.horizontal, 8).frame(height: 26)
                                        .background(on ? Color.marker : Color.white.opacity(0.08),
                                                    in: RoundedRectangle(cornerRadius: 5))
                                }
                            }
                        }
                    }
                }
                .padding(.leading, 40)
            }
        }
        .padding(12)
        .background(isStale ? Color.orange.opacity(0.10) : Color.white.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(isStale ? Color.orange.opacity(0.7) : Color.rule, lineWidth: isStale ? 1 : 0.5))
    }

    @ViewBuilder
    private func outcomeBadge(item: BatchFrameProposal, isStale: Bool) -> some View {
        if isStale {
            badge("Stale · Refresh", tint: .orange)
        } else if item.excluded {
            badge("Excluded", tint: Color.silver)
        } else {
            switch item.outcome {
            case .changed:
                badge("Will update", tint: Color.marker)
            case .limited:
                badge("Limited", tint: .orange)
            case .unchanged:
                badge("Unchanged", tint: Color.silver)
            case .skipped(let reason):
                badge("Skipped · \(reason)", tint: Color.silver)
            }
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            .lineLimit(1)
    }
}

// MARK: - Protection Policy & Per-Frame / Per-Group Mask Sheet

struct BatchProtectionSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let sessions: [Session]
    var focusedFrameID: String? = nil

    var body: some View {
        @Bindable var library = library
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Batch protection").font(.system(size: 19, weight: .semibold))
                    Text("Protected frames and Scan groups are skipped by Paste, Sync, Adjust, and Match.")
                        .font(.caption).foregroundStyle(Color.silver)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.marker)
                    .frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)

            Divider().overlay(Color.rule)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionCaption("Default safeguards")
                        policyToggle(
                            title: "Protect stock & version overrides",
                            subtitle: "Preserves virtual stocks, stock variants, and individual roll stock overrides.",
                            isOn: $library.protectionPolicy.protectStockOverrides
                        )
                        policyToggle(
                            title: "Protect locked edits",
                            subtitle: "Preserves any frame with pinned Lab Tech controls.",
                            isOn: $library.protectionPolicy.protectLocks
                        )
                        policyToggle(
                            title: "Protect Preserve & Silhouette intent",
                            subtitle: "Preserves frames with explicit Preserve or Silhouette metering intent.",
                            isOn: $library.protectionPolicy.protectPreserveAndSilhouette
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SectionCaption("Per-frame & per-group protection")
                        let ordered: [Session] = {
                            if let fid = focusedFrameID, let focused = sessions.first(where: { $0.id == fid }) {
                                return [focused] + sessions.filter { $0.id != fid }
                            }
                            return sessions
                        }()
                        ForEach(ordered) { s in
                            let frameProtected = library.protectionPolicy.isFrameProtected(s.id)
                            let groups = library.protectionPolicy.protectedGroups(for: s.id)
                            let autoReason = library.protectionBadgeReason(for: s)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    ContactImage(session: s, fill: true)
                                        .frame(width: 48, height: 34)
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.frame.name).font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                                        Text(autoReason ?? "\(s.filmName) · Eligible")
                                            .font(.caption)
                                            .foregroundStyle(autoReason != nil ? Color.marker : Color.silver)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Button {
                                        library.toggleFrameProtection(s.id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: frameProtected ? "lock.shield.fill" : "lock.shield")
                                            Text(frameProtected ? "Protected" : "Protect")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(frameProtected ? .black : .white)
                                        .padding(.horizontal, 10).frame(height: 30)
                                        .background(frameProtected ? Color.marker : Color.white.opacity(0.08),
                                                    in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(ScanFieldGroup.allCases) { group in
                                            let on = groups.contains(group)
                                            Button {
                                                library.toggleGroupProtection(group, for: s.id)
                                            } label: {
                                                Text(group.title)
                                                    .font(.caption.weight(on ? .semibold : .regular))
                                                    .foregroundStyle(on ? .black : Color.silver)
                                                    .padding(.horizontal, 8).frame(height: 26)
                                                    .background(on ? Color.marker : Color.white.opacity(0.06),
                                                                in: RoundedRectangle(cornerRadius: 5))
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(10)
                            .background(s.id == focusedFrameID ? Color.marker.opacity(0.08) : Color.white.opacity(0.04),
                                        in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(s.id == focusedFrameID ? Color.marker.opacity(0.4) : Color.rule, lineWidth: 0.5))
                        }
                    }
                }
                .padding(20)
            }
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private func policyToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14.5, weight: .semibold))
                Text(subtitle).font(.caption).foregroundStyle(Color.silver)
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().tint(Color.marker)
        }
        .padding(12)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.5))
    }
}
