import AppKit
import SwiftUI

enum BatchCommitError: LocalizedError {
    case staleRevisions([String])
    case noEligibleChanges

    var errorDescription: String? {
        switch self {
        case .staleRevisions(let ids):
            return "\(ids.count) frame\(ids.count == 1 ? "" : "s") changed while reviewing. Refresh the preview before applying."
        case .noEligibleChanges:
            return "No eligible target frames will be changed."
        }
    }
}

extension Studio {
    private static func sortedEditData(_ edit: Edit) -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return (try? enc.encode(edit)) ?? Data()
    }

    func batchSnapshot(for frameID: String) -> BatchFrameSnapshot? {
        guard let frame = library.frames[frameID] else { return nil }
        return BatchFrameSnapshot(
            id: frame.id,
            title: frame.url.lastPathComponent,
            material: frame.edit.material,
            stockID: frame.edit.stockID,
            stockName: frame.edit.stockName,
            outputID: frame.edit.scanOutputID,
            outputLabel: frame.edit.outputCaption,
            scan: frame.edit.activeScan ?? .identity,
            intent: frame.edit.intent,
            locks: frame.edit.locks,
            isVirtual: frame.edit.virtual != nil,
            isIndividualOverride: frame.individual,
            editData: Self.sortedEditData(frame.edit),
            decisionData: frame.decision
        )
    }

    func eligibleBatchTargets(in ids: [String], excludingPrimary: String? = nil, requireMaterial: String? = nil) -> Int {
        let snaps = ids.compactMap { batchSnapshot(for: $0) }
        return ScanBatchEngine.eligibleTargetCount(
            in: snaps, policy: protectionPolicy,
            excludingFrameID: excludingPrimary, requireMaterialMatch: requireMaterial
        )
    }

    /// Move primary focus across ordered frame IDs while preserving `contactSelection`.
    func stepPrimaryFrame(by delta: Int, in orderedIDs: [String]) {
        guard !orderedIDs.isEmpty else { primaryFrameID = nil; return }
        if let cur = primaryFrameID, let idx = orderedIDs.firstIndex(of: cur) {
            let nextIdx = max(0, min(orderedIDs.count - 1, idx + delta))
            primaryFrameID = orderedIDs[nextIdx]
        } else {
            primaryFrameID = orderedIDs.first
        }
    }

    func persistProtectionPolicy() {
        library.protection = protectionPolicy
        persist()
    }

    func toggleFrameProtection(_ frameID: String) {
        protectionPolicy.toggleFrameProtection(frameID)
        persistProtectionPolicy()
    }

    func toggleGroupProtection(_ group: ScanFieldGroup, for frameID: String) {
        protectionPolicy.toggleGroupProtection(group, for: frameID)
        persistProtectionPolicy()
    }

    func copyScanSettings(from frameID: String, fields: [String]) {
        guard let frame = library.frames[frameID] else { return }
        let ordered = ScanFieldGroup.allFields.filter { fields.contains($0) }
        guard !ordered.isEmpty else { return }
        scanClipboard = ScanClipboard(
            sourceFrameID: frame.id,
            sourceName: frame.url.lastPathComponent,
            sourceMaterial: frame.edit.material,
            sourceOutputID: frame.edit.scanOutputID,
            fields: ordered,
            finish: frame.edit.activeScan ?? .identity
        )
    }

    func pinReferenceFinish(from frameID: String) {
        guard let frame = library.frames[frameID],
              ScanSupport.canOpenScanWorkspace(material: frame.edit.material) else { return }
        pinnedReference = PinnedReferenceFinish(
            frameID: frame.id,
            title: frame.url.lastPathComponent,
            material: frame.edit.material,
            stockName: frame.edit.stockName,
            outputID: frame.edit.scanOutputID,
            outputLabel: frame.edit.outputCaption,
            finish: frame.edit.activeScan ?? .identity
        )
    }

    func unpinReferenceFinish() {
        pinnedReference = nil
    }

    func proposePaste(to targetIDs: [String]) -> BatchProposal? {
        guard let clip = scanClipboard else { return nil }
        let snaps = targetIDs.compactMap { batchSnapshot(for: $0) }
        return ScanBatchEngine.evaluate(
            action: .paste,
            targets: snaps,
            policy: protectionPolicy,
            sourceLabel: "Clipboard · \(clip.sourceName) (\(clip.includedGroupsSummary.joined(separator: ", ")))",
            sourceScan: clip.finish,
            sourceMaterial: clip.sourceMaterial,
            sourceOutputID: clip.sourceOutputID,
            fields: clip.fields
        )
    }

    func proposeSyncSelected(from primaryID: String, to targetIDs: [String], fields: [String]) -> BatchProposal? {
        guard let primary = library.frames[primaryID] else { return nil }
        let targets = targetIDs.filter { $0 != primaryID }.compactMap { batchSnapshot(for: $0) }
        return ScanBatchEngine.evaluate(
            action: .syncSelected,
            targets: targets,
            policy: protectionPolicy,
            sourceLabel: "Primary · \(primary.url.lastPathComponent)",
            sourceScan: primary.edit.activeScan ?? .identity,
            sourceMaterial: primary.edit.material,
            sourceOutputID: primary.edit.scanOutputID,
            fields: fields
        )
    }

    func proposeAdjustSelection(targetIDs: [String], deltas: [String: Double], label: String) -> BatchProposal {
        let snaps = targetIDs.compactMap { batchSnapshot(for: $0) }
        return ScanBatchEngine.evaluate(
            action: .adjustSelection,
            targets: snaps,
            policy: protectionPolicy,
            sourceLabel: label,
            deltas: deltas
        )
    }

    func proposeMatchReference(to targetIDs: [String], includeOutput: Bool) -> BatchProposal? {
        guard let ref = pinnedReference else { return nil }
        let snaps = targetIDs.filter { $0 != ref.frameID }.compactMap { batchSnapshot(for: $0) }
        return ScanBatchEngine.evaluate(
            action: .matchReference,
            targets: snaps,
            policy: protectionPolicy,
            sourceLabel: "Reference · \(ref.title) (\(ref.stockName))",
            sourceScan: ref.finish,
            sourceMaterial: ref.material,
            sourceOutputID: ref.outputID,
            includeOutput: includeOutput
        )
    }

    /// Recheck frozen starting revisions and atomically commit all eligible, non-excluded items
    /// as ONE single-step undoable group operation. Rolls back cleanly on any failure.
    @discardableResult
    func commitBatchProposal(_ proposal: inout BatchProposal) throws -> BatchUndoOperation {
        var liveMap: [String: BatchFrameSnapshot] = [:]
        for item in proposal.items {
            if let snap = batchSnapshot(for: item.frameID) { liveMap[item.frameID] = snap }
        }
        let stale = proposal.recheckRevisions(against: liveMap)
        guard stale.isEmpty else { throw BatchCommitError.staleRevisions(stale) }

        let toApply = proposal.items.filter(\.willApply)
        guard !toApply.isEmpty else { throw BatchCommitError.noEligibleChanges }

        // Stage updates against a snapshot copy first for full atomic rollback on error.
        let backupFrames = library.frames
        var deltas: [BatchUndoFrameDelta] = []
        var summaries: [String: String] = [:]

        do {
            for item in toApply {
                guard var frame = library.frames[item.frameID],
                      let beforeSnap = liveMap[item.frameID] else {
                    throw BatchCommitError.staleRevisions([item.frameID])
                }
                let prevKey = frame.edit.scanStorageKey
                if proposal.includeOutput, frame.edit.material == "negative", item.afterOutputID != item.beforeOutputID {
                    frame.edit.paper = (item.afterOutputID == frame.edit.defaultPaper) ? nil : item.afterOutputID
                    frame.edit.switchScanOutput(from: prevKey)
                }
                frame.edit.storeScan(item.afterScan.isIdentity ? nil : item.afterScan)
                // Strictly keep source-bound fields untouched: decision, locks, intent, crop, manual, finish, seed!
                library.frames[item.frameID] = frame

                let afterEditData = Self.sortedEditData(frame.edit)
                let afterSnap = batchSnapshot(for: item.frameID)!
                let summary: String
                if !item.limitedFields.isEmpty {
                    let lim = item.limitedFields.map { "\(ScanFieldGroup.label(for: $0.field)) clamped" }.joined(separator: ", ")
                    summary = "\(proposal.summaryTitle) (\(lim))"
                } else {
                    summary = proposal.summaryTitle
                }
                summaries[item.frameID] = summary
                deltas.append(BatchUndoFrameDelta(
                    frameID: item.frameID,
                    title: item.title,
                    beforeEditData: beforeSnap.editData,
                    beforeDecisionData: beforeSnap.decisionData,
                    beforeRevision: beforeSnap.revision,
                    afterEditData: afterEditData,
                    afterDecisionData: frame.decision,
                    afterRevision: afterSnap.revision,
                    summary: summary
                ))

                // Record in persistent per-frame history so each frame carries its own audit trail.
                let histEntry = FrameHistoryEntry(
                    label: "\(proposal.summaryTitle) · \(proposal.sourceLabel)",
                    stockID: frame.edit.stockID,
                    stockName: frame.edit.stockName,
                    outputID: frame.edit.scanOutputID,
                    outputLabel: frame.edit.outputCaption,
                    hasScan: frame.edit.activeScan != nil,
                    variantID: frame.edit.stock_variant,
                    virtualFingerprint: frame.edit.virtual?.fingerprint,
                    editData: afterEditData,
                    decisionData: frame.decision
                )
                proofHistory.appendHistory(frameID: item.frameID, entry: histEntry)
            }
        } catch {
            library.frames = backupFrames
            throw error
        }

        let audit = BatchAuditRecord(
            actionTitle: proposal.summaryTitle,
            sourceLabel: proposal.sourceLabel,
            affectedFrames: deltas.count,
            frameSummaries: summaries
        )
        let op = BatchUndoOperation(
            label: "\(proposal.summaryTitle) (\(deltas.count))",
            deltas: deltas,
            audit: audit
        )
        batchUndoStack.append(op)
        if batchUndoStack.count > 40 { batchUndoStack.removeFirst() }
        batchRedoStack.removeAll()
        batchAuditLog.insert(audit, at: 0)
        if batchAuditLog.count > 100 { batchAuditLog.removeLast() }

        // Keep active Develop studio in sync if current frame was part of the batch.
        if let curID = currentID, let updated = library.frames[curID],
           deltas.contains(where: { $0.frameID == curID }) {
            edit = updated.edit
            if !browsing { update() }
        }
        persist()
        persistProofHistory()
        return op
    }

    /// Undo the last committed batch operation in ONE step while preserving any frame with newer unrelated edits.
    @discardableResult
    func undoLastBatch() -> (undone: Int, preservedNewer: [String]) {
        guard let op = batchUndoStack.popLast() else { return (0, []) }
        var undoneCount = 0
        var preserved: [String] = []
        for delta in op.deltas {
            guard var frame = library.frames[delta.frameID],
                  let live = batchSnapshot(for: delta.frameID) else { continue }
            if live.revision == delta.afterRevision,
               let restoredEdit = try? JSONDecoder().decode(Edit.self, from: delta.beforeEditData) {
                frame.edit = restoredEdit
                frame.decision = delta.beforeDecisionData
                library.frames[delta.frameID] = frame
                undoneCount += 1
            } else {
                preserved.append(delta.frameID)
            }
        }
        batchRedoStack.append(op)
        if let curID = currentID, let updated = library.frames[curID],
           op.deltas.contains(where: { $0.frameID == curID }) {
            edit = updated.edit
            if !browsing { update() }
        }
        persist()
        return (undoneCount, preserved)
    }

    /// Redo the last undone batch operation in ONE step while preserving independently edited frames.
    @discardableResult
    func redoLastBatch() -> (redone: Int, preservedNewer: [String]) {
        guard let op = batchRedoStack.popLast() else { return (0, []) }
        var redoneCount = 0
        var preserved: [String] = []
        for delta in op.deltas {
            guard var frame = library.frames[delta.frameID],
                  let live = batchSnapshot(for: delta.frameID) else { continue }
            if live.revision == delta.beforeRevision,
               let reappliedEdit = try? JSONDecoder().decode(Edit.self, from: delta.afterEditData) {
                frame.edit = reappliedEdit
                frame.decision = delta.afterDecisionData
                library.frames[delta.frameID] = frame
                redoneCount += 1
            } else {
                preserved.append(delta.frameID)
            }
        }
        batchUndoStack.append(op)
        if let curID = currentID, let updated = library.frames[curID],
           op.deltas.contains(where: { $0.frameID == curID }) {
            edit = updated.edit
            if !browsing { update() }
        }
        persist()
        return (redoneCount, preserved)
    }
}

// MARK: - Contact-Sheet Batch UI Sheets (Mac)

struct MacBatchCopySyncSheet: View {
    @ObservedObject var m: Studio
    let mode: ScanBatchActionKind // .paste (copying) or .syncSelected
    let primaryID: String
    let targetIDs: [String]
    let onPreview: (BatchProposal) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    @ViewState private var chosenGroups: Set<ScanFieldGroup> = [.tone, .color]
    @ViewState private var customFields: Set<String> = []
    @ViewState private var showIndividualFields = false

    private var effectiveFields: [String] {
        if showIndividualFields {
            return ScanFieldGroup.allFields.filter { customFields.contains($0) }
        }
        let set = Set(chosenGroups.flatMap(\.fields))
        return ScanFieldGroup.allFields.filter { set.contains($0) }
    }

    var body: some View {
        let primaryName = m.library.frames[primaryID]?.url.lastPathComponent ?? "Primary"
        VStack(alignment: .leading, spacing: 14) {
            OpticalSheetHeader(
                code: mode == .paste ? "01 / COPY FINISH" : "01 / SYNC SELECTION",
                title: mode == .paste ? "Copy Finish Settings" : "Sync Selected Settings",
                subtitle: mode == .paste
                    ? "Copy selected Finish settings from \(primaryName) to your local clipboard. Each frame keeps its own analysis, crop, locks and grain seed."
                    : "Copy selected Finish settings from \(primaryName) to \(targetIDs.filter { $0 != primaryID }.count) other frames. Each frame keeps its own Lab Tech analysis, film exposure and crop."
            )
            OpticalHairline()

            OpticalCard {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ScanFieldGroup.allCases) { grp in
                        Toggle(grp.title, isOn: Binding(
                            get: { chosenGroups.contains(grp) },
                            set: { on in
                                if on { chosenGroups.insert(grp) } else { chosenGroups.remove(grp) }
                                customFields = Set(chosenGroups.flatMap(\.fields))
                            }
                        ))
                        .toggleStyle(.checkbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            DisclosureGroup("Choose individual fields", isExpanded: $showIndividualFields) {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 6) {
                        ForEach(ScanFieldGroup.allFields, id: \.self) { field in
                            Toggle(ScanFieldGroup.label(for: field), isOn: Binding(
                                get: { customFields.contains(field) },
                                set: { on in if on { customFields.insert(field) } else { customFields.remove(field) } }
                            ))
                            .toggleStyle(.checkbox).font(.system(size: 11))
                        }
                    }.padding(.top, 6)
                }.frame(maxHeight: 150)
            }.font(.system(size: 11)).foregroundStyle(p.inkSecondary)

            OpticalHairline()
            HStack {
                Spacer()
                OpticalSecondaryButton(title: "Cancel", height: 32) { dismiss() }.keyboardShortcut(.cancelAction)
                OpticalPrimaryButton(title: mode == .paste ? "Copy to Clipboard" : "Preview Sync…", disabled: effectiveFields.isEmpty, height: 32) {
                    if mode == .paste {
                        m.copyScanSettings(from: primaryID, fields: effectiveFields)
                        dismiss()
                    } else if let prop = m.proposeSyncSelected(from: primaryID, to: targetIDs, fields: effectiveFields) {
                        dismiss()
                        onPreview(prop)
                    }
                }
            }
        }
        .padding(20).frame(width: 480)
        .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .onAppear { customFields = Set(chosenGroups.flatMap(\.fields)) }
    }
}

struct MacBatchAdjustSheet: View {
    @ObservedObject var m: Studio
    let targetIDs: [String]
    let onPreview: (BatchProposal) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    @ViewState private var exposureDelta = 0.0
    @ViewState private var midtonesDelta = 0.0
    @ViewState private var contrastDelta = 0.0
    @ViewState private var warmthDelta = 0.0
    @ViewState private var tintDelta = 0.0
    @ViewState private var saturationDelta = 0.0

    private var deltas: [String: Double] {
        var d: [String: Double] = [:]
        if abs(exposureDelta) > 1e-4 { d["exposure"] = exposureDelta }
        if abs(midtonesDelta) > 1e-4 { d["midtones"] = midtonesDelta }
        if abs(contrastDelta) > 1e-4 { d["contrast"] = contrastDelta }
        if abs(warmthDelta) > 1e-4 { d["warmth"] = warmthDelta }
        if abs(tintDelta) > 1e-4 { d["tint"] = tintDelta }
        if abs(saturationDelta) > 1e-4 { d["saturation"] = saturationDelta }
        return d
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OpticalSheetHeader(
                code: "01 / RELATIVE NUDGE",
                title: "Adjust Selection (Relative)",
                subtitle: "Adjust each frame relative to its current finish. Preview highlights adjustments that reach a limit."
            )
            OpticalHairline()

            OpticalCard {
                VStack(spacing: 10) {
                    nudgeRow(ScanControl.exposure.shortTitle, value: $exposureDelta, range: -1.5...1.5, step: 0.05, fmt: "%+.2f EV")
                    nudgeRow("Midtones", value: $midtonesDelta, range: -40...40, step: 2, fmt: "%+.0f")
                    nudgeRow("Contrast", value: $contrastDelta, range: -40...40, step: 2, fmt: "%+.0f")
                    nudgeRow("Warmth", value: $warmthDelta, range: -0.30...0.30, step: 0.01, fmt: "%+.2f")
                    nudgeRow("Tint", value: $tintDelta, range: -0.25...0.25, step: 0.01, fmt: "%+.2f")
                    nudgeRow("Saturation", value: $saturationDelta, range: -50...50, step: 2, fmt: "%+.0f%%")
                }
            }

            OpticalHairline()
            HStack {
                OpticalSecondaryButton(title: "Zero", height: 32) {
                    exposureDelta = 0; midtonesDelta = 0; contrastDelta = 0
                    warmthDelta = 0; tintDelta = 0; saturationDelta = 0
                }
                Spacer()
                OpticalSecondaryButton(title: "Cancel", height: 32) { dismiss() }.keyboardShortcut(.cancelAction)
                OpticalPrimaryButton(title: "Preview Adjustment…", disabled: deltas.isEmpty, height: 32) {
                    let parts = deltas.map { "\(ScanFieldGroup.label(for: $0.key)) \(String(format: "%+.2f", $0.value))" }.sorted()
                    let prop = m.proposeAdjustSelection(targetIDs: targetIDs, deltas: deltas, label: parts.joined(separator: ", "))
                    dismiss()
                    onPreview(prop)
                }
            }
        }
        .padding(20).frame(width: 490)
        .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
    }

    private func nudgeRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, fmt: String) -> some View {
        let active = abs(value.wrappedValue) > 1e-4
        return HStack(spacing: 10) {
            Text(label).font(.system(size: 12)).foregroundStyle(p.ink).frame(width: 82, alignment: .leading)
            CalibratedScale(
                value: value.wrappedValue,
                range: range,
                defaultValue: 0,
                step: step,
                majorCount: 4,
                minorPerMajor: 5,
                height: 22,
                focused: active,
                onPreview: { value.wrappedValue = $0 },
                onCommit: {}
            )
            Text(String(format: fmt, value.wrappedValue))
                .font(.system(size: 11, design: .monospaced)).monospacedDigit().frame(width: 68, alignment: .trailing)
                .foregroundStyle(active ? p.signal : p.inkSecondary)
        }
    }
}

/// Preview and confirmation dialog showing counts, per-frame diffs, limited clamps, protection reasons,
/// exclusion toggles, stale-revision detection, and single-step Apply.
struct MacBatchPreviewSheet: View {
    @ObservedObject var m: Studio
    @Binding var proposal: BatchProposal
    let onRefresh: () -> BatchProposal?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var errorText: String? = nil
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OpticalSheetHeader(code: "01 / BATCH DIFF", title: proposal.summaryTitle, subtitle: "Source: \(proposal.sourceLabel)") {
                countsBar
            }
            OpticalHairline()

            if !proposal.staleFrameIDs.isEmpty {
                HStack {
                    Text("\(proposal.staleFrameIDs.count) frame(s) changed during review. Refresh to re-evaluate.")
                        .font(.system(size: 11)).foregroundStyle(p.signal)
                    Spacer()
                    OpticalSecondaryButton(title: "Refresh preview", active: true, height: 26) {
                        if let fresh = onRefresh() { proposal = fresh; errorText = nil }
                    }
                }
                .padding(8).background(p.signal.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }

            if let err = errorText {
                Text(err).font(.system(size: 11)).foregroundStyle(p.signal)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($proposal.items) { $item in
                        HStack(spacing: 12) {
                            Toggle("", isOn: Binding(
                                get: { !item.excluded },
                                set: { item.excluded = !$0 }
                            ))
                            .labelsHidden().toggleStyle(.checkbox)
                            .disabled(!item.outcome.isEligible)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(item.title).font(.system(size: 12, weight: .medium)).foregroundStyle(p.ink)
                                    Text(item.stockLabel).font(.system(size: 10, design: .monospaced)).foregroundStyle(p.inkSecondary)
                                    outcomeBadge(item.outcome)
                                }
                                if item.outcome.isEligible {
                                    Text(diffSummary(before: item.beforeScan, after: item.afterScan,
                                                     beforeOut: item.beforeOutputID, afterOut: item.afterOutputID))
                                        .font(.system(size: 10, design: .monospaced)).monospacedDigit().foregroundStyle(p.ink.opacity(0.82))
                                }
                                if !item.limitedFields.isEmpty {
                                    let limText = item.limitedFields.map {
                                        "\(ScanFieldGroup.label(for: $0.field)): requested \(String(format: "%+.2f", $0.requested)) → \(String(format: "%+.2f", $0.effective))"
                                    }.joined(separator: " · ")
                                    Text("Clamped: \(limText)").font(.system(size: 10)).foregroundStyle(p.signal)
                                }
                                if !item.protectedFields.isEmpty {
                                    Text("Protected groups kept untouched (\(item.protectedFields.count) fields)")
                                        .font(.system(size: 10)).foregroundStyle(p.inkSecondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(9)
                        .background(item.willApply ? p.surface : p.bg.opacity(0.45), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.7))
                    }
                }
            }
            .frame(minHeight: 260)

            OpticalHairline()
            HStack {
                Text("Source exposure, Lab Tech analysis, crop, locks, and seed remain preserved per frame.")
                    .font(.system(size: 10)).foregroundStyle(p.inkSecondary)
                Spacer()
                OpticalSecondaryButton(title: "Cancel", height: 32) { dismiss() }.keyboardShortcut(.cancelAction)
                OpticalPrimaryButton(title: "Apply to \(proposal.applyCount) Frame\(proposal.applyCount == 1 ? "" : "s")", disabled: proposal.applyCount == 0, height: 32) {
                    do {
                        _ = try m.commitBatchProposal(&proposal)
                        dismiss()
                    } catch {
                        errorText = error.localizedDescription
                    }
                }
            }
        }
        .padding(20).frame(width: 700, height: 525)
        .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
    }

    private var countsBar: some View {
        HStack(spacing: 8) {
            statPill("Changed", proposal.changedCount, p.ink)
            if proposal.limitedCount > 0 { statPill("Limited", proposal.limitedCount, p.signal) }
            if proposal.unchangedCount > 0 { statPill("Unchanged", proposal.unchangedCount, p.inkSecondary) }
            if proposal.skippedCount > 0 { statPill("Skipped", proposal.skippedCount, p.inkSecondary) }
        }
    }

    private func statPill(_ title: String, _ count: Int, _ color: Color) -> some View {
        Text("\(title): \(count)")
            .font(.system(size: 10, weight: .medium, design: .monospaced)).monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(p.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(p.line, lineWidth: 0.7))
    }

    private func outcomeBadge(_ outcome: BatchFrameOutcome) -> some View {
        let color: Color
        switch outcome {
        case .changed, .limited: color = p.signal
        case .unchanged, .skipped: color = p.inkSecondary
        }
        return Text(outcome.label)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func diffSummary(before: ScanFinish, after: ScanFinish, beforeOut: String, afterOut: String) -> String {
        var parts: [String] = []
        if beforeOut != afterOut { parts.append("Output \(beforeOut) → \(afterOut)") }
        for f in ScanFieldGroup.allFields {
            guard let a = before.fieldValue(f), let b = after.fieldValue(f), abs(a - b) > 1e-4 else { continue }
            parts.append("\(ScanFieldGroup.label(for: f)) \(String(format: "%.2f→%.2f", a, b))")
            if parts.count >= 5 { parts.append("…"); break }
        }
        return parts.joined(separator: "  ·  ")
    }
}
