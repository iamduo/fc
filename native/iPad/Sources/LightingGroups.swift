import SwiftUI

// MARK: - PhotoLibrary Milestone 8 On-Device Lighting-Group Integration

extension PhotoLibrary {
    /// Measure read-only scene lighting evidence + pre-scan cast for a user-selected list of frame IDs
    /// on-device via `Darkroom`. Never alters active edits, Lab Tech decisions, or exports.
    func measureLightingEvidence(
        for frameIDs: [String],
        using room: Darkroom = .shared
    ) async throws -> [FrameLightEvidence] {
        var seen = Set<String>()
        var results: [FrameLightEvidence] = []
        results.reserveCapacity(frameIDs.count)
        for id in frameIDs {
            try Task.checkCancellation()
            guard seen.insert(id).inserted, let session = byID[id] else { continue }
            let snap = batchSnapshot(for: session)
            let isProtected = protectionPolicy.isFrameProtected(id)
            let evidence = try await room.measureLightEvidence(
                frame: session.frame,
                edit: session.edit,
                decision: session.activeDecision,
                isProtected: isProtected,
                isIndividualOverride: snap.isIndividualOverride
            )
            results.append(evidence)
        }
        return results
    }

    /// Converts explicitly accepted lighting-group proposals into a standard frozen `BatchProposal`
    /// and commits resolved per-frame Scan `warmth` & `tint` as one atomic undoable/redoable operation.
    /// Exposure, density, and Lab Tech decisions remain strictly local to each frame.
    @discardableResult
    func commitLightingGroupAnalysis(
        _ analysis: LightingAnalysisResult,
        evidence: [FrameLightEvidence]
    ) throws -> BatchUndoOperation? {
        var snapshotsByID: [String: BatchFrameSnapshot] = [:]
        snapshotsByID.reserveCapacity(evidence.count)
        for ev in evidence {
            if let session = byID[ev.frame_id] {
                snapshotsByID[ev.frame_id] = batchSnapshot(for: session)
            }
        }
        var batch = LightingGroupAnalyzer.toBatchProposal(
            analysis: analysis,
            snapshotsByID: snapshotsByID,
            policy: protectionPolicy
        )
        return try commitBatchProposal(&batch)
    }
}

// MARK: - Opt-In Lighting-Group Review Sheet

struct LightingGroupsSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    let frameIDs: [String]
    var initialEvidence: [FrameLightEvidence]? = nil
    var onCommitted: ((BatchUndoOperation) -> Void)? = nil

    @State private var loading = false
    @State private var errorMessage: String? = nil
    @State private var evidence: [FrameLightEvidence] = []
    @State private var sourceMode: BalanceSourceMode = .lightingGroup
    @State private var referenceID: String? = nil
    @State private var strength: Double = 1.0
    @State private var allowRefinement = false
    @State private var manualGroups: [[String]]? = nil
    @State private var excludedIDs: Set<String> = []
    @State private var selectedForSplit: Set<String> = []
    @State private var selectedGroupsForMerge: Set<Int> = []

    init(
        frameIDs: [String],
        initialEvidence: [FrameLightEvidence]? = nil,
        onCommitted: ((BatchUndoOperation) -> Void)? = nil
    ) {
        self.frameIDs = frameIDs
        self.initialEvidence = initialEvidence
        self.onCommitted = onCommitted
        _evidence = State(initialValue: initialEvidence ?? [])
    }

    private var analysis: LightingAnalysisResult {
        LightingGroupAnalyzer.analyze(
            frames: evidence,
            sourceMode: sourceMode,
            referenceID: referenceID,
            strength: strength,
            allowRefinement: allowRefinement,
            manualGroups: manualGroups,
            excludedIDs: excludedIDs
        )
    }

    private var currentPartitions: [[String]] {
        manualGroups ?? analysis.groups.map(\.memberIDs)
    }

    var body: some View {
        let res = analysis
        VStack(spacing: 0) {
            headerBar(res)
            controlsBar(res)
            if !res.suddenBoundaries.isEmpty {
                suddenBoundaryBanner(count: res.suddenBoundaries.count)
            }
            if let errorMessage {
                errorBanner(errorMessage)
            }
            if !res.groups.isEmpty {
                groupingToolbar
            }
            Divider().overlay(Color.rule)
            contentBody(res)
            Divider().overlay(Color.rule)
            footerBar(res)
        }
        .background(Color(white: 0.09))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .task {
            if referenceID == nil {
                referenceID = library.pinnedReference?.frameID ?? frameIDs.first
            }
            guard evidence.isEmpty, initialEvidence == nil else { return }
            await measureEvidence()
        }
    }

    private func measureEvidence() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let measured = try await library.measureLightingEvidence(for: frameIDs)
            evidence = measured
            if referenceID == nil || !measured.contains(where: { $0.frame_id == referenceID }) {
                referenceID = library.pinnedReference.flatMap { ref in
                    measured.contains(where: { $0.frame_id == ref.frameID }) ? ref.frameID : nil
                } ?? measured.first?.frame_id
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Header & Controls

    private func headerBar(_ res: LightingAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Lighting Groups")
                        .font(.system(size: 20, weight: .semibold))
                    Text("Opt-in conservative color balance from scene evidence. Exposure, density, and Lab Tech stay local to each frame.")
                        .font(.caption)
                        .foregroundStyle(Color.silver)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    Task { await measureEvidence() }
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
                .disabled(loading)
                .opacity(loading ? 0.5 : 1)
                .accessibilityIdentifier("lighting-groups-refresh")
            }

            HStack(spacing: 8) {
                countPill("Apply", res.applyCount, tint: Color.marker)
                countPill("Hold", res.holdCount, tint: Color.silver)
                countPill("Abstain", res.abstainCount, tint: .orange)
                if !res.groups.isEmpty {
                    countPill("Groups", res.groups.count, tint: .white)
                }
                Spacer()
            }
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 10)
    }

    private func controlsBar(_ res: LightingAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Balance source", selection: $sourceMode) {
                ForEach(BalanceSourceMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("lighting-groups-source")

            if sourceMode == .referenceFrame && !evidence.isEmpty {
                HStack(spacing: 10) {
                    Text("Reference frame")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.silver)
                    Menu {
                        ForEach(evidence) { ev in
                            Button {
                                referenceID = ev.frame_id
                            } label: {
                                let wt = String(format: "W %+.2f · T %+.2f", ev.current_warmth, ev.current_tint)
                                if ev.frame_id == referenceID {
                                    Label("\(ev.title) (\(wt))", systemImage: "checkmark")
                                } else {
                                    Text("\(ev.title) (\(wt))")
                                }
                            }
                        }
                    } label: {
                        let chosen = evidence.first { $0.frame_id == referenceID } ?? evidence.first
                        HStack(spacing: 6) {
                            Text(chosen.map {
                                String(format: "%@  ·  W %+.2f  T %+.2f", $0.title, $0.current_warmth, $0.current_tint)
                            } ?? "Choose reference")
                                .font(.caption.monospaced())
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(Color.silver)
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.5))
                    }
                    .accessibilityIdentifier("lighting-groups-reference-picker")
                    Spacer()
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    strengthControl
                    Divider().frame(height: 24).overlay(Color.rule)
                    refinementControl
                }
                VStack(alignment: .leading, spacing: 8) {
                    strengthControl
                    refinementControl
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12)
    }

    private var strengthControl: some View {
        HStack(spacing: 10) {
            Text("Strength")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.silver)
            Slider(value: $strength, in: 0...1, step: 0.05)
                .tint(Color.marker)
                .frame(minWidth: 120, maxWidth: 200)
                .accessibilityLabel("Balance strength")
                .accessibilityIdentifier("lighting-groups-strength")
            Text("\(Int((strength * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(Color.marker)
                .frame(width: 40, alignment: .trailing)
        }
    }

    private var refinementControl: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $allowRefinement) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Per-frame refinement")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Bounded ±0.06 residual tweak on high-confidence frames")
                        .font(.caption2)
                        .foregroundStyle(Color.silver)
                        .lineLimit(1)
                }
            }
            .tint(Color.marker)
            .accessibilityIdentifier("lighting-groups-refinement")
        }
    }

    private func suddenBoundaryBanner(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.horizontal.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text("Sudden scene change detected at \(count) \(count == 1 ? "boundary" : "boundaries"). Roll stock is never treated as proof of shared lighting.")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.orange.opacity(0.14))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(Color.orange.opacity(0.18))
    }

    private var groupingToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    manualGroups = LightingGroupAnalyzer.splitGroups(currentPartitions, moving: selectedForSplit)
                    selectedForSplit.removeAll()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.branch")
                        Text("Split Selected (\(selectedForSplit.count))")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedForSplit.isEmpty ? Color.silver.opacity(0.55) : .white)
                    .padding(.horizontal, 11).frame(height: 32)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.5))
                }
                .disabled(selectedForSplit.isEmpty)
                .accessibilityIdentifier("lighting-groups-split")

                Button {
                    manualGroups = LightingGroupAnalyzer.mergeGroups(currentPartitions, indices: selectedGroupsForMerge)
                    selectedGroupsForMerge.removeAll()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.merge")
                        Text("Merge Groups (\(selectedGroupsForMerge.count))")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selectedGroupsForMerge.count < 2 ? Color.silver.opacity(0.55) : .white)
                    .padding(.horizontal, 11).frame(height: 32)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.5))
                }
                .disabled(selectedGroupsForMerge.count < 2)
                .accessibilityIdentifier("lighting-groups-merge")

                if manualGroups != nil || !excludedIDs.isEmpty {
                    Button {
                        manualGroups = nil
                        excludedIDs.removeAll()
                        selectedForSplit.removeAll()
                        selectedGroupsForMerge.removeAll()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                            Text("Reset Grouping")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.marker)
                        .padding(.horizontal, 11).frame(height: 32)
                        .background(Color.marker.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.marker.opacity(0.4), lineWidth: 0.5))
                    }
                    .accessibilityIdentifier("lighting-groups-reset")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    // MARK: - Group List & Frame Proposal Rows

    @ViewBuilder
    private func contentBody(_ res: LightingAnalysisResult) -> some View {
        if loading {
            VStack(spacing: 12) {
                ProgressView().tint(Color.marker)
                Text("Measuring scene lighting evidence…")
                    .font(.subheadline)
                    .foregroundStyle(Color.silver)
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
        } else if res.groups.isEmpty {
            VStack(spacing: 8) {
                Text("No frames to analyze")
                    .font(.headline)
                Text("Select frames in the contact sheet, then choose Lighting Groups from Batch Sync.")
                    .font(.caption)
                    .foregroundStyle(Color.silver)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(res.groups.enumerated()), id: \.element.id) { idx, grp in
                        let props = res.proposals.filter { $0.groupID == grp.id }
                        groupCard(index: idx, group: grp, proposals: props)
                    }
                }
                .padding(16)
            }
        }
    }

    private func groupCard(
        index: Int,
        group: LightingGroupCluster,
        proposals: [LightingFrameProposal]
    ) -> some View {
        let checkedForMerge = selectedGroupsForMerge.contains(index)
        let contributorSet = Set(group.contributorIDs)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    if checkedForMerge { selectedGroupsForMerge.remove(index) }
                    else { selectedGroupsForMerge.insert(index) }
                } label: {
                    Image(systemName: checkedForMerge ? "checkmark.square.fill" : "square")
                        .font(.system(size: 18))
                        .foregroundStyle(checkedForMerge ? Color.marker : Color.silver)
                        .frame(width: 28, height: 30)
                }
                .accessibilityLabel(checkedForMerge ? "Deselect \(group.name) for merge" : "Select \(group.name) for merge")

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(group.name)
                            .font(.system(size: 15, weight: .semibold))
                        Text(ScanOutputLabels.title(for: group.outputID))
                            .font(.caption2.monospaced())
                            .foregroundStyle(Color.silver)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        if group.isManual {
                            Text("Manual")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.marker)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.marker.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Contributors: \(group.contributorIDs.count)/\(group.memberIDs.count)")
                            .foregroundStyle(group.contributorIDs.count >= 2 ? .white.opacity(0.85) : .orange)
                        if !group.excludedIDs.isEmpty {
                            Text("·").foregroundStyle(Color.silver)
                            Text("Excluded/Exceptions: \(group.excludedIDs.count)")
                                .foregroundStyle(Color.silver)
                        }
                    }
                    .font(.caption.monospacedDigit())
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "Group W %+.2f  T %+.2f", group.groupWarmth, group.groupTint))
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.marker)
                    Text(String(format: "Confidence %.0f%%", group.meanConfidence * 100))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.silver)
                }
            }

            VStack(spacing: 8) {
                ForEach(proposals) { prop in
                    proposalRow(prop: prop, isContributor: contributorSet.contains(prop.frameID))
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(checkedForMerge ? Color.marker.opacity(0.6) : Color.rule, lineWidth: checkedForMerge ? 1 : 0.5))
    }

    private func proposalRow(prop: LightingFrameProposal, isContributor: Bool) -> some View {
        let isExcluded = excludedIDs.contains(prop.frameID)
        let checkedForSplit = selectedForSplit.contains(prop.frameID)
        let session = library.byID[prop.frameID]

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    if checkedForSplit { selectedForSplit.remove(prop.frameID) }
                    else { selectedForSplit.insert(prop.frameID) }
                } label: {
                    Image(systemName: checkedForSplit ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(checkedForSplit ? Color.marker : Color.silver.opacity(0.7))
                        .frame(width: 26, height: 30)
                }
                .accessibilityLabel(checkedForSplit ? "Deselect \(prop.title) for split" : "Select \(prop.title) for split")

                if let session {
                    if prop.status == .apply {
                        let afterEdit = previewBalanceEdit(for: session, warmth: prop.targetWarmth, tint: prop.targetTint)
                        HStack(spacing: 4) {
                            ContactImage(session: session, fill: true, editOverride: session.edit)
                                .frame(width: 48, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.rule, lineWidth: 0.5))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.marker)
                            ContactImage(session: session, fill: true, editOverride: afterEdit)
                                .frame(width: 48, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.marker.opacity(0.65), lineWidth: 0.75))
                        }
                    } else {
                        ContactImage(session: session, fill: true, editOverride: session.edit)
                            .frame(width: 48, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.rule, lineWidth: 0.5))
                            .opacity(isExcluded ? 0.45 : 0.85)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(prop.title)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        decisionBadge(prop.status)
                        if isContributor && !isExcluded {
                            Text("Contributor")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.white.opacity(0.10), in: Capsule())
                        }
                    }

                    Text(prop.reason)
                        .font(.caption)
                        .foregroundStyle(Color.silver)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "W %+.2f → %+.2f", prop.currentWarmth, prop.targetWarmth))
                        .foregroundStyle(prop.status == .apply ? .white : Color.silver)
                    Text(String(format: "T %+.2f → %+.2f", prop.currentTint, prop.targetTint))
                        .foregroundStyle(prop.status == .apply ? .white.opacity(0.9) : Color.silver)
                }
                .font(.system(size: 11.5, design: .monospaced))

                Button {
                    if isExcluded { excludedIDs.remove(prop.frameID) }
                    else { excludedIDs.insert(prop.frameID) }
                } label: {
                    Text(isExcluded ? "Include" : "Exclude")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isExcluded ? Color.marker : .white)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(isExcluded ? Color.marker.opacity(0.14) : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(isExcluded ? Color.marker.opacity(0.45) : Color.rule, lineWidth: 0.5))
                }
                .accessibilityLabel(isExcluded ? "Include \(prop.title)" : "Exclude \(prop.title)")
            }

            if !prop.exceptions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(prop.exceptions) { ex in
                            Text(ex.label)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                .background(Color.orange.opacity(0.15), in: Capsule())
                        }
                    }
                }
                .padding(.leading, 36)
            }
        }
        .padding(10)
        .background(Color.white.opacity(prop.status == .apply ? 0.055 : 0.025), in: RoundedRectangle(cornerRadius: 8))
    }

    private func previewBalanceEdit(for session: Session, warmth: Double, tint: Double) -> Edit {
        var next = session.edit
        var scan = next.activeScan ?? .identity
        scan.warmth = warmth
        scan.tint = tint
        next.storeScan(scan.isIdentity ? nil : scan)
        return next
    }

    // MARK: - Footer & Badges

    private func footerBar(_ res: LightingAnalysisResult) -> some View {
        HStack(spacing: 12) {
            Button("Cancel") { dismiss() }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.silver)
                .padding(.horizontal, 16).frame(height: 44)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityIdentifier("lighting-groups-cancel")

            Spacer()

            Text("Accepting stores resolved warmth & tint per frame in 1 undoable step. Later group edits cannot alter accepted frames.")
                .font(.caption2)
                .foregroundStyle(Color.silver)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)

            Button {
                do {
                    if let op = try library.commitLightingGroupAnalysis(res, evidence: evidence) {
                        onCommitted?(op)
                    }
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                }
            } label: {
                Text(res.applyCount == 0 ? "Accept & Apply" : "Accept & Apply (\(res.applyCount))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 20).frame(height: 44)
                    .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
            }
            .disabled(res.applyCount == 0 || loading)
            .opacity((res.applyCount == 0 || loading) ? 0.45 : 1)
            .accessibilityIdentifier("lighting-groups-apply")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func countPill(_ label: String, _ count: Int, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(label).font(.caption).foregroundStyle(Color.silver)
            Text("\(count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(count > 0 ? tint : Color.silver)
        }
        .padding(.horizontal, 9).frame(height: 26)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.rule, lineWidth: 0.5))
    }

    private func decisionBadge(_ status: LightingDecisionStatus) -> some View {
        let tint: Color = status == .apply ? Color.marker : (status == .hold ? Color.silver : .orange)
        return Text(status.rawValue)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(status == .apply ? .black : tint)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(status == .apply ? Color.marker : tint.opacity(0.16), in: Capsule())
    }
}
