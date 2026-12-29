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
    @Environment(\.opticalLightTable) private var lightTable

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
        let p = OpticalPalette(lightTable: lightTable)
        let res = analysis
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                headerBar(res, palette: p)
                controlsBar(res, palette: p)
                if !res.suddenBoundaries.isEmpty {
                    suddenBoundaryBanner(count: res.suddenBoundaries.count, palette: p)
                }
                if let errorMessage {
                    errorBanner(errorMessage, palette: p)
                }
                if !res.groups.isEmpty {
                    groupingToolbar(palette: p)
                }
            }
            .background(p.rail)

            OpticalHairline()
            contentBody(res, palette: p)
            OpticalHairline()
            footerBar(res, palette: p)
        }
        .background(p.bg)
        .foregroundStyle(p.ink)
        .preferredColorScheme(lightTable ? .light : .dark)
        .tint(p.signal)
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

    private func headerBar(_ res: LightingAnalysisResult, palette p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            OpticalSheetHeader(
                code: "ROLL ANALYSIS · COLOR BALANCE",
                title: "Lighting Groups",
                subtitle: "Opt-in conservative color balance from scene evidence. Exposure, density, and Lab Tech stay local to each frame."
            ) {
                OpticalSecondaryButton(title: "Refresh", icon: "arrow.clockwise", disabled: loading, height: 34) {
                    Task { await measureEvidence() }
                }
                .accessibilityIdentifier("lighting-groups-refresh")
            }

            HStack(spacing: 8) {
                countPill("Apply", res.applyCount, tint: p.signal, palette: p)
                countPill("Hold", res.holdCount, tint: p.inkSecondary, palette: p)
                countPill("Abstain", res.abstainCount, tint: p.redRay, palette: p)
                if !res.groups.isEmpty {
                    countPill("Groups", res.groups.count, tint: p.ink, palette: p)
                }
                Spacer()
            }
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
    }

    private func controlsBar(_ res: LightingAnalysisResult, palette p: OpticalPalette) -> some View {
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
                    Text("REFERENCE")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(p.inkSecondary)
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
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                                .foregroundStyle(p.inkSecondary)
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                    }
                    .accessibilityIdentifier("lighting-groups-reference-picker")
                    Spacer()
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    strengthControl(p)
                    OpticalHairline(vertical: true).frame(height: 24)
                    refinementControl(p)
                }
                VStack(alignment: .leading, spacing: 8) {
                    strengthControl(p)
                    refinementControl(p)
                }
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12)
    }

    private func strengthControl(_ p: OpticalPalette) -> some View {
        HStack(spacing: 10) {
            Text("STRENGTH")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .tracking(1.0)
                .foregroundStyle(p.inkSecondary)
            Slider(value: $strength, in: 0...1, step: 0.05)
                .tint(p.signal)
                .frame(minWidth: 120, maxWidth: 200)
                .accessibilityLabel("Balance strength")
                .accessibilityIdentifier("lighting-groups-strength")
            Text("\(Int((strength * 100).rounded()))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(p.signal)
                .frame(width: 40, alignment: .trailing)
        }
    }

    private func refinementControl(_ p: OpticalPalette) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Per-frame refinement")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.ink)
                Text("Bounded ±0.06 residual tweak on high-confidence frames")
                    .font(.caption2)
                    .foregroundStyle(p.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            OpticalMeterSwitch(isOn: allowRefinement) {
                allowRefinement.toggle()
            }
            .accessibilityLabel("Per-frame refinement")
            .accessibilityValue(allowRefinement ? "On" : "Off")
            .accessibilityIdentifier("lighting-groups-refinement")
        }
    }

    private func suddenBoundaryBanner(count: Int, palette p: OpticalPalette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "bolt.horizontal.fill")
                .font(.caption)
                .foregroundStyle(p.redRay)
            Text("Sudden scene change detected at \(count) \(count == 1 ? "boundary" : "boundaries"). Roll stock is never treated as proof of shared lighting.")
                .font(.caption)
                .foregroundStyle(p.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(p.redRay.opacity(0.12))
    }

    private func errorBanner(_ message: String, palette p: OpticalPalette) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(p.redRay)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(p.ink)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(p.redRay.opacity(0.15))
    }

    private func groupingToolbar(palette p: OpticalPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                OpticalSecondaryButton(
                    title: "Split Selected (\(selectedForSplit.count))",
                    icon: "arrow.branch",
                    active: !selectedForSplit.isEmpty,
                    disabled: selectedForSplit.isEmpty,
                    height: 32
                ) {
                    manualGroups = LightingGroupAnalyzer.splitGroups(currentPartitions, moving: selectedForSplit)
                    selectedForSplit.removeAll()
                }
                .accessibilityIdentifier("lighting-groups-split")

                OpticalSecondaryButton(
                    title: "Merge Groups (\(selectedGroupsForMerge.count))",
                    icon: "arrow.triangle.merge",
                    active: selectedGroupsForMerge.count >= 2,
                    disabled: selectedGroupsForMerge.count < 2,
                    height: 32
                ) {
                    manualGroups = LightingGroupAnalyzer.mergeGroups(currentPartitions, indices: selectedGroupsForMerge)
                    selectedGroupsForMerge.removeAll()
                }
                .accessibilityIdentifier("lighting-groups-merge")

                if manualGroups != nil || !excludedIDs.isEmpty {
                    OpticalSecondaryButton(
                        title: "Reset Grouping",
                        icon: "arrow.counterclockwise",
                        active: true,
                        height: 32
                    ) {
                        manualGroups = nil
                        excludedIDs.removeAll()
                        selectedForSplit.removeAll()
                        selectedGroupsForMerge.removeAll()
                    }
                    .accessibilityIdentifier("lighting-groups-reset")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    // MARK: - Group List & Frame Proposal Rows

    @ViewBuilder
    private func contentBody(_ res: LightingAnalysisResult, palette p: OpticalPalette) -> some View {
        if loading {
            VStack(spacing: 12) {
                ProgressView().tint(p.signal)
                Text("Measuring scene lighting evidence…")
                    .font(.subheadline)
                    .foregroundStyle(p.inkSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
        } else if res.groups.isEmpty {
            VStack(spacing: 8) {
                Text("No frames to analyze")
                    .font(.headline)
                    .foregroundStyle(p.ink)
                Text("Select frames in the contact sheet, then choose Lighting Groups from Batch Sync.")
                    .font(.caption)
                    .foregroundStyle(p.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(res.groups.enumerated()), id: \.element.id) { idx, grp in
                        let props = res.proposals.filter { $0.groupID == grp.id }
                        groupCard(index: idx, group: grp, proposals: props, palette: p)
                    }
                }
                .padding(16)
            }
        }
    }

    private func groupCard(
        index: Int,
        group: LightingGroupCluster,
        proposals: [LightingFrameProposal],
        palette p: OpticalPalette
    ) -> some View {
        let checkedForMerge = selectedGroupsForMerge.contains(index)
        let contributorSet = Set(group.contributorIDs)

        return OpticalCard(highlighted: checkedForMerge, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    Button {
                        if checkedForMerge { selectedGroupsForMerge.remove(index) }
                        else { selectedGroupsForMerge.insert(index) }
                    } label: {
                        Image(systemName: checkedForMerge ? "checkmark.square.fill" : "square")
                            .font(.system(size: 18))
                            .foregroundStyle(checkedForMerge ? p.signal : p.inkSecondary)
                            .frame(width: 28, height: 30)
                    }
                    .accessibilityLabel(checkedForMerge ? "Deselect \(group.name) for merge" : "Select \(group.name) for merge")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(group.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(p.ink)
                            OpticalTag(text: ScanOutputLabels.title(for: group.outputID))
                            if group.isManual {
                                OpticalTag(text: "Manual", highlighted: true)
                            }
                        }

                        HStack(spacing: 8) {
                            Text("Contributors: \(group.contributorIDs.count)/\(group.memberIDs.count)")
                                .foregroundStyle(group.contributorIDs.count >= 2 ? p.inkSecondary : p.redRay)
                            if !group.excludedIDs.isEmpty {
                                Text("·").foregroundStyle(p.inkTertiary)
                                Text("Excluded/Exceptions: \(group.excludedIDs.count)")
                                    .foregroundStyle(p.inkSecondary)
                            }
                        }
                        .font(.caption.monospacedDigit())
                    }

                    Spacer(minLength: 6)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "Group W %+.2f  T %+.2f", group.groupWarmth, group.groupTint))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(p.signal)
                        Text(String(format: "Confidence %.0f%%", group.meanConfidence * 100))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(p.inkSecondary)
                    }
                }

                OpticalHairline()

                VStack(spacing: 8) {
                    ForEach(proposals) { prop in
                        proposalRow(prop: prop, isContributor: contributorSet.contains(prop.frameID), palette: p)
                    }
                }
            }
        }
    }

    private func proposalRow(prop: LightingFrameProposal, isContributor: Bool, palette p: OpticalPalette) -> some View {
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
                        .foregroundStyle(checkedForSplit ? p.signal : p.inkSecondary.opacity(0.75))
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
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.7))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(p.signal)
                            ContactImage(session: session, fill: true, editOverride: afterEdit)
                                .frame(width: 48, height: 34)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.signal.opacity(0.75), lineWidth: 0.85))
                        }
                    } else {
                        ContactImage(session: session, fill: true, editOverride: session.edit)
                            .frame(width: 48, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.7))
                            .opacity(isExcluded ? 0.45 : 0.85)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(prop.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                        decisionBadge(prop.status, palette: p)
                        if isContributor && !isExcluded {
                            OpticalTag(text: "Contributor")
                        }
                    }

                    Text(prop.reason)
                        .font(.caption)
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "W %+.2f → %+.2f", prop.currentWarmth, prop.targetWarmth))
                        .foregroundStyle(prop.status == .apply ? p.ink : p.inkSecondary)
                    Text(String(format: "T %+.2f → %+.2f", prop.currentTint, prop.targetTint))
                        .foregroundStyle(prop.status == .apply ? p.signal : p.inkSecondary)
                }
                .font(.system(size: 11.5, design: .monospaced).monospacedDigit())

                OpticalSecondaryButton(
                    title: isExcluded ? "Include" : "Exclude",
                    active: isExcluded,
                    height: 30
                ) {
                    if isExcluded { excludedIDs.remove(prop.frameID) }
                    else { excludedIDs.insert(prop.frameID) }
                }
                .accessibilityLabel(isExcluded ? "Include \(prop.title)" : "Exclude \(prop.title)")
            }

            if !prop.exceptions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(prop.exceptions) { ex in
                            Text(ex.label.uppercased())
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(p.redRay)
                                .padding(.horizontal, 7).padding(.vertical, 2.5)
                                .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(p.redRay.opacity(0.35), lineWidth: 0.6))
                        }
                    }
                }
                .padding(.leading, 36)
            }
        }
        .padding(10)
        .background(prop.status == .apply ? p.elevated : p.bg.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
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

    private func footerBar(_ res: LightingAnalysisResult, palette p: OpticalPalette) -> some View {
        HStack(spacing: 12) {
            OpticalSecondaryButton(title: "Cancel", height: 42) { dismiss() }
                .accessibilityIdentifier("lighting-groups-cancel")

            Spacer()

            Text("Accepting stores resolved warmth & tint per frame in 1 undoable step. Later group edits cannot alter accepted frames.")
                .font(.caption2)
                .foregroundStyle(p.inkSecondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)

            OpticalPrimaryButton(
                title: res.applyCount == 0 ? "Accept & Apply" : "Accept & Apply (\(res.applyCount))",
                disabled: res.applyCount == 0 || loading,
                height: 42
            ) {
                do {
                    if let op = try library.commitLightingGroupAnalysis(res, evidence: evidence) {
                        onCommitted?(op)
                    }
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .accessibilityIdentifier("lighting-groups-apply")
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(p.rail)
    }

    private func countPill(_ label: String, _ count: Int, tint: Color, palette p: OpticalPalette) -> some View {
        HStack(spacing: 5) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(p.inkSecondary)
            Text("\(count)")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced).monospacedDigit())
                .foregroundStyle(count > 0 ? tint : p.inkTertiary)
        }
        .padding(.horizontal, 9).frame(height: 26)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
    }

    private func decisionBadge(_ status: LightingDecisionStatus, palette p: OpticalPalette) -> some View {
        switch status {
        case .apply:
            return AnyView(OpticalTag(text: status.rawValue, highlighted: true))
        case .hold:
            return AnyView(OpticalTag(text: status.rawValue, highlighted: false))
        case .abstain:
            return AnyView(
                Text(status.rawValue.uppercased())
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(p.redRay)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(p.redRay.opacity(0.35), lineWidth: 0.6))
            )
        }
    }
}
