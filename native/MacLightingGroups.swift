import AppKit
import SwiftUI

extension Studio {
    /// Measure scene lighting evidence + pre-scan cast for a selection of frames via the local worker.
    /// Read-only analysis — never alters active edits, Lab Tech decisions, or exports.
    func measureLightingEvidence(for frameIDs: [String]) async throws -> [FrameLightEvidence] {
        var specs: [Object] = []
        for id in frameIDs {
            guard let frame = library.frames[id] else { continue }
            var row: Object = [
                "id": frame.id,
                "title": frame.url.lastPathComponent,
                "source": frame.url.path,
                "settings": frame.edit.json,
                "protected": protectionPolicy.isFrameProtected(id),
                "individual": frame.individual,
            ]
            if let frozen = frame.frozen { row["frozen"] = frozen }
            specs.append(row)
        }
        guard !specs.isEmpty else { return [] }
        let (reply, _) = try await callWorkerDirect([
            "mode": "lighting_groups",
            "edge": 280,
            "frames": specs,
        ])
        let rows = reply["evidence"] as? [Object] ?? []
        return rows.compactMap { FrameLightEvidence.parse($0) }
    }
}

/// Opt-in Mac Contact-Sheet review dialog for Roll Analysis by Lighting Group.
/// Supports This frame / Reference frame / Lighting group sources, manual split/merge/exclude,
/// adjustable strength, optional per-frame refinement, Apply/Hold/Abstain transparency, and single-step Undo.
struct MacLightingGroupsSheet: View {
    @ObservedObject var m: Studio
    let frameIDs: [String]
    let initialEvidence: [FrameLightEvidence]?
    @Environment(\.dismiss) private var dismiss

    @ViewState private var loading = false
    @ViewState private var errorText: String? = nil
    @ViewState private var evidence: [FrameLightEvidence] = []
    @ViewState private var sourceMode: BalanceSourceMode = .lightingGroup
    @ViewState private var referenceID: String? = nil
    @ViewState private var strength: Double = 1.0
    @ViewState private var allowRefinement = false
    @ViewState private var manualGroups: [[String]]? = nil
    @ViewState private var excludedIDs: Set<String> = []
    @ViewState private var selectedForSplit: Set<String> = []
    @ViewState private var selectedGroupsForMerge: Set<Int> = []

    init(m: Studio, frameIDs: [String], initialEvidence: [FrameLightEvidence]? = nil) {
        self.m = m
        self.frameIDs = frameIDs
        self.initialEvidence = initialEvidence
        self._evidence = ViewState(initialValue: initialEvidence ?? [])
        self._referenceID = ViewState(initialValue: m.pinnedReference?.frameID ?? frameIDs.first)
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Roll Analysis by Lighting Group").font(.system(size: 16, weight: .semibold))
                    Text("Opt-in conservative color balance from scene evidence. Exposure, density, and Lab Tech stay local to each frame.")
                        .font(.system(size: 11)).foregroundStyle(silver)
                }
                Spacer()
                HStack(spacing: 6) {
                    statusPill("Apply", res.applyCount, accent)
                    statusPill("Hold", res.holdCount, silver)
                    statusPill("Abstain", res.abstainCount, .orange)
                }
            }

            // Source selector + Strength + Optional per-frame refinement
            HStack(spacing: 14) {
                Picker("Source", selection: $sourceMode) {
                    ForEach(BalanceSourceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 310)

                HStack(spacing: 6) {
                    Text("Strength").font(.system(size: 11)).foregroundStyle(silver)
                    Slider(value: $strength, in: 0...1).frame(width: 96)
                    Text("\(Int((strength * 100).rounded()))%")
                        .font(.system(size: 11).monospacedDigit()).frame(width: 34, alignment: .trailing)
                }

                Toggle("Per-frame refinement", isOn: $allowRefinement)
                    .toggleStyle(.checkbox).font(.system(size: 11))
                    .help("Allow a bounded ±0.06 residual refinement on high-confidence non-mixed frames")
            }

            if sourceMode == .referenceFrame && !evidence.isEmpty {
                HStack(spacing: 8) {
                    Text("Reference frame:").font(.system(size: 11)).foregroundStyle(silver)
                    Picker("", selection: Binding(
                        get: { referenceID ?? evidence.first?.frame_id ?? "" },
                        set: { referenceID = $0 }
                    )) {
                        ForEach(evidence) { ev in
                            Text("\(ev.title) (W \(String(format: "%+.2f", ev.current_warmth)), T \(String(format: "%+.2f", ev.current_tint)))")
                                .tag(ev.frame_id)
                        }
                    }
                    .labelsHidden().frame(maxWidth: 340)
                }
            }

            if !res.suddenBoundaries.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.fill").font(.system(size: 11)).foregroundStyle(.orange)
                    Text("Sudden scene change detected at \(res.suddenBoundaries.count) boundary point(s). Roll stock is never treated as proof of shared light.")
                        .font(.system(size: 10)).foregroundStyle(.orange)
                }
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            if let err = errorText {
                Text(err).font(.system(size: 11)).foregroundStyle(accent)
            }

            // Manual Split / Merge / Reset controls
            if !res.groups.isEmpty {
                HStack(spacing: 8) {
                    Button("Split selected frames (\(selectedForSplit.count))") {
                        manualGroups = LightingGroupAnalyzer.splitGroups(currentPartitions, moving: selectedForSplit)
                        selectedForSplit.removeAll()
                    }
                    .disabled(selectedForSplit.isEmpty)

                    Button("Merge checked groups (\(selectedGroupsForMerge.count))") {
                        manualGroups = LightingGroupAnalyzer.mergeGroups(currentPartitions, indices: selectedGroupsForMerge)
                        selectedGroupsForMerge.removeAll()
                    }
                    .disabled(selectedGroupsForMerge.count < 2)

                    if manualGroups != nil || !excludedIDs.isEmpty {
                        Button("Reset grouping") {
                            manualGroups = nil
                            excludedIDs.removeAll()
                            selectedForSplit.removeAll()
                            selectedGroupsForMerge.removeAll()
                        }
                    }
                    Spacer()
                }
                .font(.system(size: 11)).buttonStyle(.bordered)
            }

            if loading {
                HStack { Spacer(); ProgressView("Measuring scene lighting evidence…"); Spacer() }
                    .frame(minHeight: 260)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(res.groups.enumerated()), id: \.element.id) { idx, grp in
                            groupCard(index: idx, group: grp, proposals: res.proposals.filter { $0.groupID == grp.id })
                        }
                    }
                }
                .frame(minHeight: 280)
            }

            HStack {
                Text("Apply saves Digital Warmth and Digital Tint for each frame in one undoable step. Later group edits leave accepted frames unchanged.")
                    .font(.system(size: 10)).foregroundStyle(silver)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Accept & Apply (\(res.applyCount))") {
                    commitAccepted(res)
                }
                .buttonStyle(.borderedProminent).tint(accent)
                .disabled(res.applyCount == 0 || loading)
            }
        }
        .padding(20).frame(width: 780, height: 610)
        .background(graphite).foregroundStyle(.white).preferredColorScheme(.dark)
        .task {
            guard evidence.isEmpty, initialEvidence == nil else { return }
            loading = true
            defer { loading = false }
            do {
                evidence = try await m.measureLightingEvidence(for: frameIDs)
                if referenceID == nil { referenceID = m.pinnedReference?.frameID ?? evidence.first?.frame_id }
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func groupCard(index: Int, group: LightingGroupCluster, proposals: [LightingFrameProposal]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { selectedGroupsForMerge.contains(index) },
                    set: { on in if on { selectedGroupsForMerge.insert(index) } else { selectedGroupsForMerge.remove(index) } }
                ))
                .labelsHidden().toggleStyle(.checkbox)

                Text(group.name).font(.system(size: 12, weight: .semibold))
                Text("· \(group.outputID)").font(.system(size: 10)).foregroundStyle(silver)
                Text("· Contributors: \(group.contributorIDs.count)/\(group.memberIDs.count)")
                    .font(.system(size: 10)).foregroundStyle(group.contributorIDs.count >= 2 ? .white.opacity(0.85) : .orange)
                if !group.excludedIDs.isEmpty {
                    Text("· Excluded/Exceptions: \(group.excludedIDs.count)").font(.system(size: 10)).foregroundStyle(silver)
                }
                Spacer()
                Text(String(format: "Group W %+.2f / T %+.2f · conf %.0f%%",
                            group.groupWarmth, group.groupTint, group.meanConfidence * 100))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(accent)
            }

            ForEach(proposals) { prop in
                let isExc = excludedIDs.contains(prop.frameID)
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { selectedForSplit.contains(prop.frameID) },
                        set: { on in if on { selectedForSplit.insert(prop.frameID) } else { selectedForSplit.remove(prop.frameID) } }
                    ))
                    .labelsHidden().toggleStyle(.checkbox)
                    .help("Select frame for manual Split into its own group")

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(prop.title).font(.system(size: 11, weight: .medium))
                            decisionBadge(prop.status)
                            ForEach(prop.exceptions) { ex in
                                Text(ex.label)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                        }
                        Text(prop.reason).font(.system(size: 10)).foregroundStyle(silver)
                    }
                    Spacer()
                    Text(String(format: "W %+.2f→%+.2f  T %+.2f→%+.2f",
                                prop.currentWarmth, prop.targetWarmth, prop.currentTint, prop.targetTint))
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(prop.status == .apply ? .white : silver)

                    Button(isExc ? "Include" : "Exclude") {
                        if isExc { excludedIDs.remove(prop.frameID) } else { excludedIDs.insert(prop.frameID) }
                    }
                    .font(.system(size: 10)).buttonStyle(.bordered)
                }
                .padding(7)
                .background(Color.white.opacity(prop.status == .apply ? 0.055 : 0.025), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func statusPill(_ title: String, _ count: Int, _ color: Color) -> some View {
        Text("\(title): \(count)")
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func decisionBadge(_ status: LightingDecisionStatus) -> some View {
        let color: Color = status == .apply ? accent : (status == .hold ? silver : .orange)
        return Text(status.rawValue)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(status == .apply ? .black : color)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(status == .apply ? accent : color.opacity(0.15), in: Capsule())
    }

    private func commitAccepted(_ res: LightingAnalysisResult) {
        var snaps: [String: BatchFrameSnapshot] = [:]
        for ev in evidence {
            if let snap = m.batchSnapshot(for: ev.frame_id) { snaps[ev.frame_id] = snap }
        }
        var batch = LightingGroupAnalyzer.toBatchProposal(
            analysis: res, snapshotsByID: snaps, policy: m.protectionPolicy
        )
        do {
            _ = try m.commitBatchProposal(&batch)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
