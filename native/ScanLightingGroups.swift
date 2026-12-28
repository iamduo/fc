import Foundation

/// Balance source options for roll lighting-group analysis.
enum BalanceSourceMode: String, CaseIterable, Identifiable, Codable {
    case thisFrame = "This frame"
    case referenceFrame = "Reference frame"
    case lightingGroup = "Lighting group"

    var id: String { rawValue }
}

/// Explicit scene/output/protection exception flags surfaced before any commitment.
enum LightingException: String, CaseIterable, Identifiable, Codable, Hashable {
    case mixedLight = "mixed_light"
    case insufficientNeutrals = "insufficient_neutrals"
    case differentOutput = "different_output"
    case clippedSamples = "clipped_samples"
    case suddenSceneChange = "sudden_scene_change"
    case protectedIntent = "protected_intent"
    case lockedEdit = "locked_edit"
    case unsupportedOutput = "unsupported_output"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mixedLight: return "Mixed light"
        case .insufficientNeutrals: return "Low neutrals"
        case .differentOutput: return "Different output"
        case .clippedSamples: return "Clipped"
        case .suddenSceneChange: return "Scene jump"
        case .protectedIntent: return "Protected intent"
        case .lockedEdit: return "Locked"
        case .unsupportedOutput: return "Unsupported"
        }
    }
}

/// Conservative decision status for each frame proposal.
enum LightingDecisionStatus: String, CaseIterable, Identifiable, Codable {
    case apply = "Apply"
    case hold = "Hold"
    case abstain = "Abstain"

    var id: String { rawValue }
}

/// Per-frame scene lighting evidence and post-development pre-scan cast.
/// Mirrors `filmcomputer/lighting_groups.py::FrameLightEvidence` verbatim.
struct FrameLightEvidence: Codable, Identifiable, Equatable {
    var id: String { frame_id }
    let frame_id: String
    let title: String
    let material: String
    let stock_id: String
    let stock_name: String
    let output_id: String
    let output_label: String
    let scene_warmth: Double
    let scene_tint: Double
    let confidence: Double
    let support: Double
    let spread: Double
    let regional_disagreement: Double
    let edge_disagreement: Double
    let mixed: Bool
    let dark_fraction: Double
    let highlight_fraction: Double
    let ev_p50: Double
    let suggested_warmth: Double
    let suggested_tint: Double
    let suggest_reliable: Bool
    let current_warmth: Double
    let current_tint: Double
    let intent: String
    let locks: [String]
    let is_protected: Bool
    let is_virtual: Bool
    let is_individual_override: Bool

    static func parse(_ dict: [String: Any]) -> FrameLightEvidence? {
        guard let fid = dict["frame_id"] as? String else { return nil }
        func dbl(_ k: String, _ fallback: Double = 0) -> Double {
            (dict[k] as? NSNumber)?.doubleValue ?? fallback
        }
        return FrameLightEvidence(
            frame_id: fid,
            title: (dict["title"] as? String) ?? fid,
            material: (dict["material"] as? String) ?? "negative",
            stock_id: (dict["stock_id"] as? String) ?? "",
            stock_name: (dict["stock_name"] as? String) ?? "",
            output_id: (dict["output_id"] as? String) ?? "endura",
            output_label: (dict["output_label"] as? String) ?? "endura",
            scene_warmth: dbl("scene_warmth"),
            scene_tint: dbl("scene_tint"),
            confidence: dbl("confidence"),
            support: dbl("support"),
            spread: dbl("spread"),
            regional_disagreement: dbl("regional_disagreement"),
            edge_disagreement: dbl("edge_disagreement"),
            mixed: (dict["mixed"] as? Bool) ?? false,
            dark_fraction: dbl("dark_fraction"),
            highlight_fraction: dbl("highlight_fraction"),
            ev_p50: dbl("ev_p50"),
            suggested_warmth: dbl("suggested_warmth"),
            suggested_tint: dbl("suggested_tint"),
            suggest_reliable: (dict["suggest_reliable"] as? Bool) ?? false,
            current_warmth: dbl("current_warmth"),
            current_tint: dbl("current_tint"),
            intent: (dict["intent"] as? String) ?? "auto",
            locks: (dict["locks"] as? [String]) ?? [],
            is_protected: (dict["is_protected"] as? Bool) ?? false,
            is_virtual: (dict["is_virtual"] as? Bool) ?? false,
            is_individual_override: (dict["is_individual_override"] as? Bool) ?? false
        )
    }
}

struct LightingGroupCluster: Identifiable, Equatable {
    let id: String
    let name: String
    let outputID: String
    let memberIDs: [String]
    let contributorIDs: [String]
    let excludedIDs: [String]
    let groupWarmth: Double
    let groupTint: Double
    let meanConfidence: Double
    let isManual: Bool
}

struct LightingFrameProposal: Identifiable, Equatable {
    var id: String { frameID }
    let frameID: String
    let title: String
    let groupID: String
    let status: LightingDecisionStatus
    let reason: String
    let exceptions: [LightingException]
    let currentWarmth: Double
    let currentTint: Double
    let groupWarmth: Double
    let groupTint: Double
    let refinedWarmth: Double
    let refinedTint: Double
    let targetWarmth: Double
    let targetTint: Double
    let useRefinement: Bool
    let excluded: Bool
}

struct LightingAnalysisResult: Equatable {
    let sourceMode: BalanceSourceMode
    let groups: [LightingGroupCluster]
    let proposals: [LightingFrameProposal]
    let suddenBoundaries: [String]

    var applyCount: Int { proposals.filter { $0.status == .apply }.count }
    var holdCount: Int { proposals.filter { $0.status == .hold }.count }
    var abstainCount: Int { proposals.filter { $0.status == .abstain }.count }
}

/// Shared Mac + iPad conservative lighting-group clustering & proposal engine.
/// Mirrors `filmcomputer/lighting_groups.py` with identical constants and rules.
enum LightingGroupAnalyzer {
    static let chromaClusterDist = 0.16
    static let suddenChromaJump = 0.22
    static let suddenEVJump = 2.0
    static let minNeutralSupport = 0.04
    static let minContributorConf = 0.20
    static let clippedHighLimit = 0.18
    static let deepDarkLimit = 0.45
    static let holdEpsilon = 0.015
    static let conservativeDamping = 0.80
    static let maxRefinementStep = 0.06

    static func clampWT(_ w: Double, _ t: Double) -> (Double, Double) {
        (min(0.60, max(-0.60, w)), min(0.45, max(-0.45, t)))
    }

    static func weightedMedian(_ values: [Double], weights: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let pairs = zip(values, weights).sorted { $0.0 < $1.0 }
        let total = pairs.reduce(0.0) { $0 + max(1e-6, $1.1) }
        var acc = 0.0
        let half = 0.5 * total
        for (v, w) in pairs {
            acc += max(1e-6, w)
            if acc >= half { return v }
        }
        return pairs.last?.0 ?? 0
    }

    static func isContributor(_ f: FrameLightEvidence) -> Bool {
        guard ScanSupport.canOpenScanWorkspace(material: f.material) else { return false }
        if f.material == "reversal" && f.output_id == "lightbox" { return false }
        if ScanBatchEngine.protectedIntents.contains(f.intent) || f.is_protected || !f.locks.isEmpty { return false }
        if f.mixed || f.regional_disagreement > 0.17 || f.spread > 0.19 { return false }
        if f.support < minNeutralSupport || f.confidence < minContributorConf { return false }
        if f.highlight_fraction > clippedHighLimit || f.dark_fraction > deepDarkLimit { return false }
        return f.suggest_reliable
    }

    static func describeLight(w: Double, t: Double) -> String {
        if w > 0.16 { return "Warm / Tungsten" }
        if w < -0.14 { return "Cool / Shade" }
        if abs(t) > 0.12 { return "Fluorescent / Tinted" }
        return "Daylight / Neutral"
    }

    static func analyze(
        frames: [FrameLightEvidence],
        sourceMode: BalanceSourceMode = .lightingGroup,
        referenceID: String? = nil,
        strength: Double = 1.0,
        allowRefinement: Bool = false,
        manualGroups: [[String]]? = nil,
        excludedIDs: Set<String> = []
    ) -> LightingAnalysisResult {
        guard !frames.isEmpty else {
            return LightingAnalysisResult(sourceMode: sourceMode, groups: [], proposals: [], suddenBoundaries: [])
        }
        let s = min(1.0, max(0.0, strength))
        let byID = Dictionary(uniqueKeysWithValues: frames.map { ($0.frame_id, $0) })

        var sudden: [String] = []
        for i in 1..<frames.count {
            let prev = frames[i - 1], cur = frames[i]
            let chromaJump = hypot(cur.scene_warmth - prev.scene_warmth, cur.scene_tint - prev.scene_tint)
            let evJump = abs(cur.ev_p50 - prev.ev_p50)
            if chromaJump > suddenChromaJump || evJump > suddenEVJump {
                sudden.append(cur.frame_id)
            }
        }
        let suddenSet = Set(sudden)

        var rawClusters: [[String]] = []
        if let manual = manualGroups {
            var seen = Set<String>()
            for grp in manual {
                let clean = grp.filter { byID[$0] != nil && !seen.contains($0) }
                if !clean.isEmpty {
                    rawClusters.append(clean)
                    seen.formUnion(clean)
                }
            }
            let leftover = frames.map(\.frame_id).filter { !seen.contains($0) }
            if !leftover.isEmpty { rawClusters.append(leftover) }
        } else {
            struct Centroid { var material: String; var output: String; var w: Double; var t: Double; var ids: [String] }
            var centroids: [Centroid] = []
            for f in frames {
                var placed = false
                if ScanSupport.canOpenScanWorkspace(material: f.material),
                   !(f.material == "reversal" && f.output_id == "lightbox") {
                    var bestIdx = -1
                    var bestDist = chromaClusterDist
                    for (idx, c) in centroids.enumerated() where c.material == f.material && c.output == f.output_id {
                        let d = hypot(f.scene_warmth - c.w, f.scene_tint - c.t)
                        if d <= bestDist {
                            bestDist = d
                            bestIdx = idx
                        }
                    }
                    if bestIdx >= 0 {
                        centroids[bestIdx].ids.append(f.frame_id)
                        let n = Double(centroids[bestIdx].ids.count)
                        centroids[bestIdx].w = (centroids[bestIdx].w * (n - 1) + f.scene_warmth) / n
                        centroids[bestIdx].t = (centroids[bestIdx].t * (n - 1) + f.scene_tint) / n
                        placed = true
                    }
                }
                if !placed {
                    centroids.append(Centroid(material: f.material, output: f.output_id, w: f.scene_warmth, t: f.scene_tint, ids: [f.frame_id]))
                }
            }
            rawClusters = centroids.map(\.ids)
        }

        var groups: [LightingGroupCluster] = []
        var proposals: [LightingFrameProposal] = []
        let refFrame = referenceID.flatMap { byID[$0] }

        for (gi, memberIDs) in rawClusters.enumerated() {
            let members = memberIDs.compactMap { byID[$0] }
            var outCounts: [String: Int] = [:]
            for m in members { outCounts[m.output_id, default: 0] += 1 }
            let domOut = outCounts.max(by: { $0.value < $1.value })?.key ?? (members.first?.output_id ?? "endura")

            let contributors = members.filter { !excludedIDs.contains($0.frame_id) && $0.output_id == domOut && isContributor($0) }
            let contribSet = Set(contributors.map(\.frame_id))
            let excMembers = members.map(\.frame_id).filter { excludedIDs.contains($0) || !contribSet.contains($0) }

            let gw: Double
            let gt: Double
            let meanConf: Double
            let meanSW: Double
            let meanST: Double
            if !contributors.isEmpty {
                let ws = contributors.map(\.suggested_warmth)
                let ts = contributors.map(\.suggested_tint)
                let wts = contributors.map { max(0.1, $0.confidence) }
                let clamped = clampWT(weightedMedian(ws, weights: wts) * conservativeDamping,
                                      weightedMedian(ts, weights: wts) * conservativeDamping)
                gw = clamped.0
                gt = clamped.1
                meanConf = contributors.reduce(0.0) { $0 + $1.confidence } / Double(contributors.count)
                meanSW = contributors.reduce(0.0) { $0 + $1.scene_warmth } / Double(contributors.count)
                meanST = contributors.reduce(0.0) { $0 + $1.scene_tint } / Double(contributors.count)
            } else {
                gw = 0; gt = 0; meanConf = 0
                meanSW = members.reduce(0.0) { $0 + $1.scene_warmth } / Double(max(1, members.count))
                meanST = members.reduce(0.0) { $0 + $1.scene_tint } / Double(max(1, members.count))
            }

            let gid = "group-\(gi + 1)"
            let gname = "Group \(gi + 1) · \(describeLight(w: meanSW, t: meanST))"
            groups.append(LightingGroupCluster(
                id: gid, name: gname, outputID: domOut,
                memberIDs: memberIDs, contributorIDs: contributors.map(\.frame_id),
                excludedIDs: excMembers, groupWarmth: gw, groupTint: gt,
                meanConfidence: meanConf, isManual: manualGroups != nil
            ))

            for m in members {
                var ex: [LightingException] = []
                if !ScanSupport.canOpenScanWorkspace(material: m.material) || (m.material == "reversal" && m.output_id == "lightbox") {
                    ex.append(.unsupportedOutput)
                }
                if m.output_id != domOut { ex.append(.differentOutput) }
                if m.mixed || m.regional_disagreement > 0.17 || m.spread > 0.19 { ex.append(.mixedLight) }
                if m.support < minNeutralSupport || m.confidence < minContributorConf { ex.append(.insufficientNeutrals) }
                if m.highlight_fraction > clippedHighLimit || m.dark_fraction > deepDarkLimit { ex.append(.clippedSamples) }
                if suddenSet.contains(m.frame_id) { ex.append(.suddenSceneChange) }
                if ScanBatchEngine.protectedIntents.contains(m.intent) { ex.append(.protectedIntent) }
                if !m.locks.isEmpty { ex.append(.lockedEdit) }

                let isExc = excludedIDs.contains(m.frame_id)
                let baseWT: (Double, Double)
                switch sourceMode {
                case .thisFrame:
                    baseWT = clampWT(m.suggested_warmth * conservativeDamping, m.suggested_tint * conservativeDamping)
                case .referenceFrame:
                    if let ref = refFrame { baseWT = (ref.current_warmth, ref.current_tint) }
                    else { baseWT = (m.current_warmth, m.current_tint) }
                case .lightingGroup:
                    baseWT = (gw, gt)
                }

                var refWT = baseWT
                if allowRefinement && isContributor(m) && m.confidence >= 0.45 {
                    let dw = min(maxRefinementStep, max(-maxRefinementStep, (m.suggested_warmth * conservativeDamping - baseWT.0) * 0.35))
                    let dt = min(maxRefinementStep, max(-maxRefinementStep, (m.suggested_tint * conservativeDamping - baseWT.1) * 0.35))
                    refWT = clampWT(baseWT.0 + dw, baseWT.1 + dt)
                }

                let chosen = allowRefinement ? refWT : baseWT
                var eff = clampWT(
                    m.current_warmth + (chosen.0 - m.current_warmth) * s,
                    m.current_tint + (chosen.1 - m.current_tint) * s
                )

                var status: LightingDecisionStatus = .apply
                var reason = "Conservative balance from \(contributors.count) agreeing frame(s)"
                if ex.contains(.unsupportedOutput) {
                    status = .abstain; reason = "Finish is unavailable for this output or untouched Lightbox"
                } else if isExc {
                    status = .hold; reason = "Manually excluded from group balance"
                } else if m.is_protected || m.is_virtual || m.is_individual_override {
                    status = .hold; reason = "Protected frame or custom stock override"
                } else if ex.contains(.lockedEdit) {
                    status = .hold; reason = "Lab Tech lock active on frame"
                } else if ex.contains(.protectedIntent) {
                    status = .hold; reason = "Protected \(m.intent) intent preserved"
                } else if ex.contains(.differentOutput) && sourceMode == .lightingGroup {
                    status = .abstain; reason = "Different output (\(m.output_id) vs \(domOut))"
                } else if sourceMode == .referenceFrame && refFrame == nil {
                    status = .abstain; reason = "No reference frame selected"
                } else if sourceMode == .referenceFrame, let ref = refFrame, ref.material != m.material {
                    status = .abstain; reason = "Incompatible material vs reference"
                } else if sourceMode == .lightingGroup && contributors.count < 2 {
                    status = .abstain; reason = "Need at least 2 agreeing frames for group consensus"
                } else if sourceMode == .lightingGroup && meanConf < 0.25 {
                    status = .abstain; reason = "Low group neutral confidence"
                } else if ex.contains(.mixedLight) {
                    status = .abstain; reason = "Mixed or conflicting light detected"
                } else if ex.contains(.clippedSamples) {
                    status = .abstain; reason = "Clipped highlights or deep darks limit reliable balance"
                } else if sourceMode == .thisFrame && (!m.suggest_reliable || ex.contains(.insufficientNeutrals)) {
                    status = .abstain; reason = "Insufficient neutral evidence on this frame"
                } else if abs(eff.0 - m.current_warmth) < holdEpsilon && abs(eff.1 - m.current_tint) < holdEpsilon {
                    status = .hold; reason = "Already within neutral tolerance"
                }

                if status != .apply {
                    eff = (m.current_warmth, m.current_tint)
                }

                proposals.append(LightingFrameProposal(
                    frameID: m.frame_id, title: m.title, groupID: gid,
                    status: status, reason: reason, exceptions: ex,
                    currentWarmth: m.current_warmth, currentTint: m.current_tint,
                    groupWarmth: baseWT.0, groupTint: baseWT.1,
                    refinedWarmth: refWT.0, refinedTint: refWT.1,
                    targetWarmth: eff.0, targetTint: eff.1,
                    useRefinement: allowRefinement, excluded: isExc
                ))
            }
        }

        return LightingAnalysisResult(
            sourceMode: sourceMode, groups: groups,
            proposals: proposals, suddenBoundaries: sudden
        )
    }

    /// Manual split: move `frameIDs` out of their current group into a dedicated new group.
    static func splitGroups(_ current: [[String]], moving frameIDs: Set<String>) -> [[String]] {
        var out: [[String]] = []
        var moved: [String] = []
        for grp in current {
            let kept = grp.filter { !frameIDs.contains($0) }
            let splitOut = grp.filter { frameIDs.contains($0) }
            if !kept.isEmpty { out.append(kept) }
            moved.append(contentsOf: splitOut)
        }
        if !moved.isEmpty { out.append(moved) }
        return out
    }

    /// Manual merge: combine the specified group indices into one group.
    static func mergeGroups(_ current: [[String]], indices: Set<Int>) -> [[String]] {
        guard indices.count >= 2 else { return current }
        let sorted = indices.sorted()
        let first = sorted[0]
        var merged: [String] = []
        var out: [[String]] = []
        for (i, grp) in current.enumerated() {
            if indices.contains(i) {
                merged.append(contentsOf: grp)
                if i == first { out.append([]) }
            } else {
                out.append(grp)
            }
        }
        if let placeholder = out.firstIndex(where: \.isEmpty) {
            out[placeholder] = merged
        } else if !merged.isEmpty {
            out.append(merged)
        }
        return out
    }

    /// Convert explicitly accepted `Apply` proposals into a standard frozen `BatchProposal`
    /// that stores resolved per-frame `warmth` & `tint` via atomic single-step group Undo/Redo.
    /// Exposure, density, and Lab Tech remain strictly local to each frame.
    static func toBatchProposal(
        analysis: LightingAnalysisResult,
        snapshotsByID: [String: BatchFrameSnapshot],
        policy: BatchProtectionPolicy
    ) -> BatchProposal {
        var items: [BatchFrameProposal] = []
        for p in analysis.proposals {
            guard let snap = snapshotsByID[p.frameID] else { continue }
            guard p.status == .apply else {
                items.append(BatchFrameProposal(
                    frameID: snap.id, title: snap.title,
                    stockLabel: "\(snap.stockName) · \(snap.outputLabel)",
                    startRevision: snap.revision,
                    beforeScan: snap.scan, afterScan: snap.scan,
                    beforeOutputID: snap.outputID, afterOutputID: snap.outputID,
                    outcome: .skipped(reason: "\(p.status.rawValue) · \(p.reason)"),
                    protectedFields: [], limitedFields: []
                ))
                continue
            }
            let blockedGroups = policy.protectedGroups(for: snap.id)
            if blockedGroups.contains(.color) {
                items.append(BatchFrameProposal(
                    frameID: snap.id, title: snap.title,
                    stockLabel: "\(snap.stockName) · \(snap.outputLabel)",
                    startRevision: snap.revision,
                    beforeScan: snap.scan, afterScan: snap.scan,
                    beforeOutputID: snap.outputID, afterOutputID: snap.outputID,
                    outcome: .skipped(reason: "Color group protected"),
                    protectedFields: ["warmth", "tint"], limitedFields: []
                ))
                continue
            }
            var after = snap.scan
            after.warmth = p.targetWarmth
            after.tint = p.targetTint
            let changed = after != snap.scan
            items.append(BatchFrameProposal(
                frameID: snap.id, title: snap.title,
                stockLabel: "\(snap.stockName) · \(snap.outputLabel)",
                startRevision: snap.revision,
                beforeScan: snap.scan, afterScan: after,
                beforeOutputID: snap.outputID, afterOutputID: snap.outputID,
                outcome: changed ? .changed : .unchanged,
                protectedFields: [], limitedFields: []
            ))
        }
        return BatchProposal(
            action: .syncSelected,
            summaryTitle: "Lighting Group Balance (\(analysis.sourceMode.rawValue))",
            sourceLabel: "Opt-in group balance · Exposure & density kept local",
            includeOutput: false,
            items: items
        )
    }
}
