import SwiftUI

private extension CGRect {
    func scanRelative(to rect: CGRect) -> CGRect {
        CGRect(x: (minX - rect.minX) / max(1e-6, rect.width),
               y: (minY - rect.minY) / max(1e-6, rect.height),
               width: width / max(1e-6, rect.width),
               height: height / max(1e-6, rect.height))
    }
}

private struct ClippingTaskKey: Equatable {
    let edit: Edit
    let bypassing: Bool
}

private struct ScopesTaskKey: Equatable {
    let enabled: Bool
    let edit: Edit
    let frozenDecision: Decision?
    let adjusting: Bool
}

private struct ScanDraftSnapshot: Equatable {
    let output: String
    let finish: ScanFinish
    let perOutput: [String: ScanFinish]
}

private struct OutputsGridTaskKey: Equatable {
    let showing: Bool
    let draftOutput: String
    let compareMode: ScanOutputCompareMode
    let liveDraft: ScanFinish
    let draftPerOutput: [String: ScanFinish]
    let frozenDecision: Decision?
    let bypassing: Bool
}

struct ScanDeck: View {
    let session: Session
    let presetStore: PresetStore
    @Environment(PhotoLibrary.self) private var library: PhotoLibrary?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let entryEdit: Edit
    private let baseEdit: Edit
    private let initialDraft: ScanFinish
    private let isNegative: Bool
    private let nativeOutput: String
    private let entryOutput: String
    private let entryPerOutput: [String: ScanFinish]

    @State private var frozenDecision: Decision?
    @State private var draftOutput: String
    @State private var draftPerOutput: [String: ScanFinish]
    @State private var draft: ScanFinish
    @State private var audition: Double?
    @State private var macroAudition: ScanFinish?
    @State private var draftHistory: [ScanDraftSnapshot] = []
    @State private var draftFuture: [ScanDraftSnapshot] = []

    // Milestone 4: Negative 4-Output Synchronized Comparison Grid
    @State private var showingOutputs = false
    @State private var outputCompareMode: ScanOutputCompareMode = .same
    @State private var outputLinkedDetail = false
    @State private var outputTiles: [NegativeOutputTile] = []
    @State private var outputsError: String? = nil
    @State private var activeTab: ScanTab = .tone
    @State private var lastToneControl: ScanControl = .exposure
    @State private var lastColorControl: ScanControl = .warmth
    @State private var lastDetailControl: ScanControl = .sharpenAmount
    @State private var activeControl: ScanControl = .exposure
    @State private var stripCenters: [ScanControl: Double]

    // Milestone 5: Read-only inspection tools (never alter Edit, recipes, or exports)
    @State private var showScopes = false
    @State private var scopesUserToggled = false
    @State private var selectedScopeKind: ScanScopeKind = .histogram
    @State private var scopesData: ScanScopesData? = nil
    @State private var surround: ScanSurround = .dark
    @State private var loupeEnabled = false
    @State private var loupePoint: CGPoint
    @State private var loupePower: CGFloat = 1.0

    // Milestone 6: Finish Presets & Proofs/History sheets
    @State private var showingPresets = false
    @State private var showingProofs = false
    @State private var activePreset: FinishPreset?
    @State private var activePresetEntry: ScanFinish?
    @State private var activePresetStrength: Double = 1.0
    @State private var personalDefaultApplied: FinishPreset?
    @State private var showingInlineSaveAs = false
    @State private var inlineSaveAsName = ""
    @State private var inlineSaveAsGroup = "General"
    @State private var presetInlineError: String?

    // Milestone 2: Tone Profiles (non-cumulative relative to profileEntry)
    @State private var selectedProfile: ScanToneProfile?
    @State private var profileEntry: ScanFinish?
    @State private var profileStrength: Double = 1.0
    @State private var profileRefined = false

    // Milestone 2: Linked Fade / Glow macros (resolved into explicit underlying tone values)
    @State private var fadeValue: Double = 0.0
    @State private var glowValue: Double = 0.0
    @State private var fadeGlowEntry: ScanFinish?

    // Milestone 2: Advanced Tone disclosure & live clipping telemetry
    @State private var showAdvancedTone = false
    @State private var clippingStats = ScanClippingStats()
    @State private var accessibleClipping = false
    @GestureState private var holdingClipping = false

    // Milestone 3: Color Treatments (non-cumulative relative to colorEntry, independent of Tone strength)
    @State private var selectedColorTreatment: ScanColorTreatment?
    @State private var colorEntry: ScanFinish?
    @State private var colorTreatmentStrength: Double = 1.0
    @State private var colorTreatmentRefined = false

    // Milestone 3: Neutral Sampling & Suggested Balance
    @State private var samplingNeutral = false
    @State private var neutralSample: ScanNeutralSample?
    @State private var neutralBase: ScanFinish?
    @State private var neutralChoice: String?
    @State private var samplingBusy = false
    @State private var sampleError: String?

    @State private var balanceSuggestion: ScanBalanceSuggestion?
    @State private var suggestingBalance = false
    @State private var showBalanceProofs = false
    @State private var suggestError: String?

    // Milestone 3: Three-Way Color by Tone + Tonal Mask Preview
    @State private var selectedColorZone: ScanColorZone = .shadows
    @State private var tonalMaskZone: String? = nil

    // Comparison, inspection & layout state (preserved across rotation)
    @State private var comparison: ScanComparisonMode = .adjusted
    @State private var wipeSplit: CGFloat = 0.5
    @State private var zoom = Zoom()
    @State private var primaryPoint: CGPoint
    @State private var secondaryPoint: CGPoint?
    @State private var placingSecondary = false
    @State private var deckCollapsed = false
    @State private var precisionControl: ScanControl?
    @State private var showNavigationGuard = false
    @State private var canvasSize: CGSize = .zero
    @State private var accessibleBypass = false
    @GestureState private var holdingBypass = false

    init(session: Session, presetStore: PresetStore = .shared) {
        self.session = session
        self.presetStore = presetStore
        let entry = session.edit
        var base = entry
        if base.parentStock.slide {
            base.preserveScanIfSupported()
            base.slideView = "lab_scan"
            base.restoreScanForCurrentOutput()
        }
        if base.assisted && base.frozen == nil, let decision = session.stock.decision {
            base.frozen = decision
        }
        let start = base.activeScan ?? .identity
        let neg = base.material == "negative"
        let nativeOut = base.parentStock.defaultPaper ?? "endura"
        let startOut = base.scanOutputID
        let isFreshUntouched = start.isIdentity && base.scans[base.scanStorageKey] == nil
        let resolvedInitial = isFreshUntouched
            ? presetStore.resolveInitialScan(forOutput: startOut, existing: nil)
            : (finish: start, appliedDefault: nil)
        let workingStart = resolvedInitial.finish
        var savedMap: [String: ScanFinish] = [:]
        if neg {
            let stockKey = base.scanStockKey
            for code in NegativeOutputCode.allCases {
                let key = ScanSupport.outputKey(stockKey: stockKey, outputID: code.rawValue)
                if let saved = base.scans[key], !saved.isIdentity {
                    savedMap[code.rawValue] = saved
                }
            }
            if !workingStart.isIdentity {
                savedMap[startOut] = workingStart
            } else {
                savedMap.removeValue(forKey: startOut)
            }
        }
        self.entryEdit = entry
        self.baseEdit = base
        self.initialDraft = start
        self.isNegative = neg
        self.nativeOutput = nativeOut
        self.entryOutput = startOut
        self.entryPerOutput = savedMap
        _frozenDecision = State(initialValue: base.frozen)
        _draftOutput = State(initialValue: startOut)
        _draftPerOutput = State(initialValue: savedMap)
        _draft = State(initialValue: workingStart)
        _activePreset = State(initialValue: resolvedInitial.appliedDefault)
        _activePresetEntry = State(initialValue: resolvedInitial.appliedDefault != nil ? .identity : nil)
        _activePresetStrength = State(initialValue: 1.0)
        _personalDefaultApplied = State(initialValue: resolvedInitial.appliedDefault)
        var centers: [ScanControl: Double] = [:]
        for c in ScanControl.allCases {
            centers[c] = c.alignCenter(c.resetValue, for: workingStart.value(for: c))
        }
        _stripCenters = State(initialValue: centers)
        _primaryPoint = State(initialValue: session.point)
        _loupePoint = State(initialValue: session.point)
    }

    private var bypassing: Bool { holdingBypass || accessibleBypass }
    private var showingClipping: Bool { holdingClipping || accessibleClipping }
    private var isDirty: Bool { draft != initialDraft || draftOutput != entryOutput }
    private var canDraftUndo: Bool { !draftHistory.isEmpty }
    private var canDraftRedo: Bool { !draftFuture.isEmpty }
    private var liveDraft: ScanFinish {
        if let macroAudition { return macroAudition }
        if let audition { return draft.with(audition, for: activeControl) }
        return draft
    }
    private var isAdjusting: Bool { audition != nil || macroAudition != nil }

    private var outputTitle: String {
        if session.stock.slide { return "Lab Scan" }
        return NegativeOutputCode(rawValue: draftOutput)?.title ?? "Endura"
    }
    private var comparisonModes: [ScanComparisonMode] {
        session.stock.slide ? [.adjusted, .original, .wipe, .lightbox] : [.adjusted, .original, .wipe]
    }
    private var aspect: CGFloat { session.aspect }

    private var frozenPrintEV: Double {
        var stock = session.frame.stocks[baseEdit.index]
        if let frozenDecision {
            stock.decision = frozenDecision
        } else if let current = session.stock.decision {
            stock.decision = current
        }
        return baseEdit.total(.paper, stock)
    }

    private func editFor(scan: ScanFinish?, lightbox: Bool = false) -> Edit {
        var copy = baseEdit
        if copy.assisted, let frozenDecision {
            copy.frozen = frozenDecision
        }
        if lightbox && session.stock.slide {
            copy.slideView = "lightbox"
            copy.scan = nil
        } else {
            if isNegative {
                copy.paper = (draftOutput == nativeOutput) ? nil : draftOutput
            }
            copy.scan = scan.flatMap { $0.isIdentity ? nil : $0 }
        }
        return copy
    }

    private func outputsCandidateEdit() -> Edit {
        var copy = editFor(scan: liveDraft)
        if isNegative {
            let stockKey = copy.scanStockKey
            for code in NegativeOutputCode.allCases {
                let key = ScanSupport.outputKey(stockKey: stockKey, outputID: code.rawValue)
                let finish: ScanFinish?
                if code.rawValue == draftOutput {
                    finish = liveDraft.isIdentity ? nil : liveDraft
                } else {
                    finish = draftPerOutput[code.rawValue].flatMap { $0.isIdentity ? nil : $0 }
                }
                if let finish {
                    copy.scans[key] = finish
                } else {
                    copy.scans.removeValue(forKey: key)
                }
            }
        }
        return copy
    }

    private var outputsGridTaskKey: OutputsGridTaskKey {
        OutputsGridTaskKey(
            showing: isNegative && showingOutputs,
            draftOutput: draftOutput,
            compareMode: outputCompareMode,
            liveDraft: liveDraft,
            draftPerOutput: draftPerOutput,
            frozenDecision: frozenDecision,
            bypassing: bypassing
        )
    }

    private var adjustedEdit: Edit { editFor(scan: liveDraft) }
    private var unadjustedEdit: Edit { editFor(scan: nil) }
    private var lightboxEdit: Edit { editFor(scan: nil, lightbox: true) }

    private var clippingTaskKey: ClippingTaskKey {
        let activeEdit: Edit
        if bypassing || comparison == .original {
            activeEdit = unadjustedEdit
        } else if comparison == .lightbox {
            activeEdit = lightboxEdit
        } else {
            activeEdit = adjustedEdit
        }
        return ClippingTaskKey(edit: activeEdit, bypassing: bypassing)
    }

    private var scopesTaskKey: ScopesTaskKey {
        ScopesTaskKey(
            enabled: showScopes && !(isNegative && showingOutputs),
            edit: clippingTaskKey.edit,
            frozenDecision: frozenDecision,
            adjusting: isAdjusting
        )
    }

    private var matchedDetailPreset: ScanDetailPreset? {
        for preset in ScanDetailPreset.allCases {
            let applied = preset.apply(to: .identity)
            if abs(liveDraft.sharpen_amount - applied.sharpen_amount) < 1e-4
                && abs(liveDraft.sharpen_radius - applied.sharpen_radius) < 1e-4
                && abs(liveDraft.sharpen_threshold - applied.sharpen_threshold) < 1e-4
                && abs(liveDraft.grain_smooth - applied.grain_smooth) < 1e-4
                && abs(liveDraft.chroma_smooth - applied.chroma_smooth) < 1e-4 {
                return preset
            }
        }
        return nil
    }

    private var hasAnyDetailDeviation: Bool {
        ScanControl.detailFields.contains { abs(draft.value(for: $0) - $0.resetValue) > 1e-6 }
    }

    private func alignCenters(for value: ScanFinish, recenterActive: Bool = false) {
        for c in ScanControl.allCases {
            let v = value.value(for: c)
            if recenterActive && c == activeControl {
                let half = 2.0 * c.stripStep
                stripCenters[c] = max(c.low + half, min(c.high - half, v))
            } else {
                stripCenters[c] = c.alignCenter(stripCenters[c] ?? c.resetValue, for: v)
            }
        }
    }

    private func selectTab(_ next: ScanTab) {
        guard next != activeTab else { return }
        audition = nil
        macroAudition = nil
        if activeTab == .tone && ScanControl.toneFields.contains(activeControl) {
            lastToneControl = activeControl
        } else if activeTab == .color && ScanControl.colorFields.contains(activeControl) {
            lastColorControl = activeControl
        } else if activeTab == .detail && ScanControl.detailFields.contains(activeControl) {
            lastDetailControl = activeControl
        }
        if activeTab == .color {
            samplingNeutral = false
            tonalMaskZone = nil
        }
        activeTab = next
        if next == .tone {
            activeControl = ScanControl.toneFields.contains(lastToneControl) ? lastToneControl : .exposure
        } else if next == .color {
            activeControl = ScanControl.colorFields.contains(lastColorControl) ? lastColorControl : .warmth
        } else if next == .detail {
            activeControl = ScanControl.detailFields.contains(lastDetailControl) ? lastDetailControl : .sharpenAmount
        } else if next == .inspect && !scopesUserToggled {
            showScopes = true
        }
    }

    private var primaryControlsForActiveTab: [ScanControl] {
        switch activeTab {
        case .color:
            return [.warmth, .tint, .saturation,
                    selectedColorZone.warmthControl, selectedColorZone.tintControl]
        case .detail:
            return ScanControl.detailControls
        default:
            return ScanControl.tonePrimaryControls
        }
    }

    private enum CommitSource {
        case manual(ScanControl?)
        case profile
        case fadeGlow
        case colorTreatment
        case colorTool
        case detailPreset
        case finishPreset
        case resetTone
        case resetColor
        case resetDetail
        case resetAll
    }

    private func commit(_ next: ScanFinish, recenter: Bool = false, source: CommitSource = .manual(nil)) {
        audition = nil
        macroAudition = nil
        switch source {
        case .manual(let control):
            let isToneEdit = control.map { ScanControl.toneFields.contains($0) } ?? true
            let isColorEdit = control.map { ScanControl.colorFields.contains($0) } ?? false
            if isToneEdit {
                if fadeGlowEntry != nil || fadeValue != 0 || glowValue != 0 {
                    fadeGlowEntry = nil
                    fadeValue = 0
                    glowValue = 0
                }
                if selectedProfile != nil, var entry = profileEntry {
                    if let control, control == .exposure {
                        entry.set(next.value(for: control), for: control)
                        profileEntry = entry
                    } else {
                        profileRefined = true
                    }
                }
            }
            if isColorEdit && selectedColorTreatment != nil {
                colorTreatmentRefined = true
            }
        case .profile:
            if fadeGlowEntry != nil || fadeValue != 0 || glowValue != 0 {
                fadeGlowEntry = nil
                fadeValue = 0
                glowValue = 0
            }
            profileRefined = false
        case .fadeGlow:
            if selectedProfile != nil { profileRefined = true }
        case .colorTreatment:
            colorTreatmentRefined = false
        case .colorTool:
            if selectedColorTreatment != nil { colorTreatmentRefined = true }
        case .detailPreset, .resetDetail, .finishPreset:
            break
        case .resetTone:
            selectedProfile = nil
            profileEntry = nil
            profileStrength = 1.0
            profileRefined = false
            fadeGlowEntry = nil
            fadeValue = 0
            glowValue = 0
        case .resetColor:
            selectedColorTreatment = nil
            colorEntry = nil
            colorTreatmentStrength = 1.0
            colorTreatmentRefined = false
            samplingNeutral = false
            neutralSample = nil
            neutralBase = nil
            neutralChoice = nil
            sampleError = nil
            tonalMaskZone = nil
        case .resetAll:
            selectedProfile = nil
            profileEntry = nil
            profileStrength = 1.0
            profileRefined = false
            fadeGlowEntry = nil
            fadeValue = 0
            glowValue = 0
            selectedColorTreatment = nil
            colorEntry = nil
            colorTreatmentStrength = 1.0
            colorTreatmentRefined = false
            samplingNeutral = false
            neutralSample = nil
            neutralBase = nil
            neutralChoice = nil
            sampleError = nil
            showBalanceProofs = false
            balanceSuggestion = nil
            suggestError = nil
            tonalMaskZone = nil
            activePreset = nil
            activePresetEntry = nil
            activePresetStrength = 1.0
            personalDefaultApplied = nil
        }
        if next == draft {
            if recenter { alignCenters(for: draft, recenterActive: true) }
            return
        }
        draftHistory.append(ScanDraftSnapshot(output: draftOutput, finish: draft, perOutput: draftPerOutput))
        if draftHistory.count > 80 { draftHistory.removeFirst() }
        draftFuture.removeAll()
        draft = next
        if isNegative {
            if next.isIdentity {
                draftPerOutput.removeValue(forKey: draftOutput)
            } else {
                draftPerOutput[draftOutput] = next
            }
        }
        alignCenters(for: next, recenterActive: recenter)
    }

    private func selectNegativeOutput(_ code: NegativeOutputCode) {
        let target = code.rawValue
        guard isNegative, target != draftOutput else { return }
        audition = nil
        macroAudition = nil
        draftHistory.append(ScanDraftSnapshot(output: draftOutput, finish: draft, perOutput: draftPerOutput))
        if draftHistory.count > 80 { draftHistory.removeFirst() }
        draftFuture.removeAll()
        if draft.isIdentity {
            draftPerOutput.removeValue(forKey: draftOutput)
        } else {
            draftPerOutput[draftOutput] = draft
        }
        draftOutput = target
        let restored = draftPerOutput[target] ?? .identity
        draft = restored
        selectedProfile = nil
        profileEntry = nil
        profileStrength = 1.0
        profileRefined = false
        fadeGlowEntry = nil
        fadeValue = 0
        glowValue = 0
        selectedColorTreatment = nil
        colorEntry = nil
        colorTreatmentStrength = 1.0
        colorTreatmentRefined = false
        samplingNeutral = false
        neutralSample = nil
        neutralBase = nil
        neutralChoice = nil
        sampleError = nil
        showBalanceProofs = false
        balanceSuggestion = nil
        suggestError = nil
        tonalMaskZone = nil
        activePreset = nil
        activePresetEntry = nil
        activePresetStrength = 1.0
        personalDefaultApplied = nil
        alignCenters(for: restored, recenterActive: false)
    }

    private func commitActive(_ value: Double, recenter: Bool = false) {
        commit(draft.with(value, for: activeControl), recenter: recenter, source: .manual(activeControl))
    }

    private func commitControl(_ control: ScanControl, value: Double, recenter: Bool = false) {
        commit(draft.with(value, for: control), recenter: recenter, source: .manual(control))
    }

    private func draftUndo() {
        guard let prev = draftHistory.popLast() else { return }
        audition = nil
        macroAudition = nil
        fadeGlowEntry = nil
        fadeValue = 0
        glowValue = 0
        if selectedProfile != nil { profileRefined = true }
        if selectedColorTreatment != nil { colorTreatmentRefined = true }
        draftFuture.append(ScanDraftSnapshot(output: draftOutput, finish: draft, perOutput: draftPerOutput))
        draftOutput = prev.output
        draftPerOutput = prev.perOutput
        draft = prev.finish
        alignCenters(for: prev.finish)
    }

    private func draftRedo() {
        guard let next = draftFuture.popLast() else { return }
        audition = nil
        macroAudition = nil
        fadeGlowEntry = nil
        fadeValue = 0
        glowValue = 0
        if selectedProfile != nil { profileRefined = true }
        if selectedColorTreatment != nil { colorTreatmentRefined = true }
        draftHistory.append(ScanDraftSnapshot(output: draftOutput, finish: draft, perOutput: draftPerOutput))
        draftOutput = next.output
        draftPerOutput = next.perOutput
        draft = next.finish
        alignCenters(for: next.finish)
    }

    private func resetControl(_ control: ScanControl) {
        commit(draft.with(control.resetValue, for: control),
               recenter: control == activeControl,
               source: .manual(control))
    }

    private func resetToneGroup() {
        var next = draft
        next.resetTone()
        commit(next, recenter: ScanControl.toneFields.contains(activeControl), source: .resetTone)
    }

    private func resetColorGroup() {
        var next = draft
        next.resetColor()
        commit(next, recenter: ScanControl.colorFields.contains(activeControl), source: .resetColor)
    }

    private func resetDetailGroup() {
        var next = draft
        next.resetDetail()
        commit(next, recenter: ScanControl.detailFields.contains(activeControl), source: .resetDetail)
    }

    private func applyDetailPreset(_ preset: ScanDetailPreset) {
        let next = preset.apply(to: draft)
        commit(next, recenter: ScanControl.detailFields.contains(activeControl), source: .detailPreset)
    }

    private func toggleScopes(_ enabled: Bool? = nil) {
        scopesUserToggled = true
        showScopes = enabled ?? !showScopes
    }

    private func resetAllScan() {
        commit(.identity, recenter: true, source: .resetAll)
    }

    // MARK: - Tone Profile actions (non-cumulative relative to profileEntry, never alters Color)

    private func resolveToneProfile(_ profile: ScanToneProfile, strength: Double, base: ScanFinish, onto current: ScanFinish) -> ScanFinish {
        let resolved = profile.apply(to: base, strength: strength)
        var out = current
        for c in ScanControl.toneFields where c != .exposure {
            out.set(resolved.value(for: c), for: c)
        }
        return out
    }

    private func selectToneProfile(_ profile: ScanToneProfile) {
        let base = profileEntry ?? draft
        if profileEntry == nil {
            profileEntry = base
        }
        selectedProfile = profile
        if profileStrength <= 0.001 { profileStrength = 1.0 }
        let resolved = resolveToneProfile(profile, strength: profileStrength, base: base, onto: draft)
        commit(resolved, recenter: false, source: .profile)
    }

    private func previewProfileStrength(_ strength: Double) {
        let clamped = (max(0.0, min(1.0, strength)) * 100.0).rounded() / 100.0
        profileStrength = clamped
        guard let profile = selectedProfile, let entry = profileEntry else { return }
        macroAudition = resolveToneProfile(profile, strength: clamped, base: entry, onto: draft)
    }

    private func commitProfileStrength() {
        guard let profile = selectedProfile, let entry = profileEntry else {
            macroAudition = nil
            return
        }
        let resolved = resolveToneProfile(profile, strength: profileStrength, base: entry, onto: draft)
        commit(resolved, recenter: false, source: .profile)
    }

    private func resetToneProfile() {
        guard let entry = profileEntry else { return }
        var restored = draft
        for c in ScanControl.toneFields where c != .exposure {
            restored.set(entry.value(for: c), for: c)
        }
        selectedProfile = nil
        profileEntry = nil
        profileStrength = 1.0
        profileRefined = false
        commit(restored, recenter: false, source: .resetTone)
    }

    // MARK: - Color Treatment actions (non-cumulative relative to colorEntry, independent of Tone strength)

    private func resolveColorTreatment(_ treatment: ScanColorTreatment, strength: Double, base: ScanFinish, onto current: ScanFinish) -> ScanFinish {
        let resolved = treatment.apply(to: base, strength: strength)
        var out = current
        for c in ScanControl.colorFields {
            out.set(resolved.value(for: c), for: c)
        }
        return out
    }

    private func selectColorTreatment(_ treatment: ScanColorTreatment) {
        let base = colorEntry ?? draft
        if colorEntry == nil {
            colorEntry = base
        }
        selectedColorTreatment = treatment
        if colorTreatmentStrength <= 0.001 { colorTreatmentStrength = 1.0 }
        let resolved = resolveColorTreatment(treatment, strength: colorTreatmentStrength, base: base, onto: draft)
        commit(resolved, recenter: false, source: .colorTreatment)
    }

    private func previewColorTreatmentStrength(_ strength: Double) {
        let clamped = (max(0.0, min(1.0, strength)) * 100.0).rounded() / 100.0
        colorTreatmentStrength = clamped
        guard let treatment = selectedColorTreatment, let entry = colorEntry else { return }
        macroAudition = resolveColorTreatment(treatment, strength: clamped, base: entry, onto: draft)
    }

    private func commitColorTreatmentStrength() {
        guard let treatment = selectedColorTreatment, let entry = colorEntry else {
            macroAudition = nil
            return
        }
        let resolved = resolveColorTreatment(treatment, strength: colorTreatmentStrength, base: entry, onto: draft)
        commit(resolved, recenter: false, source: .colorTreatment)
    }

    private func resetColorTreatment() {
        guard let entry = colorEntry else { return }
        var restored = draft
        for c in ScanControl.colorFields {
            restored.set(entry.value(for: c), for: c)
        }
        selectedColorTreatment = nil
        colorEntry = nil
        colorTreatmentStrength = 1.0
        colorTreatmentRefined = false
        commit(restored, recenter: false, source: .colorTreatment)
    }

    // MARK: - Neutral Sampler & Suggested Balance actions

    private func toggleNeutralSampler() {
        if samplingNeutral {
            samplingNeutral = false
            if neutralSample == nil { neutralBase = nil }
        } else {
            placingSecondary = false
            sampleError = nil
            if neutralBase == nil { neutralBase = draft }
            samplingNeutral = true
        }
    }

    private func performNeutralSample(at point: CGPoint) {
        if neutralBase == nil { neutralBase = draft }
        samplingBusy = true
        sampleError = nil
        let targetEdit = editFor(scan: nil)
        let targetFrame = session.frame
        Task {
            do {
                let sample = try await Darkroom.shared.sampleNeutral(targetFrame, targetEdit, x: point.x, y: point.y)
                await MainActor.run {
                    neutralSample = sample
                    samplingBusy = false
                    samplingNeutral = false
                    neutralChoice = "current"
                }
            } catch {
                await MainActor.run {
                    samplingBusy = false
                    samplingNeutral = false
                    sampleError = error.localizedDescription
                }
            }
        }
    }

    private func applyNeutralChoice(_ mode: String) {
        guard let sample = neutralSample, sample.ok else { return }
        var next = draft
        switch mode {
        case "current":
            if let base = neutralBase {
                next.set(base.warmth, for: .warmth)
                next.set(base.tint, for: .tint)
            }
        case "half":
            next.set(sample.halfWarmth, for: .warmth)
            next.set(sample.halfTint, for: .tint)
        case "full":
            next.set(sample.fullWarmth, for: .warmth)
            next.set(sample.fullTint, for: .tint)
        default:
            return
        }
        neutralChoice = mode
        commit(next, recenter: activeControl == .warmth || activeControl == .tint, source: .colorTool)
    }

    private func cancelNeutralSampler() {
        if let base = neutralBase, neutralChoice == "half" || neutralChoice == "full" {
            var restored = draft
            restored.set(base.warmth, for: .warmth)
            restored.set(base.tint, for: .tint)
            commit(restored, recenter: false, source: .colorTool)
        }
        samplingNeutral = false
        neutralSample = nil
        neutralBase = nil
        neutralChoice = nil
        sampleError = nil
    }

    private func finishNeutralSampler() {
        samplingNeutral = false
        neutralSample = nil
        neutralBase = nil
        neutralChoice = nil
        sampleError = nil
    }

    private func requestBalanceSuggestion() {
        suggestingBalance = true
        suggestError = nil
        let targetEdit = editFor(scan: nil)
        let targetFrame = session.frame
        Task {
            do {
                let suggestion = try await Darkroom.shared.suggestBalance(targetFrame, targetEdit)
                await MainActor.run {
                    balanceSuggestion = suggestion
                    showBalanceProofs = true
                    suggestingBalance = false
                }
            } catch {
                await MainActor.run {
                    suggestingBalance = false
                    suggestError = error.localizedDescription
                }
            }
        }
    }

    private func applyBalanceCandidate(_ candidate: ScanBalanceCandidate) {
        guard candidate.available else { return }
        var next = draft
        next.set(candidate.warmth, for: .warmth)
        next.set(candidate.tint, for: .tint)
        commit(next, recenter: activeControl == .warmth || activeControl == .tint, source: .colorTool)
    }

    private func selectColorZone(_ zone: ScanColorZone) {
        selectedColorZone = zone
        if tonalMaskZone != nil && tonalMaskZone != "all" {
            tonalMaskZone = zone.rawValue
        }
        if activeControl == .shadowsWarmth || activeControl == .midtonesWarmth || activeControl == .highlightsWarmth {
            audition = nil
            activeControl = zone.warmthControl
        } else if activeControl == .shadowsTint || activeControl == .midtonesTint || activeControl == .highlightsTint {
            audition = nil
            activeControl = zone.tintControl
        }
    }

    private func resetColorZone(_ zone: ScanColorZone) {
        var next = draft
        next.set(zone.warmthControl.resetValue, for: zone.warmthControl)
        next.set(zone.tintControl.resetValue, for: zone.tintControl)
        commit(next, recenter: activeControl == zone.warmthControl || activeControl == zone.tintControl, source: .manual(zone.warmthControl))
    }

    private func toggleTonalMaskPreview() {
        if tonalMaskZone != nil {
            tonalMaskZone = nil
        } else {
            tonalMaskZone = "all"
        }
    }

    // MARK: - Linked Fade / Glow macro actions (non-cumulative, store explicit resolved values)

    private func previewFadeGlow(fade: Double, glow: Double) {
        let f = max(-100.0, min(100.0, fade.rounded()))
        let g = max(-100.0, min(100.0, glow.rounded()))
        let base = fadeGlowEntry ?? draft
        if fadeGlowEntry == nil { fadeGlowEntry = base }
        fadeValue = f
        glowValue = g
        macroAudition = ScanFinish.resolvingFadeGlow(from: base, fade: f, glow: g)
    }

    private func commitFadeGlow() {
        guard let base = fadeGlowEntry else {
            macroAudition = nil
            return
        }
        let resolved = ScanFinish.resolvingFadeGlow(from: base, fade: fadeValue, glow: glowValue)
        if fadeValue == 0 && glowValue == 0 {
            fadeGlowEntry = nil
        }
        commit(resolved, recenter: false, source: .fadeGlow)
    }

    private func resetFadeGlow() {
        guard let base = fadeGlowEntry else {
            fadeValue = 0
            glowValue = 0
            return
        }
        fadeValue = 0
        glowValue = 0
        fadeGlowEntry = nil
        commit(base, recenter: false, source: .fadeGlow)
    }

    private func toggleSecondaryPin() {
        if secondaryPoint != nil {
            secondaryPoint = nil
            placingSecondary = false
        } else {
            let sx = primaryPoint.x > 0.62 ? max(0.14, primaryPoint.x - 0.24) : min(0.86, primaryPoint.x + 0.24)
            let sy = primaryPoint.y > 0.58 ? max(0.16, primaryPoint.y - 0.20) : min(0.84, primaryPoint.y + 0.20)
            secondaryPoint = CGPoint(x: sx, y: sy)
            placingSecondary = true
        }
    }

    // MARK: - Milestone 6: Finish Preset actions (non-cumulative relative to activePresetEntry)

    private var isActivePresetModified: Bool {
        guard let preset = activePreset, let entry = activePresetEntry else { return false }
        return preset.isModified(in: liveDraft, relativeTo: entry, strength: activePresetStrength)
    }

    private func editForPresetPreview(_ finish: ScanFinish, outputOverride: String?) -> Edit {
        var copy = editFor(scan: finish)
        if isNegative, let out = outputOverride, NegativeOutputCode(rawValue: out) != nil {
            copy.paper = (out == nativeOutput) ? nil : out
        }
        return copy
    }

    private func applyFinishPreset(_ preset: FinishPreset, strength: Double, includeOutput: Bool) {
        if includeOutput, let pref = preset.preferred_output, isNegative,
           let code = NegativeOutputCode(rawValue: pref), pref != draftOutput {
            selectNegativeOutput(code)
        }
        let clamped = (max(0.0, min(1.0, strength)) * 100.0).rounded() / 100.0
        let entry = draft
        activePreset = preset
        activePresetEntry = entry
        activePresetStrength = clamped
        personalDefaultApplied = nil
        let blended = preset.apply(to: entry, strength: clamped)
        commit(blended, recenter: false, source: .finishPreset)
    }

    private func previewActivePresetStrength(_ strength: Double) {
        let clamped = (max(0.0, min(1.0, strength)) * 100.0).rounded() / 100.0
        activePresetStrength = clamped
        guard let preset = activePreset, let entry = activePresetEntry else { return }
        macroAudition = preset.apply(to: entry, strength: clamped)
    }

    private func commitActivePresetStrength() {
        guard let preset = activePreset, let entry = activePresetEntry else {
            macroAudition = nil
            return
        }
        let resolved = preset.apply(to: entry, strength: activePresetStrength)
        commit(resolved, recenter: false, source: .finishPreset)
    }

    private func reloadActivePreset() {
        guard let current = activePreset, let entry = activePresetEntry else { return }
        let latest = presetStore.presets.first { $0.id == current.id } ?? current
        activePreset = latest
        commit(latest.apply(to: entry, strength: activePresetStrength), recenter: false, source: .finishPreset)
    }

    private func updateActivePreset() {
        guard let current = activePreset else { return }
        presetStore.updatePreset(current, from: draft)
        activePreset = presetStore.presets.first { $0.id == current.id } ?? current.updated(from: draft)
        activePresetEntry = draft
        activePresetStrength = 1.0
    }

    private func saveAsActivePreset(name: String, group: String) {
        guard let current = activePreset else { return }
        do {
            let saved = try presetStore.saveAsPreset(name: name, group: group, basedOn: current, from: draft)
            activePreset = saved.preset
            activePresetEntry = draft
            activePresetStrength = 1.0
        } catch {
            presetInlineError = error.localizedDescription
        }
    }

    private func applyAndDismiss() {
        session.point = primaryPoint
        session.applyScanDraft(draft,
                               outputPaper: isNegative ? draftOutput : nil,
                               frozenDecision: frozenDecision)
        dismiss()
    }

    private func requestCancel() {
        if isDirty {
            showNavigationGuard = true
        } else {
            dismiss()
        }
    }

    var body: some View {
        let base = AnyView(
            GeometryReader { geo in
                let sideInspector = geo.size.width > geo.size.height && geo.size.width >= 900
                let inspectorWidth = min(416, max(340, geo.size.width * 0.355))
                let compact = geo.size.width < 655
                VStack(spacing: 0) {
                    AnyView(topBar(sideInspector: sideInspector, compact: compact))
                    Rectangle().fill(Color.rule).frame(height: 0.5)
                    if sideInspector {
                        HStack(spacing: 0) {
                            AnyView(canvasWithScopes(
                                tileAspect: tileAspect(for: inspectorWidth - 36),
                                availableWidth: geo.size.width - inspectorWidth,
                                horizontalPadding: 18,
                                verticalPadding: 14
                            ))
                            Rectangle().fill(Color.rule).frame(width: 0.5)
                            AnyView(inspectorPanel(width: inspectorWidth))
                                .frame(width: inspectorWidth)
                        }
                    } else {
                        VStack(spacing: 0) {
                            AnyView(canvasWithScopes(
                                tileAspect: tileAspect(for: geo.size.width - (compact ? 28 : 48)),
                                availableWidth: geo.size.width,
                                horizontalPadding: compact ? 14 : 24,
                                verticalPadding: 10
                            ))
                            Rectangle().fill(Color.rule).frame(height: 0.5)
                            AnyView(portraitDeck(width: geo.size.width, height: geo.size.height, compact: compact))
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(Color.surround)
            .preferredColorScheme(.dark)
            .tint(.marker)
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .statusBarHidden(true)
            .interactiveDismissDisabled(isDirty)
        )
        let withTasks = AnyView(
            base
                .task {
                    if baseEdit.assisted && frozenDecision == nil {
                        if let resolved = try? await Darkroom.shared.resolve(session.frame, baseEdit), !Task.isCancelled {
                            frozenDecision = resolved
                        }
                    }
                }
                .task(id: outputsGridTaskKey, priority: .userInitiated) {
                    guard outputsGridTaskKey.showing else { return }
                    if isAdjusting {
                        try? await Task.sleep(for: .milliseconds(40))
                        if Task.isCancelled { return }
                    }
                    outputsError = nil
                    let candidate = outputsCandidateEdit()
                    let activeDecision = frozenDecision ?? session.stock.decision ?? Decision()
                    let mode: ScanOutputCompareMode = bypassing ? .same : outputCompareMode
                    let scanToApply: ScanFinish = bypassing ? .identity : liveDraft
                    do {
                        let tiles = try await Darkroom.shared.renderNegativeOutputGrid(
                            frame: session.frame,
                            edit: candidate,
                            decision: activeDecision,
                            compareMode: mode,
                            draftScan: scanToApply
                        )
                        if !Task.isCancelled {
                            outputTiles = tiles
                        }
                    } catch is CancellationError {
                    } catch {
                        if !Task.isCancelled { outputsError = error.localizedDescription }
                    }
                }
                .task(id: clippingTaskKey, priority: .utility) {
                    if isAdjusting {
                        try? await Task.sleep(for: .milliseconds(35))
                        if Task.isCancelled { return }
                    }
                    let targetEdit = clippingTaskKey.edit
                    if let stats = try? await Darkroom.shared.scanClippingStats(session.frame, targetEdit, scan: targetEdit.activeScan),
                       !Task.isCancelled {
                        clippingStats = stats
                    }
                }
                .task(id: scopesTaskKey, priority: .utility) {
                    guard scopesTaskKey.enabled else { return }
                    if scopesTaskKey.adjusting {
                        try? await Task.sleep(for: .milliseconds(40))
                        if Task.isCancelled { return }
                    }
                    let targetEdit = scopesTaskKey.edit
                    let activeDecision = scopesTaskKey.frozenDecision ?? session.stock.decision
                    if let data = try? await Darkroom.shared.scanScopes(
                        frame: session.frame,
                        edit: targetEdit,
                        decision: activeDecision,
                        scan: targetEdit.activeScan,
                        settled: !scopesTaskKey.adjusting
                    ), !Task.isCancelled {
                        scopesData = data
                    }
                }
        )
        return withTasks
            .confirmationDialog("Unfinished Scan changes", isPresented: $showNavigationGuard, titleVisibility: .visible) {
            Button("Apply") { applyAndDismiss() }
            Button("Discard", role: .destructive) { dismiss() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(draftOutput != entryOutput
                 ? "Apply the \(outputTitle) output and Scan adjustments, or discard your draft?"
                 : "Apply these post-development Scan adjustments to \(outputTitle), or discard your draft?")
        }
        .popover(item: $precisionControl) { control in
            ScanPrecisionPopover(
                control: control,
                committed: draft.value(for: control),
                onPreview: { val in
                    if let val {
                        macroAudition = draft.with(val, for: control)
                    } else {
                        macroAudition = nil
                    }
                },
                onCommit: { val in
                    commitControl(control, value: val, recenter: control == activeControl)
                },
                onReset: { resetControl(control) }
            )
        }
        .sheet(isPresented: $showingPresets) {
            FinishPresetsSheet(
                frame: session.frame,
                currentOutputID: draftOutput,
                isNegative: isNegative,
                entryFinish: draft,
                currentFinish: liveDraft,
                activePreset: activePreset,
                activePresetModified: isActivePresetModified,
                presetStore: presetStore,
                editForPreview: { finish, out in editForPresetPreview(finish, outputOverride: out) },
                onApplyPreset: { preset, strength, includeOutput in
                    applyFinishPreset(preset, strength: strength, includeOutput: includeOutput)
                },
                onReloadActive: { reloadActivePreset() },
                onUpdateActive: { updateActivePreset() },
                onSaveAsActive: { name, group in saveAsActivePreset(name: name, group: group) }
            )
        }
        .sheet(isPresented: $showingProofs) {
            ProofsHistorySheet(
                session: session,
                otherSessions: (library?.sessions ?? []).filter { $0.id != session.id },
                draftEdit: adjustedEdit,
                draftDecision: frozenDecision ?? session.stock.decision,
                onRestored: { dismiss() }
            )
        }
        .onChange(of: presetStore.presets) { _, updated in
            if let active = activePreset {
                if let latest = updated.first(where: { $0.id == active.id }) {
                    activePreset = latest
                } else {
                    // Deleting a preset never alters the active working Scan draft.
                    activePreset = nil
                    activePresetEntry = nil
                    personalDefaultApplied = nil
                }
            }
        }
        .alert("Save As Finish Preset", isPresented: $showingInlineSaveAs) {
            TextField("Preset name", text: $inlineSaveAsName)
            TextField("Group", text: $inlineSaveAsGroup)
            Button("Save As") { saveAsActivePreset(name: inlineSaveAsName, group: inlineSaveAsGroup) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Finish Preset", isPresented: Binding(
            get: { presetInlineError != nil },
            set: { if !$0 { presetInlineError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(presetInlineError ?? "")
        }
    }

    private func tileAspect(for stripWidth: CGFloat) -> CGFloat {
        let tileW = max(44, (stripWidth - 12) / 5)
        let tileH = min(84, max(54, tileW * (secondaryPoint != nil ? 0.72 : 0.62)))
        if secondaryPoint != nil {
            return (tileW / 2) / max(1, tileH)
        }
        return tileW / max(1, tileH)
    }

    // MARK: - Top bar

    private func topBar(sideInspector: Bool, compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            Button { requestCancel() } label: {
                Text("Cancel")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.silver)
                    .frame(minWidth: 54, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-cancel")
            .keyboardShortcut(.escape, modifiers: [])

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Scan").font(.system(size: 17, weight: .semibold))
                    Text("·").foregroundStyle(Color.silver)
                    Text(session.filmName).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.silver)
                }
                .lineLimit(1)
                Text(outputTitle
                     + (draftOutput != entryOutput ? " (switched)" : "")
                     + (draft.isIdentity ? "  ·  Unadjusted" : "  ·  Modified"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle((draft.isIdentity && draftOutput == entryOutput) ? Color.silver : Color.marker)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if sideInspector {
                comparisonBar(compact: false)
                Spacer(minLength: 6)
            }

            HStack(spacing: compact ? 2 : 4) {
                Button { draftUndo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 17))
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-undo")
                .accessibilityLabel("Undo Scan change")
                .disabled(!canDraftUndo).opacity(canDraftUndo ? 1 : 0.42)
                .keyboardShortcut("z")

                Button { draftRedo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 17))
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-redo")
                .accessibilityLabel("Redo Scan change")
                .disabled(!canDraftRedo).opacity(canDraftRedo ? 1 : 0.42)
                .keyboardShortcut("z", modifiers: [.command, .shift])

                clippingButton(compact: compact)
                bypassButton(compact: compact)
                presetsButton(compact: compact)
                proofsButton(compact: compact)

                Button { applyAndDismiss() } label: {
                    Text("Apply")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, compact ? 12 : 16)
                        .frame(height: 36)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-apply")
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, compact ? 12 : 20)
        .frame(height: 60)
    }

    private func clippingButton(compact: Bool) -> some View {
        let warns = clippingStats.hasOutputClipping || clippingStats.hasInputDiscard
        let tint: Color = showingClipping ? Color.marker : (warns ? Color.orange : .white)
        let iconName = (showingClipping || warns) ? "exclamationmark.triangle.fill" : "exclamationmark.triangle"
        let dotColor: Color = clippingStats.output_high_pct >= clippingStats.output_low_pct ? Color.marker : Color.blue
        let bgColor: Color = showingClipping
            ? Color.marker.opacity(0.22)
            : (warns ? Color.orange.opacity(0.14) : Color.white.opacity(0.08))
        let borderColor: Color = showingClipping
            ? Color.marker
            : (warns ? Color.orange.opacity(0.6) : Color.rule)
        let summaryText = String(
            format: "Output low %.1f percent, high %.1f percent. Input discard low %.1f percent, high %.1f percent.",
            clippingStats.output_low_pct, clippingStats.output_high_pct,
            clippingStats.input_low_pct, clippingStats.input_high_pct
        )
        let a11yValue = showingClipping ? ("Overlay active. " + summaryText) : summaryText

        return HStack(spacing: 5) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .medium))
            if !compact {
                Text("Clipping").font(.system(size: 13, weight: .medium))
            }
            if warns && !showingClipping {
                Circle().fill(dotColor).frame(width: 6, height: 6)
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, compact ? 9 : 11)
        .frame(height: 36)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(borderColor, lineWidth: 0.75))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($holdingClipping) { _, state, _ in state = true })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("scan-clipping")
        .accessibilityLabel("Hold Clipping Overlay")
        .accessibilityValue(a11yValue)
        .accessibilityHint("Hold to highlight clipped shadows in blue and clipped highlights in coral-red")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { accessibleClipping.toggle() }
    }

    private func bypassButton(compact: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: bypassing ? "eye.slash.fill" : "eye")
                .font(.system(size: 14, weight: .medium))
            if !compact {
                Text("Bypass").font(.system(size: 13, weight: .medium))
            }
        }
        .foregroundStyle(bypassing ? Color.marker : .white)
        .padding(.horizontal, compact ? 9 : 11)
        .frame(height: 36)
        .background(bypassing ? Color.marker.opacity(0.18) : Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(bypassing ? Color.marker : Color.rule, lineWidth: 0.75))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($holdingBypass) { _, state, _ in state = true })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("scan-bypass")
        .accessibilityLabel("Hold Bypass")
        .accessibilityValue(bypassing ? "Bypassing Scan" : "Scan active")
        .accessibilityHint("Hold to compare against the unadjusted output")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { accessibleBypass.toggle() }
    }

    private func presetsButton(compact: Bool) -> some View {
        let hasActive = activePreset != nil
        let modified = isActivePresetModified
        return Button { showingPresets = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.below.square.filled.and.square")
                    .font(.system(size: 13.5, weight: .medium))
                if !compact {
                    Text(modified ? "Presets*" : "Presets")
                        .font(.system(size: 13, weight: hasActive ? .semibold : .medium))
                }
            }
            .foregroundStyle(modified ? Color.orange : (hasActive ? Color.marker : .white))
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: 36)
            .background(hasActive ? Color.marker.opacity(0.14) : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(modified ? Color.orange.opacity(0.7) : (hasActive ? Color.marker.opacity(0.6) : Color.rule),
                              lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("scan-open-presets")
        .accessibilityLabel(modified ? "Finish Presets, active preset modified" : "Finish Presets")
    }

    private func proofsButton(compact: Bool) -> some View {
        let pinned = session.pinnedProof != nil
        return Button { showingProofs = true } label: {
            HStack(spacing: 5) {
                Image(systemName: pinned ? "pin.fill" : "clock.arrow.circlepath")
                    .font(.system(size: 13.5, weight: .medium))
                if !compact {
                    Text("Proofs").font(.system(size: 13, weight: pinned ? .semibold : .medium))
                }
            }
            .foregroundStyle(pinned ? Color.marker : .white)
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: 36)
            .background(pinned ? Color.marker.opacity(0.16) : Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(pinned ? Color.marker.opacity(0.6) : Color.rule, lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("scan-open-proofs")
        .accessibilityLabel(pinned ? "Proofs and History, comparison pinned" : "Proofs and History")
    }

    private func comparisonBar(compact: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(comparisonModes) { item in
                let selected = !showingOutputs && comparison == item
                Button {
                    showingOutputs = false
                    comparison = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: compact ? 13 : 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : .silver)
                        .padding(.horizontal, compact ? 8 : 11)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if selected {
                                Rectangle().fill(Color.marker).frame(height: 2)
                            }
                        }
                }
                .accessibilityIdentifier("scan-compare-\(item.rawValue.lowercased())")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if isNegative {
                Button {
                    showingOutputs.toggle()
                } label: {
                    Text("Outputs")
                        .font(.system(size: compact ? 13 : 14, weight: showingOutputs ? .semibold : .regular))
                        .foregroundStyle(showingOutputs ? Color.white : .silver)
                        .padding(.horizontal, compact ? 8 : 11)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if showingOutputs {
                                Rectangle().fill(Color.marker).frame(height: 2)
                            }
                        }
                }
                .accessibilityIdentifier("scan-compare-outputs")
                .accessibilityLabel("Outputs 2 by 2 comparison")
                .accessibilityAddTraits(showingOutputs ? .isSelected : [])
            }
        }
    }

    // MARK: - Canvas + Neutral Surround + Optional Scopes Panel

    @ViewBuilder
    private func canvasWithScopes(tileAspect: CGFloat, availableWidth: CGFloat,
                                  horizontalPadding: CGFloat, verticalPadding: CGFloat) -> some View {
        let showingGrid = isNegative && showingOutputs
        VStack(spacing: 0) {
            canvasSection(tileAspect: tileAspect)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .background(showingGrid ? Color.surround : surround.backgroundColor)
                .accessibilityIdentifier("scan-surround-canvas")

            if showScopes && !showingGrid {
                Rectangle().fill(Color.rule).frame(height: 0.5)
                Group {
                    if availableWidth < 490 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            ScanScopesPanel(scopes: scopesData, finish: liveDraft, selectedKind: $selectedScopeKind)
                                .frame(minWidth: 470)
                        }
                    } else {
                        ScanScopesPanel(scopes: scopesData, finish: liveDraft, selectedKind: $selectedScopeKind)
                    }
                }
                .padding(.horizontal, max(10, horizontalPadding - 4))
                .padding(.vertical, 8)
                .background(Color.surround)
                .accessibilityIdentifier("scan-scopes-panel")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func canvasSection(tileAspect: CGFloat) -> some View {
        if isNegative && showingOutputs {
            AnyView(outputsGridSection)
        } else if let pinned = session.pinnedProof {
            AnyView(PinnedCompareView(
                workingFrame: session.frame,
                workingEdit: bypassing ? unadjustedEdit : adjustedEdit,
                workingTitle: "Working · \(outputTitle)",
                workingSubtitle: session.filmName,
                pinnedRef: pinned,
                proofStore: session.proofStore,
                framesByID: Dictionary(uniqueKeysWithValues: (library?.sessions ?? []).map { ($0.id, $0.frame) }),
                surround: surround,
                adjusting: isAdjusting,
                clippingOverlay: showingClipping,
                tonalMaskZone: (!showingClipping && !bypassing) ? tonalMaskZone : nil,
                tonalMaskFinish: liveDraft,
                layoutMode: Binding(get: { session.pinnedLayout }, set: { session.pinnedLayout = $0 }),
                linkedView: Binding(get: { session.pinnedLinkedView }, set: { session.pinnedLinkedView = $0 }),
                workingZoom: $zoom,
                onUnpin: { session.unpinProof() }
            ))
        } else {
            AnyView(ScanCanvas(
                frame: session.frame,
                aspect: aspect,
                printSize: session.printSize,
                adjustedEdit: adjustedEdit,
                unadjustedEdit: unadjustedEdit,
                lightboxEdit: lightboxEdit,
                comparison: bypassing ? .original : comparison,
                bypassing: bypassing,
                showingClipping: showingClipping,
                tonalMaskZone: tonalMaskZone,
                tonalMaskFinish: liveDraft,
                samplingNeutral: samplingNeutral,
                neutralSample: neutralSample,
                adjusting: isAdjusting,
                tileAspect: tileAspect,
                surround: surround,
                showDetailResolutionBadge: activeTab == .detail || liveDraft.hasDetail,
                loupeEnabled: loupeEnabled,
                loupePower: loupePower,
                zoom: $zoom,
                primaryPoint: $primaryPoint,
                secondaryPoint: $secondaryPoint,
                placingSecondary: $placingSecondary,
                loupePoint: $loupePoint,
                wipeSplit: $wipeSplit,
                canvasSize: $canvasSize,
                onSampleNeutral: { performNeutralSample(at: $0) },
                onCancelSampling: { cancelNeutralSampler() },
                onClearTonalMask: { tonalMaskZone = nil }
            ))
        }
    }

    // MARK: - Milestone 4: Synchronized 2x2 Negative Outputs Comparison Grid

    private func outputTileFinishStatus(for code: NegativeOutputCode) -> (label: String, isDraft: Bool)? {
        let committed = entryPerOutput[code.rawValue]
        let working: ScanFinish?
        if code.rawValue == draftOutput {
            working = liveDraft.isIdentity ? nil : liveDraft
        } else {
            working = draftPerOutput[code.rawValue].flatMap { $0.isIdentity ? nil : $0 }
        }
        if working != committed {
            return ("Draft", true)
        }
        if working != nil {
            return ("Saved finish", false)
        }
        return nil
    }

    private var outputsGridSection: some View {
        let tileByCode = Dictionary(uniqueKeysWithValues: outputTiles.map { ($0.code, $0) })
        let defaultEV = frozenPrintEV
        return GeometryReader { geo in
            let compactGrid = geo.size.width < 580
            VStack(spacing: 10) {
                // Controls bar above the 2x2 grid
                HStack(spacing: compactGrid ? 6 : 10) {
                    // Same settings vs Saved finishes picker
                    HStack(spacing: 2) {
                        ForEach(ScanOutputCompareMode.allCases) { mode in
                            let selected = outputCompareMode == mode
                            Button { outputCompareMode = mode } label: {
                                Text(mode.title)
                                    .font(.system(size: compactGrid ? 11.5 : 12.5, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .black : Color.silver)
                                    .padding(.horizontal, compactGrid ? 8 : 11)
                                    .frame(height: 30)
                                    .background(selected ? Color.marker : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("scan-outputs-compare-\(mode.rawValue)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.8), lineWidth: 0.6))

                    // Full frame vs Linked detail toggle
                    HStack(spacing: 2) {
                        Button { outputLinkedDetail = false } label: {
                            Text("Full frame")
                                .font(.system(size: compactGrid ? 11.5 : 12.5, weight: !outputLinkedDetail ? .semibold : .regular))
                                .foregroundStyle(!outputLinkedDetail ? .white : Color.silver)
                                .padding(.horizontal, compactGrid ? 8 : 10)
                                .frame(height: 30)
                                .background(!outputLinkedDetail ? Color.white.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("scan-outputs-full-frame")
                        .accessibilityAddTraits(!outputLinkedDetail ? .isSelected : [])

                        Button { outputLinkedDetail = true } label: {
                            Text("Linked detail")
                                .font(.system(size: compactGrid ? 11.5 : 12.5, weight: outputLinkedDetail ? .semibold : .regular))
                                .foregroundStyle(outputLinkedDetail ? .white : Color.silver)
                                .padding(.horizontal, compactGrid ? 8 : 10)
                                .frame(height: 30)
                                .background(outputLinkedDetail ? Color.white.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("scan-outputs-linked-detail")
                        .accessibilityAddTraits(outputLinkedDetail ? .isSelected : [])
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.8), lineWidth: 0.6))

                    Spacer(minLength: 4)

                    if !compactGrid {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.fill").font(.system(size: 10))
                            Text("Fixed dev · grain · crop · Lab Tech")
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(Color.silver)
                        .lineLimit(1)
                    }
                }

                if let outputsError {
                    Text(outputsError)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.marker)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Synchronized 2x2 grid of Endura, Crystal Archive, Kodak 2383, Lab Scan M
                let rows: [[NegativeOutputCode]] = [
                    [.endura, .crystalArchive],
                    [.kodak2383, .labScanM],
                ]
                VStack(spacing: 10) {
                    ForEach(0..<2, id: \.self) { rowIndex in
                        HStack(spacing: 10) {
                            ForEach(rows[rowIndex]) { code in
                                negativeOutputTileView(
                                    code: code,
                                    tile: tileByCode[code],
                                    fallbackEV: defaultEV,
                                    compact: compactGrid
                                )
                            }
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if draftOutput != entryOutput && baseEdit.assisted {
                    HStack(spacing: 6) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.marker)
                        Text("Apply switches to \(outputTitle) while holding Lab Tech totals. You can re-evaluate Lab Tech afterward.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.silver)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer()
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func negativeOutputTileView(code: NegativeOutputCode, tile: NegativeOutputTile?,
                                        fallbackEV: Double, compact: Bool) -> some View {
        let isActive = draftOutput == code.rawValue
        let isNative = nativeOutput == code.rawValue
        let status = outputTileFinishStatus(for: code)
        let ev = tile?.printEV ?? fallbackEV
        let evText = String(format: "Paper %+.2f EV", abs(ev) < 0.005 ? 0.0 : ev)

        return Button {
            selectNegativeOutput(code)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Color.black.opacity(0.32)
                    if let img = tile?.image {
                        ScanOutputTileImage(
                            image: img,
                            linkedDetail: outputLinkedDetail,
                            point: primaryPoint,
                            clippingOverlay: showingClipping
                        )
                    } else {
                        ProgressView().tint(.marker).controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isActive ? Color.marker : Color.rule.opacity(0.85),
                                  lineWidth: isActive ? 2.0 : 0.75))

                HStack(spacing: 5) {
                    Text(code.title)
                        .font(.system(size: compact ? 11.5 : 13, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? .white : Color.silver)
                        .lineLimit(1).minimumScaleFactor(0.8)

                    if isNative {
                        Text("Native")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    }
                    if isActive {
                        Text("Active")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.marker, in: RoundedRectangle(cornerRadius: 4))
                    }
                    if let status {
                        Text(status.label)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(status.isDraft ? Color.marker : Color.silver)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(status.isDraft ? Color.marker.opacity(0.16) : Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 4))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(evText)
                        .font(.system(size: compact ? 9.5 : 10.5, design: .monospaced))
                        .foregroundStyle(Color.silver)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .padding(8)
            .background(Color.white.opacity(isActive ? 0.065 : 0.025), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .strokeBorder(isActive ? Color.marker.opacity(0.55) : Color.rule.opacity(0.45), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("scan-output-tile-\(code.rawValue)")
        .accessibilityLabel("\(code.title)\(isNative ? ", stock native" : "")\(isActive ? ", active" : "")\(status.map { ", \($0.label)" } ?? ""), \(evText)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func zoomAndPinControls(compact: Bool) -> some View {
        let port = Viewport(size: canvasSize, aspect: aspect)
        return HStack(spacing: compact ? 4 : 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { zoom = Zoom() }
            } label: {
                Text("Fit")
                    .font(.system(size: 14, weight: zoom.factor == 1 && !zoom.showingPixels ? .semibold : .regular))
                    .foregroundStyle(zoom.factor == 1 && !zoom.showingPixels ? Color.white : .silver)
                    .frame(minWidth: 40, minHeight: 38).contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-zoom-fit")

            Button {
                guard canvasSize.width > 0 && canvasSize.height > 0 else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    zoom.actual(primaryPoint, port: port, pixels: session.printSize.width, scale: displayScale)
                }
            } label: {
                Text("1:1")
                    .font(.system(size: 14, weight: zoom.showingPixels ? .semibold : .regular))
                    .foregroundStyle(zoom.showingPixels ? Color.marker : .silver)
                    .frame(minWidth: 40, minHeight: 38).contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-zoom-1to1")
            .accessibilityLabel("Actual 1 to 1 pixels")

            if zoom.factor > 1.01 {
                Text(String(format: "%.1f×", zoom.factor))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.silver)
            }

            Spacer(minLength: 4)

            Button { toggleSecondaryPin() } label: {
                HStack(spacing: 5) {
                    Image(systemName: secondaryPoint != nil ? "pin.slash" : "pin")
                        .font(.system(size: 12, weight: .medium))
                    Text(secondaryPoint != nil ? "Clear 2nd" : "Pin 2nd detail")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(secondaryPoint != nil ? Color.marker : Color.silver)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(secondaryPoint != nil ? Color.marker.opacity(0.14) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(secondaryPoint != nil ? Color.marker.opacity(0.5) : Color.rule, lineWidth: 0.75))
            }
            .accessibilityIdentifier("scan-pin-secondary")
            .accessibilityHint("Pin a second detail crop to inspect shadows and highlights together")
        }
    }

    // MARK: - Tone | Color | Detail | Inspect Tab Bar

    private func tabBar(compact: Bool, equalWidth: Bool = false) -> some View {
        HStack(spacing: compact ? 2 : 3) {
            ForEach(ScanTab.allCases) { tab in
                let selected = activeTab == tab
                let hasChanges: Bool = {
                    switch tab {
                    case .tone: return draft.hasToneChanges
                    case .color: return draft.hasColorChanges
                    case .detail: return draft.hasDetailChanges
                    case .inspect: return false
                    }
                }()
                Button { selectTab(tab) } label: {
                    HStack(spacing: 4) {
                        Text(tab.rawValue)
                            .font(.system(size: compact ? 12 : 13, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .white : Color.silver)
                            .lineLimit(1).minimumScaleFactor(0.82)
                        if hasChanges {
                            Circle()
                                .fill(Color.marker)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .padding(.horizontal, equalWidth ? 6 : (compact ? 8 : 11))
                    .frame(maxWidth: equalWidth ? .infinity : nil)
                    .frame(height: compact ? 30 : 32)
                    .background(selected ? Color.white.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(selected ? Color.white.opacity(0.28) : Color.clear, lineWidth: 0.75))
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-tab-\(tab.rawValue.lowercased())")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.rule.opacity(0.8), lineWidth: 0.6))
    }

    // MARK: - Landscape Side Inspector

    private func inspectorPanel(width: CGFloat) -> some View {
        let stripWidth = width - 36
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    tabBar(compact: false, equalWidth: true)
                    HStack(spacing: 8) {
                        if activeTab == .tone && draft.hasToneChanges {
                            Button("Reset Tone") { resetToneGroup() }
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.silver)
                                .frame(minHeight: 30)
                                .accessibilityIdentifier("scan-reset-tone")
                        } else if activeTab == .color && draft.hasColorChanges {
                            Button("Reset Color") { resetColorGroup() }
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.silver)
                                .frame(minHeight: 30)
                                .accessibilityIdentifier("scan-reset-color")
                        } else if activeTab == .detail && hasAnyDetailDeviation {
                            Button("Reset Detail") { resetDetailGroup() }
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Color.silver)
                                .frame(minHeight: 30)
                                .accessibilityIdentifier("scan-reset-detail")
                        } else if activeTab == .inspect {
                            Text("Read-only tools · never alters export")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.silver.opacity(0.85))
                        }
                        Spacer(minLength: 4)
                        Button("Reset All") { resetAllScan() }
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(draft.isIdentity ? Color.silver.opacity(0.4) : Color.marker)
                            .frame(minHeight: 30)
                            .disabled(draft.isIdentity)
                            .accessibilityIdentifier("scan-reset")
                            .accessibilityLabel("Reset all Scan controls")
                    }
                }

                Rectangle().fill(Color.rule).frame(height: 0.5)

                if personalDefaultApplied != nil || activePreset != nil {
                    AnyView(activeFinishPresetBanner(compact: false))
                    Rectangle().fill(Color.rule).frame(height: 0.5)
                }

                if activeTab != .inspect {
                    AnyView(scaleSection(stripWidth: stripWidth, compact: false))
                    Rectangle().fill(Color.rule).frame(height: 0.5)
                }

                activeTabBody(compact: false)

                if activeTab != .inspect {
                    Rectangle().fill(Color.rule).frame(height: 0.5)
                    VStack(alignment: .leading, spacing: 8) {
                        SectionCaption("Inspection")
                        AnyView(zoomAndPinControls(compact: false))
                        if samplingNeutral {
                            Text("Tap any neutral surface on the photograph to sample global scan balance.")
                                .font(.caption).foregroundStyle(Color.marker)
                        } else if placingSecondary {
                            Text("Tap the photograph to place Detail 2, or drag either bracket.")
                                .font(.caption).foregroundStyle(Color.marker)
                        } else if secondaryPoint != nil {
                            Text("Drag bracket 1 (white) or bracket 2 (coral) to compare two regions across all five stops.")
                                .font(.caption).foregroundStyle(Color.silver)
                        } else {
                            Text("Developed emulsion and film exposure stay locked while adjusting Scan \(activeTab.rawValue.lowercased()).")
                                .font(.caption).foregroundStyle(Color.silver)
                        }
                    }
                }
            }
            .padding(18)
        }
    }

    // MARK: - Portrait Collapsible Deck

    private func portraitDeck(width: CGFloat, height: CGFloat, compact: Bool) -> some View {
        let margin: CGFloat = compact ? 14 : 24
        let stripWidth = max(240, width - 2 * margin)
        let activeVal = liveDraft.value(for: activeControl)
        let maxDeckHeight = max(260, min(460, height * 0.48))
        let splitHeader = width < 760
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        deckCollapsed.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: deckCollapsed ? "chevron.up" : "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                        if deckCollapsed {
                            Text(activeTab == .inspect
                                 ? "Inspect · \(surround.rawValue)"
                                 : "\(activeControl.title)  \(activeControl.format(activeVal))")
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(minWidth: 32, minHeight: 38).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-deck-toggle")
                .accessibilityLabel(deckCollapsed ? "Expand Scan controls" : "Collapse Scan controls")

                if !deckCollapsed {
                    tabBar(compact: true)
                }

                Spacer(minLength: 4)

                if !splitHeader || deckCollapsed {
                    comparisonBar(compact: compact)
                }

                if !deckCollapsed {
                    Button("Reset") { resetAllScan() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(draft.isIdentity ? Color.silver.opacity(0.4) : Color.marker)
                        .frame(minHeight: 38)
                        .disabled(draft.isIdentity)
                        .accessibilityIdentifier("scan-reset")
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, 4)

            if !deckCollapsed && splitHeader {
                HStack {
                    comparisonBar(compact: true)
                    Spacer()
                }
                .padding(.horizontal, margin)
                .padding(.bottom, 2)
            }

            if !deckCollapsed {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if personalDefaultApplied != nil || activePreset != nil {
                            AnyView(activeFinishPresetBanner(compact: compact))
                            Rectangle().fill(Color.rule).frame(height: 0.5)
                        }
                        if activeTab != .inspect {
                            AnyView(scaleSection(stripWidth: stripWidth, compact: compact))
                            Rectangle().fill(Color.rule).frame(height: 0.5)
                        }
                        activeTabBody(compact: compact)
                        if activeTab != .inspect {
                            Rectangle().fill(Color.rule).frame(height: 0.5)
                            AnyView(zoomAndPinControls(compact: compact))
                        }
                    }
                    .padding(.horizontal, margin)
                    .padding(.bottom, 16)
                }
                .frame(maxHeight: maxDeckHeight)
            } else {
                Spacer().frame(height: 10)
            }
        }
    }

    private func activeTabBody(compact: Bool) -> AnyView {
        switch activeTab {
        case .tone:
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                AnyView(toneCurveAndClippingSection(compact: compact))
                Rectangle().fill(Color.rule).frame(height: 0.5)
                AnyView(toneProfileSection(compact: compact))
                Rectangle().fill(Color.rule).frame(height: 0.5)
                AnyView(fadeGlowSection(compact: compact))
                Rectangle().fill(Color.rule).frame(height: 0.5)
                AnyView(advancedToneSection(compact: compact))
            })
        case .color:
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                AnyView(colorTreatmentsSection(compact: compact))
                Rectangle().fill(Color.rule).frame(height: 0.5)
                AnyView(globalColorSection(compact: compact))
                Rectangle().fill(Color.rule).frame(height: 0.5)
                AnyView(colorByToneSection(compact: compact))
            })
        case .detail:
            return AnyView(detailSection(compact: compact))
        case .inspect:
            return AnyView(inspectSection(compact: compact))
        }
    }

    // MARK: - Active Finish Preset & Personal Default Inline Bar

    @ViewBuilder
    private func activeFinishPresetBanner(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let def = personalDefaultApplied {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.marker)
                    Text("Personal default · \(def.name)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Button("Use neutral") {
                        resetAllScan()
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.marker)
                    .accessibilityIdentifier("scan-clear-personal-default")
                }
            }

            if let preset = activePreset {
                let modified = isActivePresetModified
                HStack(spacing: 6) {
                    Text("Finish preset: \(preset.name)")
                        .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if modified {
                        Text("Modified")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.orange, in: RoundedRectangle(cornerRadius: 4))
                            .accessibilityIdentifier("scan-active-preset-modified")
                    }
                    Spacer()
                    Text("\(Int((activePresetStrength * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.marker)
                }

                Slider(
                    value: Binding(
                        get: { activePresetStrength },
                        set: { previewActivePresetStrength($0) }
                    ),
                    in: 0.0...1.0,
                    step: 0.01,
                    onEditingChanged: { editing in
                        if !editing { commitActivePresetStrength() }
                    }
                )
                .accessibilityIdentifier("scan-active-preset-strength")
                .accessibilityLabel("Finish preset strength")

                HStack(spacing: 6) {
                    Button("Reload") { reloadActivePreset() }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityIdentifier("scan-preset-reload")

                    Button("Update") { updateActivePreset() }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(modified ? .black : .white)
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(modified ? Color.marker : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityIdentifier("scan-preset-update")

                    Button("Save As…") {
                        inlineSaveAsName = "\(preset.name) Copy"
                        inlineSaveAsGroup = preset.group
                        showingInlineSaveAs = true
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("scan-preset-save-as")

                    Spacer()

                    Button("Presets…") { showingPresets = true }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.marker)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.45), lineWidth: 0.65))
    }

    // MARK: - Primary 5-Control Visual Scale

    private func scaleSection(stripWidth: CGFloat, compact: Bool) -> some View {
        ScanVisualScale(
            frame: session.frame,
            aspect: aspect,
            primaryControls: primaryControlsForActiveTab,
            activeControl: $activeControl,
            draft: draft,
            liveDraft: liveDraft,
            audition: $audition,
            stripCenters: $stripCenters,
            primaryPoint: primaryPoint,
            secondaryPoint: secondaryPoint,
            stripWidth: stripWidth,
            compact: compact,
            editForScan: { editFor(scan: $0) },
            onCommit: { val, recenter in commitActive(val, recenter: recenter) },
            onResetControl: { resetControl($0) },
            onOpenPrecision: { precisionControl = $0 }
        )
    }

    // MARK: - Live Tone Curve & Per-Channel Clipping Readout

    private func toneCurveAndClippingSection(compact: Bool) -> some View {
        let stats = clippingStats
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ScanToneCurvePlot(finish: liveDraft)
                    .frame(width: compact ? 92 : 108, height: compact ? 74 : 84)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        SectionCaption("Clipping")
                        Spacer(minLength: 4)
                        if stats.hasInputDiscard {
                            Text("INPUT CLIP")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.orange, in: RoundedRectangle(cornerRadius: 4))
                        } else if stats.hasOutputClipping {
                            Text("OUT CLIP")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.marker.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                        } else {
                            Text("CLEAR")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.silver)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }

                    // Separate Input vs Output clipping rows
                    HStack(spacing: 8) {
                        Text("Input").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.silver)
                            .frame(width: 44, alignment: .leading)
                        clipPill(label: "Lo", pct: stats.input_low_pct, tint: .blue, warn: stats.input_low_pct > 0.05)
                        clipPill(label: "Hi", pct: stats.input_high_pct, tint: .orange, warn: stats.input_high_pct > 0.05)
                    }
                    HStack(spacing: 8) {
                        Text("Output").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.silver)
                            .frame(width: 44, alignment: .leading)
                        clipPill(label: "Lo", pct: stats.output_low_pct, tint: .blue, warn: stats.output_low_pct > 0.05)
                        clipPill(label: "Hi", pct: stats.output_high_pct, tint: Color.marker, warn: stats.output_high_pct > 0.05)
                    }

                    Text(String(format: "Floor %.1f%% · Ceiling %.1f%%", liveDraft.blacks, liveDraft.whites))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.silver)
                        .lineLimit(1)
                }
            }

            // Per-channel R / G / B low & high readout with text badges for accessibility
            HStack(spacing: 6) {
                channelClippingCard(channel: "R", swatch: Color(red: 0.95, green: 0.34, blue: 0.32),
                                    low: stats.r_low_pct, high: stats.r_high_pct)
                channelClippingCard(channel: "G", swatch: Color(red: 0.36, green: 0.84, blue: 0.48),
                                    low: stats.g_low_pct, high: stats.g_high_pct)
                channelClippingCard(channel: "B", swatch: Color(red: 0.36, green: 0.62, blue: 0.98),
                                    low: stats.b_low_pct, high: stats.b_high_pct)
            }
            .accessibilityIdentifier("scan-clipping-channels")
        }
    }

    private func clipPill(label: String, pct: Double, tint: Color, warn: Bool) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(warn ? tint : Color.silver)
            Text(String(format: "%.1f%%", pct))
                .font(.system(size: 10.5, weight: warn ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(warn ? .white : Color.silver)
        }
        .padding(.horizontal, 6).padding(.vertical, 2.5)
        .background(warn ? tint.opacity(0.18) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(warn ? tint.opacity(0.55) : Color.rule.opacity(0.5), lineWidth: 0.5))
    }

    private func channelClippingCard(channel: String, swatch: Color, low: Double, high: Double) -> some View {
        let lowWarn = low > 0.05
        let highWarn = high > 0.05
        let badgeText = (highWarn && lowWarn) ? "L/H" : (highWarn ? "HI" : "LO")
        let badgeColor: Color = highWarn ? Color.marker : Color.blue
        let lowColor: Color = lowWarn ? Color(red: 0.45, green: 0.72, blue: 1.0) : Color.silver
        let highColor: Color = highWarn ? Color.marker : Color.silver
        let bgColor: Color = (lowWarn || highWarn) ? Color.white.opacity(0.07) : Color.white.opacity(0.035)
        let borderColor: Color = highWarn
            ? Color.marker.opacity(0.45)
            : (lowWarn ? Color.blue.opacity(0.45) : Color.rule.opacity(0.6))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle().fill(swatch).frame(width: 6, height: 6)
                Text(channel).font(.system(size: 11, weight: .bold, design: .monospaced))
                Spacer(minLength: 2)
                if lowWarn || highWarn {
                    Text(badgeText)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeColor)
                }
            }
            HStack(spacing: 4) {
                Text("Lo").font(.system(size: 9.5)).foregroundStyle(Color.silver)
                Spacer(minLength: 0)
                Text(String(format: "%.1f%%", low))
                    .font(.system(size: 10, weight: lowWarn ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(lowColor)
            }
            HStack(spacing: 4) {
                Text("Hi").font(.system(size: 9.5)).foregroundStyle(Color.silver)
                Spacer(minLength: 0)
                Text(String(format: "%.1f%%", high))
                    .font(.system(size: 10, weight: highWarn ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(highColor)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(borderColor, lineWidth: 0.6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(channel) channel clipping")
        .accessibilityValue(String(format: "Low %.1f percent, High %.1f percent", low, high))
    }

    // MARK: - Tone Profiles (6 profiles + 0-100% Strength relative to profileEntry)

    private func toneProfileSection(compact: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    SectionCaption("Tone Profiles")
                    if let selectedProfile {
                        Text(profileRefined ? "\(selectedProfile.title) · Refined" : selectedProfile.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.marker)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if selectedProfile != nil && profileEntry != nil {
                    Button("Reset profile") { resetToneProfile() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.marker)
                        .accessibilityIdentifier("scan-profile-reset")
                        .accessibilityHint("Restore tone controls before applying this profile without resetting the film")
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(ScanToneProfile.allCases) { profile in
                    let active = selectedProfile == profile
                    Button { selectToneProfile(profile) } label: {
                        Text(profile.title)
                            .font(.system(size: compact ? 11.5 : 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .white : Color.silver)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .padding(.horizontal, 6)
                            .background(active ? Color.marker.opacity(0.20) : Color.white.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(active ? Color.marker : Color.rule, lineWidth: active ? 1.1 : 0.6))
                    }
                    .accessibilityIdentifier("scan-profile-\(profile.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            if let selectedProfile {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Profile strength")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(Int((profileStrength * 100).rounded()))%")
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.marker)
                    }
                    Slider(
                        value: Binding(
                            get: { profileStrength },
                            set: { previewProfileStrength($0) }
                        ),
                        in: 0.0...1.0,
                        step: 0.01,
                        onEditingChanged: { editing in
                            if !editing { commitProfileStrength() }
                        }
                    )
                    .accessibilityIdentifier("scan-profile-strength")
                    .accessibilityLabel("Tone profile strength")
                    .accessibilityValue("\(Int((profileStrength * 100).rounded())) percent")

                    // Affected controls summary
                    let affected = profileAffectedControls(for: selectedProfile)
                    if affected.isEmpty {
                        Text("Linear neutral curve · 0% restores your starting tone edit.")
                            .font(.system(size: 11)).foregroundStyle(Color.silver)
                    } else {
                        Text(affected.map { "\($0.shortTitle) \($0.format(liveDraft.value(for: $0), compact: true))" }.joined(separator: "  ·  "))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.silver)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.7), lineWidth: 0.5))
            }
        }
    }

    private func profileAffectedControls(for profile: ScanToneProfile) -> [ScanControl] {
        guard let entry = profileEntry else {
            return profile.overrides.map(\.0)
        }
        let shaped = ScanControl.toneFields.filter { $0 != .exposure }
        let changed = shaped.filter { abs(liveDraft.value(for: $0) - entry.value(for: $0)) > 1e-4 }
        return changed.isEmpty ? profile.overrides.map(\.0) : changed
    }

    // MARK: - Linked Fade & Glow Macro Controls

    private func fadeGlowSection(compact: Bool) -> some View {
        let fadeActive = abs(fadeValue) > 0.5
        let glowActive = abs(glowValue) > 0.5
        let anyActive = fadeActive || glowActive
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionCaption("Fade & Glow")
                Spacer()
                if anyActive {
                    Button("Reset") { resetFadeGlow() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.marker)
                        .accessibilityIdentifier("scan-fadeglow-reset")
                }
            }

            VStack(spacing: 8) {
                macroRow(
                    title: "Fade",
                    id: "scan-macro-fade",
                    value: fadeValue,
                    caption: fadeActive
                        ? linkedSummary(for: [.blacks, .shadowRolloff, .blackClip])
                        : "Drives Blacks, Shadow roll-off & Black clip",
                    active: fadeActive,
                    onChange: { previewFadeGlow(fade: $0, glow: glowValue) },
                    onEnd: { commitFadeGlow() }
                )

                macroRow(
                    title: "Glow",
                    id: "scan-macro-glow",
                    value: glowValue,
                    caption: glowActive
                        ? linkedSummary(for: [.whites, .highlightRolloff, .highlights])
                        : "Drives Whites, Highlight roll-off & Highlights",
                    active: glowActive,
                    onChange: { previewFadeGlow(fade: fadeValue, glow: $0) },
                    onEnd: { commitFadeGlow() }
                )
            }
        }
    }

    private func linkedSummary(for controls: [ScanControl]) -> String {
        let base = fadeGlowEntry ?? draft
        let changed = controls.filter { abs(liveDraft.value(for: $0) - base.value(for: $0)) > 1e-4 }
        let list = changed.isEmpty ? controls : changed
        return "→ " + list.map { "\($0.title) \($0.format(liveDraft.value(for: $0)))" }.joined(separator: " · ")
    }

    private func macroRow(title: String, id: String, value: Double, caption: String, active: Bool,
                          onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 13, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? .white : Color.silver)
                Spacer()
                Text(String(format: "%+.0f", abs(value) < 0.5 ? 0.0 : value))
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(active ? Color.marker : Color.silver)
            }
            Slider(
                value: Binding(get: { value }, set: { onChange($0) }),
                in: -100.0...100.0,
                step: 1.0,
                onEditingChanged: { editing in if !editing { onEnd() } }
            )
            .accessibilityIdentifier(id)
            .accessibilityLabel(title)
            .accessibilityValue(String(format: "%+.0f", value))
            Text(caption)
                .font(.system(size: 10.5, design: active ? .monospaced : .default))
                .foregroundStyle(active ? Color.marker.opacity(0.95) : Color.silver.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.white.opacity(active ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(active ? Color.marker.opacity(0.45) : Color.rule.opacity(0.5), lineWidth: 0.6))
    }

    // MARK: - Advanced Tone Collapsible Disclosure

    private func advancedToneSection(compact: Bool) -> some View {
        let modifiedCount = ScanControl.toneAdvancedControls.filter {
            abs(liveDraft.value(for: $0) - $0.resetValue) > 1e-6
        }.count
        let inputThresholdsDiscard = liveDraft.black_clip > 0 || liveDraft.white_clip < 100 || clippingStats.hasInputDiscard
        let recoveringHeadroom = liveDraft.white_clip > 100

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    showAdvancedTone.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: showAdvancedTone ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.silver)
                        .frame(width: 14)
                    SectionCaption("Advanced Tone")
                    if modifiedCount > 0 {
                        Text("\(modifiedCount)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.marker, in: Capsule())
                    }
                    if inputThresholdsDiscard {
                        Text("Input clip")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Text(showAdvancedTone ? "Hide" : "Levels & Roll-off")
                        .font(.system(size: 11.5)).foregroundStyle(Color.silver)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-advanced-tone-toggle")
            .accessibilityLabel(showAdvancedTone ? "Collapse Advanced Tone" : "Expand Advanced Tone")

            if showAdvancedTone {
                VStack(alignment: .leading, spacing: 10) {
                    // 1. Input Clipping (discarding thresholds)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("INPUT CLIPPING (PRE-CURVE)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.silver)
                            Spacer()
                            Text(String(format: "Lo %.1f%% · Hi %.1f%%",
                                        clippingStats.input_low_pct, clippingStats.input_high_pct))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(clippingStats.hasInputDiscard ? Color.orange : Color.silver)
                        }

                        advancedSliderRow(.blackClip)
                        advancedSliderRow(.whiteClip)

                        if inputThresholdsDiscard {
                            HStack(alignment: .top, spacing: 7) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                                    .padding(.top, 1)
                                Text(inputDiscardMessage)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.6))
                            .accessibilityIdentifier("scan-input-clip-warning")
                        } else if recoveringHeadroom {
                            Text("White clip above 100% pulls linear highlight headroom back into range before shaping.")
                                .font(.system(size: 11)).foregroundStyle(Color.silver)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // 2. Output Floor & Ceiling (non-destructive mapping)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("OUTPUT LEVELS (FLOOR / CEILING)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.silver)
                            Spacer()
                            Text(String(format: "%.1f%% – %.1f%%", liveDraft.blacks, liveDraft.whites))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color.silver)
                        }
                        advancedSliderRow(.blacks)
                        advancedSliderRow(.whites)
                        Text("Maps the output range without merging bright or dark detail.")
                            .font(.system(size: 10.5)).foregroundStyle(Color.silver.opacity(0.85))
                    }

                    // 3. Toe & Shoulder Roll-off
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TOE & SHOULDER ROLL-OFF")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.silver)
                        advancedSliderRow(.shadowRolloff)
                        advancedSliderRow(.highlightRolloff)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.6), lineWidth: 0.5))
            }
        }
    }

    private var inputDiscardMessage: String {
        if clippingStats.hasInputDiscard {
            return String(format: "Input thresholds discard %.1f%% dark and %.1f%% bright values before the tone curve. Use Blacks/Whites below to adjust output levels without merging tones.",
                          clippingStats.input_low_pct, clippingStats.input_high_pct)
        }
        return "Input Black/White clip thresholds discard tones outside [\(String(format: "%.1f", liveDraft.black_clip))%, \(String(format: "%.1f", liveDraft.white_clip))%] before the tone curve."
    }

    private func advancedSliderRow(_ control: ScanControl) -> some View {
        let val = liveDraft.value(for: control)
        let changed = abs(draft.value(for: control) - control.resetValue) > 1e-6
        let selectedOnStrip = activeControl == control
        return VStack(spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    audition = nil
                    macroAudition = nil
                    activeControl = control
                } label: {
                    HStack(spacing: 5) {
                        if selectedOnStrip {
                            Circle().fill(Color.marker).frame(width: 5, height: 5)
                        }
                        Text(control.title)
                            .font(.system(size: 12.5, weight: selectedOnStrip ? .semibold : .regular))
                            .foregroundStyle(selectedOnStrip ? .white : Color.silver)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-advanced-\(control.rawValue)")
                .accessibilityHint("Load \(control.title) on the five-stop visual strip")

                Spacer(minLength: 4)

                Button {
                    precisionControl = control
                } label: {
                    Text(control.format(val))
                        .font(.system(size: 12, weight: changed ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(changed ? Color.marker : Color.silver)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                .accessibilityLabel("Enter numeric \(control.title), currently \(control.format(val))")

                if changed {
                    Button { resetControl(control) } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.silver)
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel("Reset \(control.title)")
                }
            }
            Slider(
                value: Binding(
                    get: { liveDraft.value(for: control) },
                    set: { nextVal in
                        macroAudition = draft.with(nextVal, for: control)
                    }
                ),
                in: control.low...control.high,
                step: control.fineStep,
                onEditingChanged: { editing in
                    if !editing, let pending = macroAudition {
                        commit(pending, recenter: activeControl == control, source: .manual(control))
                    }
                }
            )
            .accessibilityIdentifier("scan-slider-\(control.rawValue)")
            .accessibilityLabel(control.title)
            .accessibilityValue(control.format(val))
        }
    }

    // MARK: - Milestone 3: Color Treatments (4 treatments + independent 0-100% Strength)

    private func colorTreatmentsSection(compact: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 2)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    SectionCaption("Color Treatments")
                    if let selectedColorTreatment {
                        Text(colorTreatmentRefined ? "\(selectedColorTreatment.title) · Refined" : selectedColorTreatment.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.marker)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if selectedColorTreatment != nil && colorEntry != nil {
                    Button("Reset color treatment") { resetColorTreatment() }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.marker)
                        .accessibilityIdentifier("scan-color-treatment-reset")
                        .accessibilityHint("Restore color controls before applying this treatment without changing tone")
                }
            }

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(ScanColorTreatment.allCases) { treatment in
                    let active = selectedColorTreatment == treatment
                    Button { selectColorTreatment(treatment) } label: {
                        Text(treatment.title)
                            .font(.system(size: compact ? 11.5 : 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .white : Color.silver)
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .padding(.horizontal, 8)
                            .background(active ? Color.marker.opacity(0.20) : Color.white.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(active ? Color.marker : Color.rule, lineWidth: active ? 1.1 : 0.6))
                    }
                    .accessibilityIdentifier("scan-color-treatment-\(treatment.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            if let selectedColorTreatment {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Color treatment strength")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(Int((colorTreatmentStrength * 100).rounded()))%")
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.marker)
                    }
                    Slider(
                        value: Binding(
                            get: { colorTreatmentStrength },
                            set: { previewColorTreatmentStrength($0) }
                        ),
                        in: 0.0...1.0,
                        step: 0.01,
                        onEditingChanged: { editing in
                            if !editing { commitColorTreatmentStrength() }
                        }
                    )
                    .accessibilityIdentifier("scan-color-treatment-strength")
                    .accessibilityLabel("Color treatment strength")
                    .accessibilityValue("\(Int((colorTreatmentStrength * 100).rounded())) percent")

                    let affected = colorTreatmentAffectedControls(for: selectedColorTreatment)
                    if affected.isEmpty {
                        Text("Original neutral color · 0% restores your starting color edit without affecting tone.")
                            .font(.system(size: 11)).foregroundStyle(Color.silver)
                    } else {
                        Text(affected.map { "\($0.shortTitle) \($0.format(liveDraft.value(for: $0), compact: true))" }.joined(separator: "  ·  "))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.silver)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.7), lineWidth: 0.5))
            }
        }
    }

    private func colorTreatmentAffectedControls(for treatment: ScanColorTreatment) -> [ScanControl] {
        guard let entry = colorEntry else {
            return treatment.overrides.map(\.0)
        }
        let changed = ScanControl.colorFields.filter { abs(liveDraft.value(for: $0) - entry.value(for: $0)) > 1e-4 }
        return changed.isEmpty ? treatment.overrides.map(\.0) : changed
    }

    // MARK: - Milestone 3: Global Balance, Neutral Sampling, Suggested Balance & Saturation

    private func globalColorSection(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionCaption("Global Balance & Saturation")
                Spacer()
                if liveDraft.warmth != 0 || liveDraft.tint != 0 || liveDraft.saturation != 100 {
                    Button("Reset") {
                        var next = draft
                        next.set(0, for: .warmth)
                        next.set(0, for: .tint)
                        next.set(100, for: .saturation)
                        commit(next, recenter: false, source: .manual(.warmth))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.silver)
                    .accessibilityIdentifier("scan-reset-global-color")
                }
            }

            // Explicit Neutral Sampling & Suggested Balance action buttons
            HStack(spacing: 8) {
                Button { toggleNeutralSampler() } label: {
                    HStack(spacing: 6) {
                        if samplingBusy {
                            ProgressView().controlSize(.mini).tint(Color.marker)
                        } else {
                            Image(systemName: samplingNeutral ? "eyedropper.full" : "eyedropper")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        Text(samplingNeutral ? "Cancel Sample" : "Sample Neutral")
                            .font(.system(size: compact ? 12 : 12.5, weight: .medium))
                    }
                    .foregroundStyle(samplingNeutral ? .black : .white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(samplingNeutral ? Color.marker : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(samplingNeutral ? Color.marker : Color.rule, lineWidth: 0.75))
                }
                .accessibilityIdentifier("scan-sample-neutral")
                .accessibilityHint("Tap then tap a neutral area on the photograph to compute white balance")

                Button { requestBalanceSuggestion() } label: {
                    HStack(spacing: 6) {
                        if suggestingBalance {
                            ProgressView().controlSize(.mini).tint(Color.marker)
                        } else {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        Text("Suggested Balance")
                            .font(.system(size: compact ? 12 : 12.5, weight: .medium))
                    }
                    .foregroundStyle(showBalanceProofs ? Color.marker : .white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(showBalanceProofs ? Color.marker.opacity(0.16) : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(showBalanceProofs ? Color.marker : Color.rule, lineWidth: 0.75))
                }
                .disabled(suggestingBalance)
                .accessibilityIdentifier("scan-suggest-balance")
                .accessibilityHint("Estimate Original, Neutral, Warmer, and Cooler balance proofs on request")
            }

            if samplingNeutral {
                HStack(spacing: 8) {
                    Image(systemName: "scope")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.marker)
                    Text("Tap a midtone neutral surface on the photograph to sample balance.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(9)
                .background(Color.marker.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.55), lineWidth: 0.75))
                .accessibilityIdentifier("scan-sample-armed-banner")
            }

            if let sampleError {
                Text(sampleError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }

            if let sample = neutralSample {
                neutralSamplerCard(sample)
            }

            if let suggestError {
                Text(suggestError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }

            if showBalanceProofs, let suggestion = balanceSuggestion {
                suggestedBalanceProofsCard(suggestion, compact: compact)
            }

            // Global Warmth, Tint, Saturation sliders
            VStack(spacing: 8) {
                ForEach(ScanControl.colorGlobalControls) { control in
                    colorSliderRow(control)
                }
            }

            // Live linked R-C, G-M, B-Y readouts for global warmth/tint
            linkedBalanceReadoutBar(warmth: liveDraft.warmth, tint: liveDraft.tint, idPrefix: "scan-global")
        }
    }

    private func neutralSamplerCard(_ sample: ScanNeutralSample) -> some View {
        let baseW = neutralBase?.warmth ?? draft.warmth
        let baseT = neutralBase?.tint ?? draft.tint
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: sample.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(sample.ok ? (sample.limited ? Color.orange : Color.green) : Color.orange)
                    Text(sample.ok ? "Neutral Sample" : "Sample Rejected")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Spacer()
                Button("Resample") { toggleNeutralSampler() }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.silver)
                Button("Cancel") { cancelNeutralSampler() }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.marker)
                    .accessibilityIdentifier("scan-neutral-cancel")
            }

            if !sample.ok {
                Text(sample.reason)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scan-neutral-rejected")
            } else {
                Text(String(format: "Solved cast: Warmth %+.2f · Tint %+.2f",
                            sample.requestedWarmth, sample.requestedTint))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.silver)

                if sample.limited {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .padding(.top, 1)
                        Text(sample.reason)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("scan-neutral-limited")
                }

                HStack(spacing: 6) {
                    neutralChoiceButton(
                        id: "current", title: "Current",
                        subtitle: String(format: "%+.2f / %+.2f", baseW, baseT),
                        selected: neutralChoice == "current"
                    )
                    neutralChoiceButton(
                        id: "half", title: "Half",
                        subtitle: String(format: "%+.2f / %+.2f", sample.halfWarmth, sample.halfTint),
                        selected: neutralChoice == "half"
                    )
                    neutralChoiceButton(
                        id: "full", title: "Full",
                        subtitle: String(format: "%+.2f / %+.2f", sample.fullWarmth, sample.fullTint),
                        selected: neutralChoice == "full"
                    )
                }

                HStack {
                    Text("Compares unadjusted, 50%, and full correction on pre-gamut output.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.silver.opacity(0.85))
                    Spacer()
                    Button("Done") { finishNeutralSampler() }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.marker)
                        .accessibilityIdentifier("scan-neutral-done")
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(sample.ok ? Color.marker.opacity(0.5) : Color.orange.opacity(0.6), lineWidth: 0.75))
    }

    private func neutralChoiceButton(id: String, title: String, subtitle: String, selected: Bool) -> some View {
        Button { applyNeutralChoice(id) } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .black : .white)
                Text(subtitle)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(selected ? .black.opacity(0.8) : Color.silver)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6).padding(.horizontal, 4)
            .background(selected ? Color.marker : Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(selected ? Color.marker : Color.rule, lineWidth: 0.6))
        }
        .accessibilityIdentifier("scan-neutral-\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func suggestedBalanceProofsCard(_ suggestion: ScanBalanceSuggestion, compact: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Text("Suggested Balance Proofs")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    if !suggestion.withheld {
                        Text("\(Int((suggestion.confidence * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.green.opacity(0.85), in: Capsule())
                    }
                }
                Spacer()
                Button("Close") { showBalanceProofs = false }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.silver)
                    .accessibilityIdentifier("scan-suggest-close")
            }

            if suggestion.withheld {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(suggestion.reason)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.6))
                .accessibilityIdentifier("scan-suggest-withheld")
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(suggestion.candidates) { candidate in
                    let candidateScan = draft
                        .with(candidate.warmth, for: .warmth)
                        .with(candidate.tint, for: .tint)
                    let applied = candidate.available
                        && abs(liveDraft.warmth - candidate.warmth) < 0.005
                        && abs(liveDraft.tint - candidate.tint) < 0.005
                    Button { applyBalanceCandidate(candidate) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ZStack {
                                PrintView(frame: session.frame, edit: editFor(scan: candidateScan),
                                          resolution: .proof, secondary: true)
                                    .frame(height: compact ? 64 : 76)
                                    .frame(maxWidth: .infinity)
                                    .clipped()
                                    .opacity(candidate.available ? 1.0 : 0.35)
                                if !candidate.available {
                                    Text("Withheld")
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(.black.opacity(0.75), in: Capsule())
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(applied ? Color.marker : Color.rule.opacity(0.8),
                                              lineWidth: applied ? 1.5 : 0.6))

                            HStack(spacing: 4) {
                                Text(candidate.title)
                                    .font(.system(size: 11.5, weight: applied ? .semibold : .medium))
                                    .foregroundStyle(candidate.available ? .white : Color.silver.opacity(0.55))
                                Spacer(minLength: 2)
                                Text(String(format: "W%+.2f T%+.2f", candidate.warmth, candidate.tint))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(applied ? Color.marker : Color.silver)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                        .padding(6)
                        .background(Color.white.opacity(applied ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .disabled(!candidate.available)
                    .accessibilityIdentifier("scan-suggest-\(candidate.id)")
                    .accessibilityLabel("\(candidate.title) balance proof, warmth \(String(format: "%+.2f", candidate.warmth)), tint \(String(format: "%+.2f", candidate.tint))")
                    .accessibilityAddTraits(applied ? .isSelected : [])
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.8), lineWidth: 0.6))
    }

    // MARK: - Milestone 3: Three-Way Color by Tone + Ranges/Feather + Mask Preview

    private func colorByToneSection(compact: Bool) -> some View {
        let zoneW = liveDraft.value(for: selectedColorZone.warmthControl)
        let zoneT = liveDraft.value(for: selectedColorZone.tintControl)
        let zoneModified = abs(draft.value(for: selectedColorZone.warmthControl)) > 1e-6
            || abs(draft.value(for: selectedColorZone.tintControl)) > 1e-6
        let maskActive = tonalMaskZone != nil

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionCaption("Color by Tone")
                Spacer()
                if zoneModified {
                    Button("Reset \(selectedColorZone.title)") { resetColorZone(selectedColorZone) }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.silver)
                        .accessibilityIdentifier("scan-reset-zone-\(selectedColorZone.rawValue)")
                }
                Button { toggleTonalMaskPreview() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: maskActive ? "circle.lefthalf.filled" : "circle.dashed")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Mask preview")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(maskActive ? .black : .white)
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(maskActive ? Color.marker : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(maskActive ? Color.marker : Color.rule, lineWidth: 0.7))
                }
                .accessibilityIdentifier("scan-tonal-mask-toggle")
                .accessibilityAddTraits(maskActive ? .isSelected : [])
            }

            if maskActive {
                HStack(spacing: 5) {
                    ForEach([("all", "All"), ("shadows", "Shadows"), ("midtones", "Midtones"), ("highlights", "Highlights")], id: \.0) { code, label in
                        let sel = tonalMaskZone == code
                        Button { tonalMaskZone = code } label: {
                            Text(label)
                                .font(.system(size: 11, weight: sel ? .semibold : .regular))
                                .foregroundStyle(sel ? .black : Color.silver)
                                .frame(maxWidth: .infinity).frame(height: 26)
                                .background(sel ? Color.marker : Color.white.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 5))
                        }
                        .accessibilityIdentifier("scan-tonal-mask-\(code)")
                        .accessibilityAddTraits(sel ? .isSelected : [])
                    }
                }
            }

            // Shadows | Midtones | Highlights picker
            HStack(spacing: 4) {
                ForEach(ScanColorZone.allCases) { zone in
                    let selected = selectedColorZone == zone
                    let hasEdit = abs(liveDraft.value(for: zone.warmthControl)) > 1e-6
                        || abs(liveDraft.value(for: zone.tintControl)) > 1e-6
                    let swatch: Color = (zone == .shadows)
                        ? Color(red: 0.25, green: 0.56, blue: 0.98)
                        : (zone == .midtones ? Color(red: 0.24, green: 0.80, blue: 0.48)
                                             : Color(red: 0.98, green: 0.65, blue: 0.20))
                    Button { selectColorZone(zone) } label: {
                        HStack(spacing: 5) {
                            Circle().fill(swatch).frame(width: 6, height: 6)
                            Text(zone.title)
                                .font(.system(size: compact ? 12 : 12.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .white : Color.silver)
                            if hasEdit {
                                Circle().fill(Color.marker).frame(width: 4.5, height: 4.5)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(selected ? Color.white.opacity(0.11) : Color.white.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(selected ? swatch.opacity(0.9) : Color.rule.opacity(0.7),
                                          lineWidth: selected ? 1.1 : 0.6))
                    }
                    .accessibilityIdentifier("scan-zone-\(zone.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            // Active zone Warmth & Tint sliders
            VStack(spacing: 8) {
                colorSliderRow(selectedColorZone.warmthControl)
                colorSliderRow(selectedColorZone.tintControl)
            }

            // Live linked R-C, G-M, B-Y readouts for active tonal zone
            linkedBalanceReadoutBar(warmth: zoneW, tint: zoneT, idPrefix: "scan-zone-\(selectedColorZone.rawValue)")

            // Tonal zone weight curve + Shadow end / Highlight start / Feather sliders
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("TONAL RANGES & FEATHER")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.silver)
                    Spacer()
                    Text(String(format: "Sh %.2f · Hi %.2f · Fth %.2f",
                                liveDraft.shadow_end, liveDraft.highlight_start, liveDraft.feather))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.silver)
                }

                ScanTonalWeightPlot(finish: liveDraft, activeZone: selectedColorZone)
                    .frame(height: compact ? 42 : 48)

                ForEach(ScanControl.colorRangeControls) { control in
                    colorSliderRow(control)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.6), lineWidth: 0.5))
        }
    }

    private func linkedBalanceReadoutBar(warmth: Double, tint: Double, idPrefix: String) -> some View {
        let r = ScanMath.linkedColorReadouts(warmth: warmth, tint: tint)
        let items: [(String, Double, Color)] = [
            ("R–C", r.redCyan, Color(red: 0.96, green: 0.38, blue: 0.36)),
            ("G–M", r.greenMagenta, Color(red: 0.36, green: 0.84, blue: 0.48)),
            ("B–Y", r.blueYellow, Color(red: 0.38, green: 0.64, blue: 0.98)),
        ]
        return HStack(spacing: 6) {
            ForEach(items, id: \.0) { label, val, swatch in
                let active = abs(val) > 0.004
                HStack(spacing: 4) {
                    Circle().fill(swatch).frame(width: 5.5, height: 5.5)
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.silver)
                    Spacer(minLength: 2)
                    Text(String(format: "%+.2f", abs(val) < 0.0005 ? 0.0 : val))
                        .font(.system(size: 10.5, weight: active ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(active ? .white : Color.silver)
                }
                .padding(.horizontal, 7).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(Color.white.opacity(active ? 0.065 : 0.035), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(active ? swatch.opacity(0.45) : Color.rule.opacity(0.5), lineWidth: 0.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("\(idPrefix)-balance-readouts")
        .accessibilityLabel("Linked color balance readouts")
        .accessibilityValue(String(format: "Red Cyan %+.2f, Green Magenta %+.2f, Blue Yellow %+.2f",
                                   r.redCyan, r.greenMagenta, r.blueYellow))
    }

    private func colorSliderRow(_ control: ScanControl) -> some View {
        let val = liveDraft.value(for: control)
        let changed = abs(draft.value(for: control) - control.resetValue) > 1e-6
        let selectedOnStrip = activeControl == control
        let ends = control.axisEndLabels
        return VStack(spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    audition = nil
                    macroAudition = nil
                    activeControl = control
                } label: {
                    HStack(spacing: 5) {
                        if selectedOnStrip {
                            Circle().fill(Color.marker).frame(width: 5, height: 5)
                        }
                        Text(control.title)
                            .font(.system(size: 12.5, weight: selectedOnStrip ? .semibold : .regular))
                            .foregroundStyle(selectedOnStrip ? .white : Color.silver)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-color-select-\(control.rawValue)")
                .accessibilityHint("Load \(control.title) on the five-stop visual strip")

                Spacer(minLength: 4)

                Button { precisionControl = control } label: {
                    Text(control.format(val))
                        .font(.system(size: 12, weight: changed ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(changed ? Color.marker : Color.silver)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                .accessibilityLabel("Enter numeric \(control.title), currently \(control.format(val))")

                if changed {
                    Button { resetControl(control) } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.silver)
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel("Reset \(control.title)")
                }
            }
            Slider(
                value: Binding(
                    get: { liveDraft.value(for: control) },
                    set: { nextVal in
                        macroAudition = draft.with(nextVal, for: control)
                    }
                ),
                in: control.low...control.high,
                step: control.fineStep,
                onEditingChanged: { editing in
                    if !editing, let pending = macroAudition {
                        commit(pending, recenter: activeControl == control, source: .manual(control))
                    }
                }
            )
            .accessibilityIdentifier("scan-slider-\(control.rawValue)")
            .accessibilityLabel(control.title)
            .accessibilityValue(control.format(val))

            if let (loWord, hiWord) = ends {
                HStack {
                    Text(loWord)
                    Spacer()
                    Text(hiWord)
                }
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.silver.opacity(0.72))
            }
        }
    }

    // MARK: - Milestone 5: Manual Scanner Detail Tab

    private func detailSection(compact: Bool) -> some View {
        let port = Viewport(size: canvasSize, aspect: aspect)
        let activePreset = matchedDetailPreset
        let isNativeMain = zoom.showingPixels
        let badgeText = isNativeMain ? "Native 1:1" : (loupeEnabled ? "Preview · Loupe 1:1" : "Preview")
        let badgeCaption: String = {
            if isNativeMain {
                return "Inspecting actual native pixels — edge sharpening and smoothing match export 1:1."
            }
            if loupeEnabled {
                return "Main canvas is scaled preview; movable loupe shows native 1:1 detail."
            }
            return "Main canvas is scaled preview. Zoom to 1:1 or turn on the Native Loupe to judge fine detail accurately."
        }()

        return VStack(alignment: .leading, spacing: 12) {
            // Clear Preview vs Native 1:1 banner + quick zoom / loupe actions
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill((isNativeMain || loupeEnabled) ? Color.marker : Color.orange)
                            .frame(width: 6.5, height: 6.5)
                        Text(badgeText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle((isNativeMain || loupeEnabled) ? Color.marker : .white)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(((isNativeMain || loupeEnabled) ? Color.marker : Color.orange).opacity(0.16),
                                in: Capsule())
                    .overlay(Capsule().strokeBorder(((isNativeMain || loupeEnabled) ? Color.marker : Color.orange).opacity(0.55), lineWidth: 0.7))
                    .accessibilityIdentifier("scan-detail-resolution-badge")

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            if zoom.showingPixels {
                                zoom = Zoom()
                            } else if canvasSize.width > 0 && canvasSize.height > 0 {
                                zoom.actual(primaryPoint, port: port, pixels: session.printSize.width, scale: displayScale)
                            }
                        }
                    } label: {
                        Text(isNativeMain ? "Fit" : "1:1")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isNativeMain ? .black : .white)
                            .padding(.horizontal, 9).frame(height: 28)
                            .background(isNativeMain ? Color.marker : Color.white.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityIdentifier("scan-detail-toggle-1to1")

                    Button {
                        loupeEnabled.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Loupe")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(loupeEnabled ? .black : .white)
                        .padding(.horizontal, 9).frame(height: 28)
                        .background(loupeEnabled ? Color.marker : Color.white.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityIdentifier("scan-detail-toggle-loupe")
                }

                Text(badgeCaption)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.silver)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.7), lineWidth: 0.6))

            // Editable Detail presets: Off | Gentle | Crisp
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        SectionCaption("Detail Presets")
                        Text(activePreset?.title ?? "Custom")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(activePreset == .off ? Color.silver : Color.marker)
                    }
                    Spacer()
                    if hasAnyDetailDeviation {
                        Button("Reset Detail") { resetDetailGroup() }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.marker)
                            .accessibilityIdentifier("scan-detail-reset-inline")
                    }
                }

                HStack(spacing: 6) {
                    ForEach(ScanDetailPreset.allCases) { preset in
                        let selected = activePreset == preset
                        Button { applyDetailPreset(preset) } label: {
                            Text(preset.title)
                                .font(.system(size: compact ? 12 : 12.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(selected ? Color.marker : Color.white.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(selected ? Color.marker : Color.rule, lineWidth: selected ? 1.0 : 0.6))
                        }
                        .accessibilityIdentifier("scan-detail-preset-\(preset.rawValue)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            // Edge sharpening group (Amount, Radius px, Threshold)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("EDGE SHARPENING")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.silver)
                    Spacer()
                    if liveDraft.sharpen_amount > 0 {
                        Text(String(format: "%.0f · %.1f px", liveDraft.sharpen_amount, liveDraft.sharpen_radius))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.marker)
                    }
                }
                detailSliderRow(.sharpenAmount, labelOverride: "Amount")
                detailSliderRow(.sharpenRadius, labelOverride: "Radius (px)")
                detailSliderRow(.sharpenThreshold, labelOverride: "Threshold")
            }
            .padding(10)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.6), lineWidth: 0.5))

            // Grain smoothing & Chroma smoothing
            VStack(alignment: .leading, spacing: 8) {
                Text("NOISE & GRAIN SMOOTHING")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.silver)
                detailSliderRow(.grainSmooth)
                detailSliderRow(.chromaSmooth)
            }
            .padding(10)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.6), lineWidth: 0.5))

            Text("Manual scanner detail runs on developed scan output at native scale. Simulated film grain seed and emulsion development stay unchanged.")
                .font(.system(size: 11))
                .foregroundStyle(Color.silver.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detailSliderRow(_ control: ScanControl, labelOverride: String? = nil) -> some View {
        let val = liveDraft.value(for: control)
        let changed = abs(draft.value(for: control) - control.resetValue) > 1e-6
        let selectedOnStrip = activeControl == control
        let title = labelOverride ?? control.title
        return VStack(spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    audition = nil
                    macroAudition = nil
                    activeControl = control
                } label: {
                    HStack(spacing: 5) {
                        if selectedOnStrip {
                            Circle().fill(Color.marker).frame(width: 5, height: 5)
                        }
                        Text(title)
                            .font(.system(size: 12.5, weight: selectedOnStrip ? .semibold : .regular))
                            .foregroundStyle(selectedOnStrip ? .white : Color.silver)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-detail-select-\(control.rawValue)")
                .accessibilityHint("Load \(control.title) on the five-stop visual strip")

                Spacer(minLength: 4)

                Button { precisionControl = control } label: {
                    Text(control.format(val))
                        .font(.system(size: 12, weight: changed ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(changed ? Color.marker : Color.silver)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                .accessibilityLabel("Enter numeric \(control.title), currently \(control.format(val))")

                if changed {
                    Button { resetControl(control) } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.silver)
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel("Reset \(control.title)")
                }
            }
            Slider(
                value: Binding(
                    get: { liveDraft.value(for: control) },
                    set: { nextVal in
                        macroAudition = draft.with(nextVal, for: control)
                    }
                ),
                in: control.low...control.high,
                step: control.fineStep,
                onEditingChanged: { editing in
                    if !editing, let pending = macroAudition {
                        commit(pending, recenter: activeControl == control, source: .manual(control))
                    }
                }
            )
            .accessibilityIdentifier("scan-slider-\(control.rawValue)")
            .accessibilityLabel(control.title)
            .accessibilityValue(control.format(val))
        }
    }

    // MARK: - Milestone 5: Inspect Tab (Scopes, Neutral Surround, Movable Native Loupe)

    private func inspectSection(compact: Bool) -> some View {
        let scopeTag = baseEdit.crop == nil ? "Frame" : "Crop"
        let statusTag = scopesData?.statusLabel ?? (isAdjusting ? "Draft" : "Settled")

        return VStack(alignment: .leading, spacing: 12) {
            // 1. Live Scopes toggle + quick kind selector
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    SectionCaption("Scopes")
                    Spacer()
                    Button { toggleScopes() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showScopes ? "chart.bar.fill" : "chart.bar")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(showScopes ? "Visible" : "Show Scopes")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(showScopes ? .black : .white)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(showScopes ? Color.marker : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(showScopes ? Color.marker : Color.rule, lineWidth: 0.7))
                    }
                    .accessibilityIdentifier("scan-scopes-toggle")
                    .accessibilityAddTraits(showScopes ? .isSelected : [])
                }

                Text("Output · sRGB · \(scopeTag) · \(statusTag)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color.silver)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 84 : 92), spacing: 6)], spacing: 6) {
                    ForEach(ScanScopeKind.allCases) { kind in
                        let selected = showScopes && selectedScopeKind == kind
                        Button {
                            selectedScopeKind = kind
                            if !showScopes { toggleScopes(true) }
                        } label: {
                            Text(kind.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .black : Color.silver)
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity).frame(height: 30)
                                .padding(.horizontal, 6)
                                .background(selected ? Color.marker : Color.white.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(selected ? Color.marker : Color.rule.opacity(0.7), lineWidth: 0.6))
                        }
                        .accessibilityIdentifier("scan-scope-kind-\(kind.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                if let s = scopesData, showScopes {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("COLOR BY BRIGHTNESS (Cb / Cr)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.silver.opacity(0.85))
                        HStack(spacing: 6) {
                            scopeZoneBadge("Sh", cb: s.shadowCast.cb, cr: s.shadowCast.cr)
                            scopeZoneBadge("Mid", cb: s.midtoneCast.cb, cr: s.midtoneCast.cr)
                            scopeZoneBadge("Hi", cb: s.highlightCast.cb, cr: s.highlightCast.cr)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.65), lineWidth: 0.6))

            // 2. Neutral Surround selector (Dark | Mid-gray | Light)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionCaption("Surround")
                    Spacer()
                    Text("Viewing matte only")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.silver)
                }

                HStack(spacing: 6) {
                    ForEach(ScanSurround.allCases) { option in
                        let selected = surround == option
                        Button { surround = option } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(option.backgroundColor)
                                    .frame(width: 14, height: 14)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
                                Text(option.rawValue)
                                    .font(.system(size: compact ? 11.5 : 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .white : Color.silver)
                                    .lineLimit(1).minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .padding(.horizontal, 6)
                            .background(selected ? Color.white.opacity(0.13) : Color.white.opacity(0.04),
                                        in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(selected ? Color.marker : Color.rule.opacity(0.7),
                                              lineWidth: selected ? 1.2 : 0.6))
                        }
                        .accessibilityIdentifier("scan-surround-\(option.rawValue.lowercased())")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.65), lineWidth: 0.6))

            // 3. Movable Native Loupe toggle & controls
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SectionCaption("Movable Native Loupe")
                    Spacer()
                    Button { loupeEnabled.toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: loupeEnabled ? "magnifyingglass.circle.fill" : "magnifyingglass.circle")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(loupeEnabled ? "Active" : "Enable")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(loupeEnabled ? .black : .white)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(loupeEnabled ? Color.marker : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(loupeEnabled ? Color.marker : Color.rule, lineWidth: 0.7))
                    }
                    .accessibilityIdentifier("scan-loupe-toggle")
                    .accessibilityAddTraits(loupeEnabled ? .isSelected : [])
                }

                if loupeEnabled {
                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            ForEach([(CGFloat(1.0), "1:1"), (CGFloat(2.0), "2×")], id: \.1) { factor, title in
                                let sel = abs(loupePower - factor) < 0.05
                                Button { loupePower = factor } label: {
                                    Text(title)
                                        .font(.system(size: 11.5, weight: sel ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(sel ? .black : Color.silver)
                                        .padding(.horizontal, 10).frame(height: 28)
                                        .background(sel ? Color.marker : Color.clear,
                                                    in: RoundedRectangle(cornerRadius: 5))
                                }
                                .accessibilityIdentifier("scan-loupe-power-\(title)")
                            }
                        }
                        .padding(2)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))

                        Text(String(format: "X %.0f%% · Y %.0f%%", loupePoint.x * 100, loupePoint.y * 100))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Color.silver)

                        Spacer()

                        Button("Center") {
                            loupePoint = CGPoint(x: 0.5, y: 0.5)
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.silver)
                        .accessibilityIdentifier("scan-loupe-center")
                    }
                }

                Text("Drag the loupe across the photograph for native 1:1 detail. Retains position across edits and never affects exports.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.silver.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.65), lineWidth: 0.6))

            // 4. Zoom & Detail Brackets
            VStack(alignment: .leading, spacing: 8) {
                SectionCaption("Zoom & Detail Brackets")
                zoomAndPinControls(compact: compact)
            }
        }
    }

    private func scopeZoneBadge(_ label: String, cb: Double, cr: Double) -> some View {
        let shifted = hypot(cb, cr) > 0.025
        return VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(shifted ? Color.marker : Color.silver)
            Text(String(format: "%+.2f / %+.2f", cb, cr))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(shifted ? .white : Color.silver)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Live Tonal Color Weight Curve Plot (uses ScanMath.tonalWeights)

private struct ScanTonalWeightPlot: View {
    let finish: ScanFinish
    let activeZone: ScanColorZone

    var body: some View {
        Canvas { ctx, size in
            let inset: CGFloat = 5
            let w = max(1, size.width - inset * 2)
            let h = max(1, size.height - inset * 2)
            let rect = CGRect(x: inset, y: inset, width: w, height: h)

            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6),
                     with: .color(Color.white.opacity(0.04)))
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6),
                       with: .color(Color.rule.opacity(0.65)), lineWidth: 0.5)

            let steps = 64
            var pSh = Path(), pMid = Path(), pHi = Path()
            for i in 0...steps {
                let t = Double(i) / Double(steps)
                let y = t * t // perceptual axis t = sqrt(y) matches shadow_end / highlight_start directly
                let wt = ScanMath.tonalWeights(y: y, finish)
                let x = rect.minX + w * CGFloat(t)
                let ptSh = CGPoint(x: x, y: rect.maxY - h * CGFloat(wt.shadows))
                let ptMid = CGPoint(x: x, y: rect.maxY - h * CGFloat(wt.midtones))
                let ptHi = CGPoint(x: x, y: rect.maxY - h * CGFloat(wt.highlights))
                if i == 0 {
                    pSh.move(to: ptSh); pMid.move(to: ptMid); pHi.move(to: ptHi)
                } else {
                    pSh.addLine(to: ptSh); pMid.addLine(to: ptMid); pHi.addLine(to: ptHi)
                }
            }
            let blue = Color(red: 0.25, green: 0.56, blue: 0.98)
            let green = Color(red: 0.24, green: 0.80, blue: 0.48)
            let amber = Color(red: 0.98, green: 0.65, blue: 0.20)
            ctx.stroke(pSh, with: .color(blue.opacity(activeZone == .shadows ? 1.0 : 0.45)),
                       lineWidth: activeZone == .shadows ? 1.8 : 1.0)
            ctx.stroke(pMid, with: .color(green.opacity(activeZone == .midtones ? 1.0 : 0.45)),
                       lineWidth: activeZone == .midtones ? 1.8 : 1.0)
            ctx.stroke(pHi, with: .color(amber.opacity(activeZone == .highlights ? 1.0 : 0.45)),
                       lineWidth: activeZone == .highlights ? 1.8 : 1.0)

            // Vertical markers for shadow_end and highlight_start
            let sx = rect.minX + w * CGFloat(finish.shadow_end)
            let hx = rect.minX + w * CGFloat(finish.highlight_start)
            var m1 = Path(); m1.move(to: CGPoint(x: sx, y: rect.minY)); m1.addLine(to: CGPoint(x: sx, y: rect.maxY))
            var m2 = Path(); m2.move(to: CGPoint(x: hx, y: rect.minY)); m2.addLine(to: CGPoint(x: hx, y: rect.maxY))
            ctx.stroke(m1, with: .color(blue.opacity(0.5)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
            ctx.stroke(m2, with: .color(amber.opacity(0.5)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tonal color zone weights")
        .accessibilityValue(String(format: "Shadow end %.2f, Highlight start %.2f, Feather %.2f",
                                   finish.shadow_end, finish.highlight_start, finish.feather))
    }
}

// MARK: - Live Tone Curve Plot (uses ScanMath.evalToneCurve)

private struct ScanToneCurvePlot: View {
    let finish: ScanFinish

    var body: some View {
        Canvas { ctx, size in
            let inset: CGFloat = 6
            let w = max(1, size.width - inset * 2)
            let h = max(1, size.height - inset * 2)
            let rect = CGRect(x: inset, y: inset, width: w, height: h)

            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7),
                     with: .color(Color.white.opacity(0.045)))
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 7),
                       with: .color(Color.rule.opacity(0.75)), lineWidth: 0.6)

            // Quarter grid
            for q in [0.25, 0.5, 0.75] {
                let gx = rect.minX + w * q
                let gy = rect.minY + h * q
                var v = Path()
                v.move(to: CGPoint(x: gx, y: rect.minY))
                v.addLine(to: CGPoint(x: gx, y: rect.maxY))
                ctx.stroke(v, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
                var hz = Path()
                hz.move(to: CGPoint(x: rect.minX, y: gy))
                hz.addLine(to: CGPoint(x: rect.maxX, y: gy))
                ctx.stroke(hz, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
            }

            // Diagonal identity line
            var diag = Path()
            diag.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            diag.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            ctx.stroke(diag, with: .color(.white.opacity(0.20)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

            // Input clipping markers (vertical)
            if finish.black_clip > 0 {
                let bx = rect.minX + w * CGFloat(min(1.0, finish.black_clip * 0.01))
                var p = Path()
                p.move(to: CGPoint(x: bx, y: rect.minY))
                p.addLine(to: CGPoint(x: bx, y: rect.maxY))
                ctx.stroke(p, with: .color(.blue.opacity(0.7)), lineWidth: 0.8)
            }
            if finish.white_clip < 100 {
                let wx = rect.minX + w * CGFloat(min(1.0, finish.white_clip * 0.01))
                var p = Path()
                p.move(to: CGPoint(x: wx, y: rect.minY))
                p.addLine(to: CGPoint(x: wx, y: rect.maxY))
                ctx.stroke(p, with: .color(.orange.opacity(0.8)), lineWidth: 0.8)
            }

            // Output floor / ceiling markers (horizontal)
            if finish.blacks > 0 {
                let by = rect.maxY - h * CGFloat(min(1.0, finish.blacks * 0.01))
                var p = Path()
                p.move(to: CGPoint(x: rect.minX, y: by))
                p.addLine(to: CGPoint(x: rect.maxX, y: by))
                ctx.stroke(p, with: .color(.white.opacity(0.32)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
            }
            if finish.whites < 100 {
                let wy = rect.maxY - h * CGFloat(min(1.0, finish.whites * 0.01))
                var p = Path()
                p.move(to: CGPoint(x: rect.minX, y: wy))
                p.addLine(to: CGPoint(x: rect.maxX, y: wy))
                ctx.stroke(p, with: .color(.white.opacity(0.32)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
            }

            // Evaluated tone curve (65 samples in [0, 1])
            var curve = Path()
            let steps = 64
            for i in 0...steps {
                let x = Double(i) / Double(steps)
                let y = min(1.0, max(0.0, ScanMath.evalToneCurve(x, finish)))
                let pt = CGPoint(x: rect.minX + w * CGFloat(x), y: rect.maxY - h * CGFloat(y))
                if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            ctx.stroke(curve, with: .color(finish.hasToneCurve ? Color.marker : .white.opacity(0.85)), lineWidth: 1.7)

            // 18% gray contrast pivot indicator
            let py = min(1.0, max(0.0, ScanMath.evalToneCurve(0.18, finish)))
            let pivotPt = CGPoint(x: rect.minX + w * 0.18, y: rect.maxY - h * CGFloat(py))
            ctx.fill(Path(ellipseIn: CGRect(x: pivotPt.x - 2.5, y: pivotPt.y - 2.5, width: 5, height: 5)),
                     with: .color(.white))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scan tone curve")
        .accessibilityValue(finish.hasToneCurve ? "Modified tone curve" : "Linear identity tone curve")
    }
}

// MARK: - 5-Control Primary Strip + 5-Tile Visual Scale + Fine Ruler + Full-Range Rail

private struct ScanVisualScale: View {
    let frame: Frame
    let aspect: CGFloat
    let primaryControls: [ScanControl]
    @Binding var activeControl: ScanControl
    let draft: ScanFinish
    let liveDraft: ScanFinish
    @Binding var audition: Double?
    @Binding var stripCenters: [ScanControl: Double]
    let primaryPoint: CGPoint
    let secondaryPoint: CGPoint?
    let stripWidth: CGFloat
    let compact: Bool
    let editForScan: (ScanFinish) -> Edit
    let onCommit: (Double, Bool) -> Void
    let onResetControl: (ScanControl) -> Void
    let onOpenPrecision: (ScanControl) -> Void

    @GestureState private var sweeping = false
    @GestureState private var adjustingRuler = false
    @GestureState private var scrubbingRange = false

    private var currentValue: Double { draft.value(for: activeControl) }
    private var activeValue: Double { audition ?? liveDraft.value(for: activeControl) }
    private var tileWidth: CGFloat { max(44, (stripWidth - 12) / 5) }
    private var tileHeight: CGFloat {
        min(86, max(52, tileWidth * (secondaryPoint != nil ? 0.72 : 0.62)))
    }
    private var visibleStops: [Double] {
        let baseCenter = stripCenters[activeControl] ?? activeControl.resetValue
        let center: Double
        if scrubbingRange, let audition {
            center = audition
        } else {
            center = activeControl.alignCenter(baseCenter, for: currentValue)
        }
        return activeControl.stops(around: center)
    }

    var body: some View {
        VStack(spacing: 6) {
            primaryControlStrip
            activeControlBar
            previewStrip
            fineRuler
            fullRangeRail
        }
        .frame(width: stripWidth)
        .onChange(of: sweeping || adjustingRuler || scrubbingRange) { _, active in
            if !active { audition = nil }
        }
    }

    private var primaryControlStrip: some View {
        HStack(spacing: 4) {
            ForEach(primaryControls) { c in
                let selected = c == activeControl
                let val = selected ? activeValue : liveDraft.value(for: c)
                let changed = abs(liveDraft.value(for: c) - c.resetValue) > 1e-6
                Button {
                    if selected {
                        onOpenPrecision(c)
                    } else {
                        audition = nil
                        activeControl = c
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(c.shortTitle)
                            .font(.system(size: compact ? 10.5 : 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .white : Color.silver)
                        Text(c.format(val, compact: true))
                            .font(.system(size: compact ? 11 : 12, weight: selected || changed ? .semibold : .regular, design: .monospaced))
                            .foregroundStyle(selected ? Color.marker : (changed ? .white : Color.silver))
                    }
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .padding(.horizontal, 3)
                    .background(selected ? Color.white.opacity(0.09) : Color.white.opacity(0.03),
                                in: RoundedRectangle(cornerRadius: 7))
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(selected ? Color.marker : Color.rule.opacity(0.7))
                            .frame(height: selected ? 2 : 0.5)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-control-\(c.rawValue)")
                .accessibilityLabel(c.accessibilityText(for: val))
                .accessibilityHint(selected ? "Tap to enter a numeric value" : "Select \(c.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var activeControlBar: some View {
        let changed = abs(draft.value(for: activeControl) - activeControl.resetValue) > 1e-6
        let isAdvanced = ScanControl.toneAdvancedControls.contains(activeControl)
        let isRange = ScanControl.colorRangeControls.contains(activeControl)
        return HStack(spacing: 8) {
            Button { onOpenPrecision(activeControl) } label: {
                HStack(spacing: 6) {
                    if isAdvanced || isRange {
                        Text(isAdvanced ? "ADV" : "RNG")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(Color.silver, in: RoundedRectangle(cornerRadius: 3))
                    }
                    Text(activeControl.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(activeControl.format(activeValue))
                        .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.marker)
                    Image(systemName: "keyboard")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.silver.opacity(0.7))
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-active-numeric")
            .accessibilityLabel("Enter numeric \(activeControl.title), \(activeControl.format(activeValue))")

            Spacer()

            if let (loWord, hiWord) = activeControl.axisEndLabels, !changed {
                Text("\(loWord) ↔ \(hiWord)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.silver.opacity(0.8))
            }

            if changed {
                Button { onResetControl(activeControl) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Reset").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Color.silver)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-reset-\(activeControl.rawValue)")
                .accessibilityLabel("Reset \(activeControl.title)")
            }
        }
    }

    private func tileIndex(at p: CGPoint) -> Int? {
        guard p.x >= 0, p.x <= stripWidth, p.y >= -10, p.y <= tileHeight + 10 else { return nil }
        return min(4, max(0, Int(p.x * 5 / stripWidth)))
    }

    private var previewStrip: some View {
        let stops = visibleStops
        let port = Viewport(size: .zero, aspect: aspect)
        let subAspect = secondaryPoint != nil ? (tileWidth / 2) / max(1, tileHeight) : tileWidth / max(1, tileHeight)
        let primaryCrop = port.crop(point: primaryPoint, tileAspect: subAspect)
        let secondaryCrop = secondaryPoint.map { port.crop(point: $0, tileAspect: subAspect) }

        return HStack(spacing: 3) {
            ForEach(Array(stops.enumerated()), id: \.offset) { i, stop in
                let candidate = draft.with(stop, for: activeControl)
                let candidateEdit = editForScan(candidate)
                let selected = abs(activeValue - stop) < activeControl.fineStep * 0.6
                Group {
                    if let secondaryCrop {
                        HStack(spacing: 1) {
                            PrintView(frame: frame, edit: candidateEdit, crop: primaryCrop, secondary: true)
                                .frame(width: (tileWidth - 1) / 2, height: tileHeight)
                                .clipped()
                                .overlay(alignment: .topLeading) {
                                    Text("1").font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 3).padding(.vertical, 1)
                                        .background(.black.opacity(0.65)).foregroundStyle(.white)
                                }
                            PrintView(frame: frame, edit: candidateEdit, crop: secondaryCrop, secondary: true)
                                .frame(width: (tileWidth - 1) / 2, height: tileHeight)
                                .clipped()
                                .overlay(alignment: .topTrailing) {
                                    Text("2").font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 3).padding(.vertical, 1)
                                        .background(.black.opacity(0.65)).foregroundStyle(Color.marker)
                                }
                        }
                    } else {
                        PrintView(frame: frame, edit: candidateEdit, crop: primaryCrop, secondary: true)
                            .frame(width: tileWidth, height: tileHeight)
                            .clipped()
                    }
                }
                .id("scan-\(activeControl.rawValue)-\(stop)-\(secondaryPoint != nil)")
                .frame(width: tileWidth, height: tileHeight)
                .clipped()
                .overlay { if selected { ProofOutline() } }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("scan-proof-\(i)")
                .accessibilityLabel("\(activeControl.title) \(activeControl.format(stop))")
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { onCommit(stop, false) }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($sweeping) { _, state, _ in state = true }
            .onChanged { value in
                audition = tileIndex(at: value.location).map { stops[$0] }
            }
            .onEnded { value in
                if let idx = tileIndex(at: value.location) {
                    onCommit(stops[idx], false)
                } else {
                    audition = nil
                }
            })
    }

    private func chevronStep(_ direction: Double) -> some View {
        let next = activeControl.clamp(currentValue + direction * activeControl.stripStep)
        let enabled = abs(next - currentValue) > 1e-6
        return Button {
            onCommit(next, false)
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? Color.silver : Color.silver.opacity(0.28))
                .frame(width: min(40, tileWidth * 0.38), height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel((direction > 0 ? "Increase " : "Decrease ") + activeControl.title)
        .disabled(!enabled)
    }

    private var fineRuler: some View {
        let stops = visibleStops
        let left = tileWidth / 2
        let travel = max(20, stripWidth - left * 2)
        let ruler = Ruler(stops: stops)
        let hasMoreLeft = stops[0] > activeControl.low + 1e-6
        let hasMoreRight = stops[4] < activeControl.high - 1e-6
        let x = left + travel * ruler.position(of: activeValue)

        func valueAt(_ gesture: DragGesture.Value) -> Double {
            let fraction = min(1, max(0, (gesture.location.x - left) / travel))
            return activeControl.clamp(ruler.value(at: fraction))
        }

        return Canvas { ctx, _ in
            let minor = travel / 40
            if hasMoreLeft {
                for j in 1...2 {
                    let cx = left - CGFloat(j) * minor * 2
                    if cx > 24 {
                        ctx.fill(Path(CGRect(x: cx - 0.5, y: 8, width: 1, height: 5.5)),
                                 with: .color(.white.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            if hasMoreRight {
                for j in 1...2 {
                    let cx = left + travel + CGFloat(j) * minor * 2
                    if cx < stripWidth - 24 {
                        ctx.fill(Path(CGRect(x: cx - 0.5, y: 8, width: 1, height: 5.5)),
                                 with: .color(.white.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            for i in 0...40 {
                let pos = left + travel * CGFloat(i) / 40
                let major = i.isMultiple(of: 10)
                let endStop = (i == 0 && !hasMoreLeft) || (i == 40 && !hasMoreRight)
                let h: CGFloat = major ? 12 : (i.isMultiple(of: 5) ? 8.5 : 5)
                ctx.fill(Path(CGRect(x: pos - (endStop ? 1 : 0.5), y: 8, width: endStop ? 2 : 1, height: h)),
                         with: .color(.white.opacity(major ? 0.94 : 0.45)))
                if major {
                    let stop = stops[i / 10]
                    let selected = abs(stop - activeValue) < activeControl.fineStep * 0.6
                    let text = Text(activeControl.format(stop, compact: true))
                        .font(.system(size: compact ? 10.5 : 11.5, weight: selected ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(selected ? Color.white : .silver)
                    ctx.draw(text, at: CGPoint(x: pos, y: 31))
                }
            }
            FilmIdentity.drawIndex(in: &ctx, x: x)
        }
        .frame(height: 40)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($adjustingRuler) { _, state, _ in state = true }
            .onChanged { audition = valueAt($0) }
            .onEnded { onCommit(valueAt($0), false) })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("scan-ruler")
        .accessibilityLabel(activeControl.title + " ruler")
        .accessibilityValue(activeControl.format(activeValue))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? activeControl.fineStep : -activeControl.fineStep
            onCommit(activeControl.clamp(currentValue + delta), false)
        }
        .overlay(alignment: .leading) { chevronStep(-1) }
        .overlay(alignment: .trailing) { chevronStep(1) }
    }

    private var fullRangeRail: some View {
        let stops = visibleStops
        let span = max(1e-6, activeControl.high - activeControl.low)
        let leftLabel = activeControl.format(activeControl.low, compact: true)
        let rightLabel = activeControl.format(activeControl.high, compact: false)
        let inset = min(56, max(38, stripWidth * 0.12))
        let railWidth = max(40, stripWidth - 2 * inset)
        let pos: (Double) -> CGFloat = { v in
            inset + CGFloat(min(1, max(0, (v - activeControl.low) / span))) * railWidth
        }

        func valueAt(_ gesture: DragGesture.Value) -> Double {
            let frac = min(1, max(0, (gesture.location.x - inset) / railWidth))
            return activeControl.clamp(activeControl.low + frac * span)
        }

        return Canvas { ctx, size in
            let midY = size.height * 0.5
            let endColor = Color.white.opacity(scrubbingRange ? 0.86 : 0.54)
            let font = Font.system(size: compact ? 9.5 : 10.5, design: .monospaced)
            ctx.draw(Text(leftLabel).font(font).foregroundStyle(endColor),
                     at: CGPoint(x: inset - 6, y: midY), anchor: .trailing)
            ctx.draw(Text(rightLabel).font(font).foregroundStyle(endColor),
                     at: CGPoint(x: size.width - inset + 6, y: midY), anchor: .leading)

            ctx.fill(Path(CGRect(x: inset, y: midY - 0.5, width: railWidth, height: 1)),
                     with: .color(.white.opacity(scrubbingRange ? 0.30 : 0.18)))

            let steps = Int((span / activeControl.stripStep).rounded())
            if steps > 0 && steps <= 24 {
                for i in 0...steps {
                    let v = activeControl.low + Double(i) * activeControl.stripStep
                    let x = pos(v)
                    let isReset = abs(v - activeControl.resetValue) < 1e-6
                    let tickH: CGFloat = isReset ? 9 : 4.5
                    ctx.fill(Path(CGRect(x: x - 0.5, y: midY - tickH / 2, width: 1, height: tickH)),
                             with: .color(.white.opacity(isReset ? 0.55 : 0.22)))
                }
            }

            let x0 = pos(stops[0]), x1 = pos(stops[4])
            let rect = CGRect(x: x0, y: midY - 6, width: max(8, x1 - x0), height: 12)
            ctx.fill(Path(rect), with: .color(.white.opacity(scrubbingRange ? 0.18 : 0.11)))
            ctx.stroke(Path(rect), with: .color(.white.opacity(scrubbingRange ? 0.80 : 0.50)), lineWidth: 1)

            let mx = pos(activeValue)
            ctx.fill(Path(CGRect(x: mx - 1.5, y: midY - 7, width: 3, height: 14)),
                     with: .color(.marker))
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($scrubbingRange) { _, state, _ in state = true }
            .onChanged { audition = valueAt($0) }
            .onEnded { onCommit(valueAt($0), true) })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("scan-full-range")
        .accessibilityLabel(activeControl.title + " full range")
        .accessibilityValue(activeControl.format(activeValue))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? activeControl.stripStep : -activeControl.stripStep
            onCommit(activeControl.clamp(currentValue + delta), true)
        }
    }
}

// MARK: - Numeric Entry Precision Popover

private struct ScanPrecisionPopover: View {
    let control: ScanControl
    let committed: Double
    let onPreview: (Double?) -> Void
    let onCommit: (Double) -> Void
    let onReset: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entry = ""
    @State private var edited = false

    private var numeric: Double? {
        guard let n = Double(entry.replacingOccurrences(of: ",", with: ".")), n.isFinite else { return nil }
        if !edited { return committed }
        guard n >= control.low - 1e-9, n <= control.high + 1e-9 else { return nil }
        return control.clamp(n)
    }

    private var quickStops: [Double] {
        if control.resetValue <= control.low + 1e-6 || control.resetValue >= control.high - 1e-6 {
            return (0...4).map { i in
                control.clamp(control.low + (control.high - control.low) * Double(i) / 4.0)
            }
        }
        let midLow = control.clamp((control.low + control.resetValue) * 0.5)
        let midHigh = control.clamp((control.resetValue + control.high) * 0.5)
        return [control.low, midLow, control.resetValue, midHigh, control.high]
    }

    var body: some View {
        ToolPanel(width: 360) {
            VStack(spacing: 12) {
                HStack {
                    PanelHeading(title: control.title,
                                 caption: control.unit.isEmpty ? "Post-development \(control.group.lowercased())"
                                                               : "Post-development (\(control.unit))")
                    Button("Apply") { apply() }
                        .font(.body.weight(.semibold)).foregroundStyle(Color.marker)
                        .frame(minWidth: 56, minHeight: 44)
                        .disabled(numeric == nil)
                }
                HStack {
                    stepButton(-1)
                    TextField("Value", text: Binding(get: { entry }, set: { edited = true; entry = $0 }))
                        .font(.system(size: 32, weight: .medium, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done).onSubmit { apply() }
                    stepButton(1)
                }.padding(.vertical, 4)
                HStack(spacing: 0) {
                    ForEach(Array(quickStops.enumerated()), id: \.offset) { _, stop in
                        PanelOption(title: control.format(stop, compact: true),
                                    selected: numeric.map { abs($0 - stop) < control.fineStep * 0.5 } == true) {
                            set(stop)
                        }
                    }
                }
                if numeric == nil {
                    Text("Enter a value from \(control.format(control.low)) to \(control.format(control.high)).")
                        .font(.footnote).foregroundStyle(Color.marker)
                }
                HStack {
                    Button("Reset") {
                        onReset()
                        dismiss()
                    }
                    .foregroundStyle(Color.marker)
                    .frame(minHeight: 44)
                    .disabled(abs(committed - control.resetValue) < 1e-6)
                    Spacer()
                    Text("Step  \(control.format(control.fineStep, compact: true))")
                        .monospacedDigit().foregroundStyle(Color.silver)
                }.font(.system(size: 14))
            }.padding(20)
        }
        .onAppear { entry = formatPlain(committed) }
        .onChange(of: numeric) { _, next in
            if let next, abs(next - committed) > 1e-6 { onPreview(next) } else { onPreview(nil) }
        }
        .onDisappear { onPreview(nil) }
    }

    private func formatPlain(_ v: Double) -> String {
        let val = abs(v) < 1e-9 ? 0.0 : v
        if control.fineStep >= 1.0 { return String(format: "%.0f", val) }
        if control.fineStep >= 0.1 { return String(format: "%.1f", val) }
        if control.fineStep >= 0.01 { return String(format: "%.2f", val) }
        return String(format: "%.3f", val)
    }

    private func set(_ v: Double) {
        edited = true
        entry = formatPlain(control.clamp(v))
    }

    private func apply() {
        guard let numeric else { return }
        onCommit(numeric)
        dismiss()
    }

    private func stepButton(_ direction: Double) -> some View {
        Button {
            set((numeric ?? committed) + direction * control.fineStep)
        } label: {
            Image(systemName: direction > 0 ? "plus" : "minus")
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
        }
        .accessibilityLabel(direction > 0 ? "Increase \(control.title)" : "Decrease \(control.title)")
    }
}

// MARK: - Scan Preview Canvas (with Clipping, Tonal Mask & Neutral Sampler Overlays)

private struct ScanCanvas: View {
    let frame: Frame
    let aspect: CGFloat
    let printSize: CGSize
    let adjustedEdit: Edit
    let unadjustedEdit: Edit
    let lightboxEdit: Edit
    let comparison: ScanComparisonMode
    let bypassing: Bool
    let showingClipping: Bool
    let tonalMaskZone: String?
    let tonalMaskFinish: ScanFinish
    let samplingNeutral: Bool
    let neutralSample: ScanNeutralSample?
    let adjusting: Bool
    let tileAspect: CGFloat
    let surround: ScanSurround
    let showDetailResolutionBadge: Bool
    let loupeEnabled: Bool
    let loupePower: CGFloat
    @Binding var zoom: Zoom
    @Binding var primaryPoint: CGPoint
    @Binding var secondaryPoint: CGPoint?
    @Binding var placingSecondary: Bool
    @Binding var loupePoint: CGPoint
    @Binding var wipeSplit: CGFloat
    @Binding var canvasSize: CGSize
    let onSampleNeutral: (CGPoint) -> Void
    let onCancelSampling: () -> Void
    let onClearTonalMask: () -> Void

    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var pan: CGSize = .zero
    @State private var draggingSecondary = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeResolution: Resolution {
        if adjusting { return .interactive }
        return (zoom.showingPixels || zoom.factor > 1) ? .native : .proof
    }

    private var activeTonalMask: String? {
        (!showingClipping && !bypassing) ? tonalMaskZone : nil
    }

    private var loupeEdit: Edit {
        if bypassing || comparison == .original { return unadjustedEdit }
        if comparison == .lightbox { return lightboxEdit }
        return adjustedEdit
    }

    var body: some View {
        GeometryReader { proxy in
            let port = Viewport(size: proxy.size, aspect: aspect)
            let current = zoom.pinched(pinch, in: port)
            let offset = CGSize(width: current.offset.width + pan.width, height: current.offset.height + pan.height)
            let rect = port.area(current.factor, offset: offset)
            let visible = rect.intersection(CGRect(origin: .zero, size: proxy.size))
            let region = visible.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : visible.scanRelative(to: rect)
            let primaryCrop = port.crop(point: primaryPoint, tileAspect: tileAspect)
            let secondaryCrop = secondaryPoint.map { port.crop(point: $0, tileAspect: tileAspect) }
            let moving = pinch != nil || pan != .zero || adjusting

            ZStack {
                if !visible.isEmpty {
                    switch comparison {
                    case .adjusted:
                        PrintView(frame: frame, edit: adjustedEdit, crop: region, destRect: rect,
                                  resolution: activeResolution, pane: .main, moving: moving,
                                  clippingOverlay: showingClipping,
                                  tonalMaskZone: activeTonalMask,
                                  tonalMaskFinish: tonalMaskFinish)
                    case .original:
                        PrintView(frame: frame, edit: unadjustedEdit, crop: region, destRect: rect,
                                  resolution: activeResolution, pane: .main, moving: moving,
                                  clippingOverlay: showingClipping)
                    case .lightbox:
                        PrintView(frame: frame, edit: lightboxEdit, crop: region, destRect: rect,
                                  resolution: activeResolution, pane: .main, moving: moving,
                                  clippingOverlay: showingClipping)
                    case .wipe:
                        ZStack(alignment: .leading) {
                            PrintView(frame: frame, edit: adjustedEdit, crop: region, destRect: rect,
                                      resolution: activeResolution, pane: .main, moving: moving,
                                      clippingOverlay: showingClipping,
                                      tonalMaskZone: activeTonalMask,
                                      tonalMaskFinish: tonalMaskFinish)
                            PrintView(frame: frame, edit: unadjustedEdit, crop: region, destRect: rect,
                                      resolution: activeResolution, pane: .detail, moving: moving,
                                      clippingOverlay: showingClipping)
                                .mask(alignment: .leading) {
                                    Rectangle().frame(width: visible.minX + visible.width * wipeSplit)
                                }
                        }
                    }

                    // Subtle edge frame over Mid-gray / Light neutral viewing surrounds
                    if surround != .dark {
                        Rectangle()
                            .strokeBorder(Color.black.opacity(surround == .light ? 0.22 : 0.14), lineWidth: 0.75)
                            .frame(width: visible.width, height: visible.height)
                            .position(x: visible.midX, y: visible.midY)
                            .allowsHitTesting(false)
                    }

                    // Primary, secondary detail brackets & neutral sampler box
                    ZStack(alignment: .topLeading) {
                        Brackets(crop: primaryCrop.scanRelative(to: region))
                        if let secondaryCrop {
                            SecondaryBrackets(crop: secondaryCrop.scanRelative(to: region))
                        }
                        if let sample = neutralSample, sample.box.width > 0 && sample.box.height > 0 {
                            let boxRel = sample.box.scanRelative(to: region)
                            let color: Color = sample.ok
                                ? (sample.limited ? Color.orange : Color.green)
                                : Color.red
                            Rectangle()
                                .stroke(color, style: StrokeStyle(lineWidth: 2.0, dash: sample.ok ? [] : [4, 3]))
                                .background(color.opacity(0.14))
                                .frame(width: max(12, visible.width * boxRel.width),
                                       height: max(12, visible.height * boxRel.height))
                                .position(x: visible.width * boxRel.midX, y: visible.height * boxRel.midY)
                        }
                    }
                    .frame(width: visible.width, height: visible.height)
                    .clipped()
                    .position(x: visible.midX, y: visible.midY)
                    .allowsHitTesting(false)

                    if comparison == .wipe {
                        let dividerX = visible.minX + visible.width * wipeSplit
                        ZStack {
                            Rectangle().fill(.white).frame(width: 1.5, height: visible.height)
                                .position(x: dividerX, y: visible.midY)
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 44, height: 44)
                                .background(.black.opacity(0.76), in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 1.3))
                                .position(x: dividerX, y: visible.midY)
                                .contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                                    wipeSplit = min(1, max(0, (g.location.x - visible.minX) / max(1, visible.width)))
                                })
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Scan comparison divider")
                                .accessibilityValue("\(Int(wipeSplit * 100)) percent")
                                .accessibilityAdjustableAction { dir in
                                    wipeSplit = min(1, max(0, wipeSplit + (dir == .increment ? 0.05 : -0.05)))
                                }
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    statusBadge
                    if showDetailResolutionBadge {
                        pill(zoom.showingPixels ? "Native 1:1" : "Preview", accent: zoom.showingPixels)
                            .accessibilityIdentifier("scan-canvas-resolution-badge")
                    }
                    if showingClipping {
                        clippingLegendPill
                    } else if let mask = activeTonalMask {
                        tonalMaskLegendPill(mask)
                    }
                    if samplingNeutral {
                        eyedropperPill
                    }
                }
                .padding(12)
            }
            .gesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { gesture in zoom = zoom.pinched(gesture, in: port) })
            .simultaneousGesture(DragGesture(minimumDistance: 3)
                .updating($pan) { value, state, _ in
                    if zoom.factor > 1 && pinch == nil { state = value.translation }
                }
                .onChanged { value in
                    guard !samplingNeutral, pinch == nil, zoom.factor <= 1, rect.contains(value.startLocation) else { return }
                    let p = normalized(value.location, rect)
                    if !draggingSecondary, let sCrop = secondaryCrop,
                       sCrop.insetBy(dx: -18 / max(1, rect.width), dy: -18 / max(1, rect.height))
                            .contains(normalized(value.startLocation, rect)) {
                        draggingSecondary = true
                    }
                    if draggingSecondary || placingSecondary {
                        secondaryPoint = p
                    } else {
                        primaryPoint = p
                    }
                }
                .onEnded { value in
                    defer {
                        draggingSecondary = false
                        placingSecondary = false
                    }
                    if pinch == nil && zoom.factor > 1 {
                        zoom.offset.width += value.translation.width
                        zoom.offset.height += value.translation.height
                        zoom.settle(in: port)
                    }
                })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                guard !samplingNeutral, rect.contains(tap.location) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    zoom.center(normalized(tap.location, rect), in: port, factor: zoom.factor != 1 ? 1 : 2)
                }
            })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard rect.contains(tap.location) else { return }
                let p = normalized(tap.location, rect)
                if samplingNeutral {
                    onSampleNeutral(p)
                } else if placingSecondary {
                    secondaryPoint = p
                    placingSecondary = false
                } else {
                    primaryPoint = p
                }
            })
            .onChange(of: proxy.size, initial: true) { _, next in
                canvasSize = next
                if zoom.showingPixels {
                    let nextPort = Viewport(size: next, aspect: aspect)
                    zoom.actual(primaryPoint, port: nextPort, pixels: printSize.width, scale: displayScale)
                } else {
                    zoom.settle(in: Viewport(size: next, aspect: aspect))
                }
            }
            .overlay {
                if loupeEnabled && !visible.isEmpty {
                    ScanNativeLoupe(
                        frame: frame,
                        edit: loupeEdit,
                        printSize: printSize,
                        photoRect: rect,
                        canvasBounds: proxy.size,
                        power: loupePower,
                        adjusting: moving,
                        showingClipping: showingClipping,
                        tonalMaskZone: activeTonalMask,
                        tonalMaskFinish: tonalMaskFinish,
                        loupePoint: $loupePoint
                    )
                }
            }
        }
    }

    @ViewBuilder private var statusBadge: some View {
        if bypassing {
            pill("Bypass · Original", accent: true)
        } else if comparison == .original {
            pill("Original", accent: false)
        } else if comparison == .lightbox {
            pill("Lightbox", accent: false)
        } else if comparison == .wipe {
            HStack(spacing: 8) {
                pill("Original", accent: false)
                pill("Adjusted", accent: true)
            }
        }
    }

    private var eyedropperPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "eyedropper")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.marker)
            Text("Tap neutral surface")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
            Button("Cancel") { onCancelSampling() }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.marker)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.80), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.marker, lineWidth: 0.9))
    }

    private func tonalMaskLegendPill(_ zone: String) -> some View {
        HStack(spacing: 8) {
            Text("Mask · \(zone.capitalized)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
            if zone == "all" || zone == "shadows" {
                HStack(spacing: 3) {
                    Circle().fill(Color(red: 0.25, green: 0.56, blue: 0.98)).frame(width: 6.5, height: 6.5)
                    Text("Sh").font(.system(size: 10.5)).foregroundStyle(.white)
                }
            }
            if zone == "all" || zone == "midtones" {
                HStack(spacing: 3) {
                    Circle().fill(Color(red: 0.24, green: 0.80, blue: 0.48)).frame(width: 6.5, height: 6.5)
                    Text("Mid").font(.system(size: 10.5)).foregroundStyle(.white)
                }
            }
            if zone == "all" || zone == "highlights" {
                HStack(spacing: 3) {
                    Circle().fill(Color(red: 0.98, green: 0.65, blue: 0.20)).frame(width: 6.5, height: 6.5)
                    Text("Hi").font(.system(size: 10.5)).foregroundStyle(.white)
                }
            }
            Button("Hide") { onClearTonalMask() }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.marker)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.76), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.marker.opacity(0.6), lineWidth: 0.75))
    }

    private var clippingLegendPill: some View {
        HStack(spacing: 8) {
            Text("Clipping")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
            HStack(spacing: 4) {
                Circle().fill(Color(red: 0.32, green: 0.56, blue: 1.0)).frame(width: 7, height: 7)
                Text("Shadow").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
            }
            HStack(spacing: 4) {
                Circle().fill(Color(red: 1.0, green: 0.44, blue: 0.38)).frame(width: 7, height: 7)
                Text("Highlight").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.76), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.marker.opacity(0.6), lineWidth: 0.75))
    }

    private func pill(_ title: String, accent: Bool) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(accent ? Color.marker : .white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.68), in: Capsule())
            .overlay(Capsule().strokeBorder(accent ? Color.marker.opacity(0.6) : Color.white.opacity(0.22), lineWidth: 0.75))
    }

    private func normalized(_ p: CGPoint, _ rect: CGRect) -> CGPoint {
        CGPoint(x: min(1, max(0, (p.x - rect.minX) / max(1, rect.width))),
                y: min(1, max(0, (p.y - rect.minY) / max(1, rect.height))))
    }
}

private struct ScanOutputTileImage: View {
    let image: CGImage
    let linkedDetail: Bool
    let point: CGPoint
    let clippingOverlay: Bool
    @State private var clippedCache: (CGImage, CGImage)?

    private var displayed: CGImage {
        if clippingOverlay, let cached = clippedCache, cached.0 === image {
            return cached.1
        }
        return image
    }

    var body: some View {
        let shown = displayed
        Group {
            if linkedDetail {
                Canvas { ctx, size in
                    let tileAspect = size.width / max(1, size.height)
                    let imgAspect = CGFloat(shown.width) / max(1, CGFloat(shown.height))
                    let crop = Viewport(size: size, aspect: imgAspect).crop(point: point, tileAspect: tileAspect)
                    let w = size.width / max(1e-5, crop.width)
                    let h = size.height / max(1e-5, crop.height)
                    let rect = CGRect(x: -crop.minX * w, y: -crop.minY * h, width: w, height: h)
                    ctx.draw(Image(decorative: shown, scale: 1), in: rect)
                }
                .clipped()
            } else {
                Image(decorative: shown, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
        }
        .onChange(of: clippingOverlay, initial: true) { _, on in
            refreshClipping(on)
        }
        .onChange(of: ObjectIdentifier(image)) { _, _ in
            refreshClipping(clippingOverlay)
        }
    }

    private func refreshClipping(_ on: Bool) {
        guard on else {
            clippedCache = nil
            return
        }
        if clippedCache?.0 === image { return }
        if let overlaid = ScanClippingOverlay.apply(to: image) {
            clippedCache = (image, overlaid)
        }
    }
}

private struct SecondaryBrackets: View {
    let crop: CGRect
    var body: some View {
        Canvas { context, size in
            let rect = crop.applying(.init(scaleX: size.width, y: size.height)).insetBy(dx: 1, dy: 1)
            let arm = min(12, min(rect.width, rect.height) / 4)
            var corners = Path()
            for x in [rect.minX, rect.maxX] {
                for y in [rect.minY, rect.maxY] {
                    corners.move(to: CGPoint(x: x, y: y + (y == rect.minY ? arm : -arm)))
                    corners.addLine(to: CGPoint(x: x, y: y))
                    corners.addLine(to: CGPoint(x: x + (x == rect.minX ? arm : -arm), y: y))
                }
            }
            context.stroke(corners, with: .color(.black.opacity(0.55)), lineWidth: 3)
            context.stroke(corners, with: .color(Color.marker), lineWidth: 1.8)
        }.accessibilityHidden(true)
    }
}

// MARK: - Milestone 5: Movable Native Detail Loupe

private struct LoupeNativeRequest: Equatable {
    let key: PrintKey
    let x: Int
    let y: Int
    let w: Int
    let h: Int
    let region: CGRect

    init(key: PrintKey, region: CGRect) {
        self.key = key
        self.region = region
        self.x = Int((region.minX * 4096).rounded())
        self.y = Int((region.minY * 4096).rounded())
        self.w = Int((region.width * 4096).rounded())
        self.h = Int((region.height * 4096).rounded())
    }
}

private struct ScanNativeLoupe: View {
    let frame: Frame
    let edit: Edit
    let printSize: CGSize
    let photoRect: CGRect
    let canvasBounds: CGSize
    let power: CGFloat
    let adjusting: Bool
    let showingClipping: Bool
    let tonalMaskZone: String?
    let tonalMaskFinish: ScanFinish
    @Binding var loupePoint: CGPoint

    @Environment(\.displayScale) private var displayScale
    @State private var dragStart: CGPoint?
    @State private var previewImage: CGImage?
    @State private var nativeTile: (LoupeNativeRequest, CGRect, CGImage)?
    @State private var loadingNative = false

    private var diameter: CGFloat {
        min(196, max(136, min(canvasBounds.width, canvasBounds.height) * 0.34))
    }

    private var proofKey: PrintKey {
        PrintKey(frame, edit, adjusting ? .interactive : .proof)
    }

    private var nativeKey: PrintKey {
        PrintKey(frame, edit, .native)
    }

    private var cropRegion: CGRect {
        let reqPx = (diameter * displayScale) / max(0.5, power)
        let cw = min(1.0, max(1e-4, reqPx / max(1.0, printSize.width)))
        let ch = min(1.0, max(1e-4, reqPx / max(1.0, printSize.height)))
        let cx = max(0.0, min(1.0 - cw, loupePoint.x - cw * 0.5))
        let cy = max(0.0, min(1.0 - ch, loupePoint.y - ch * 0.5))
        return CGRect(x: cx, y: cy, width: cw, height: ch)
    }

    private var activeNativeTile: (CGRect, CGImage)? {
        guard !adjusting, dragStart == nil, let tile = nativeTile,
              tile.0.key == nativeKey,
              tile.1.insetBy(dx: -1e-4, dy: -1e-4).contains(cropRegion) else {
            return nil
        }
        return (tile.1, tile.2)
    }

    private var pendingNativeRequest: LoupeNativeRequest? {
        guard !adjusting, dragStart == nil else { return nil }
        let req = LoupeNativeRequest(key: nativeKey, region: cropRegion)
        if let tile = nativeTile, tile.0 == req { return nil }
        return req
    }

    private func decorated(_ image: CGImage) -> CGImage {
        if showingClipping {
            return ScanClippingOverlay.apply(to: image) ?? image
        }
        if let zone = tonalMaskZone {
            return ScanTonalMaskOverlay.apply(to: image, finish: tonalMaskFinish, zone: zone) ?? image
        }
        return image
    }

    var body: some View {
        let d = diameter
        let region = cropRegion
        let targetX = photoRect.minX + loupePoint.x * photoRect.width
        let targetY = photoRect.minY + loupePoint.y * photoRect.height
        let half = d * 0.5 + 8
        let posX = min(max(targetX, half), max(half, canvasBounds.width - half))
        let posY = min(max(targetY, half), max(half, canvasBounds.height - half))
        let isDragging = dragStart != nil
        let hiTile = activeNativeTile
        let isNativeReady = hiTile != nil && !loadingNative
        let badgeLabel = isNativeReady ? (power > 1.5 ? "Native 2×" : "Native 1:1") : "Preview"

        ZStack {
            // Subtle target dot when the loupe window is clamped near a frame edge
            if hypot(posX - targetX, posY - targetY) > 10 {
                Circle()
                    .strokeBorder(Color.marker, lineWidth: 1.5)
                    .background(Circle().fill(Color.black.opacity(0.45)))
                    .frame(width: 12, height: 12)
                    .position(x: targetX, y: targetY)
                    .allowsHitTesting(false)
            }

            ZStack {
                Color.black
                Canvas { ctx, size in
                    if let (covered, tileImg) = hiTile {
                        let shown = decorated(tileImg)
                        let relX = (region.minX - covered.minX) / max(1e-6, covered.width)
                        let relY = (region.minY - covered.minY) / max(1e-6, covered.height)
                        let relW = region.width / max(1e-6, covered.width)
                        let relH = region.height / max(1e-6, covered.height)
                        let drawW = size.width / max(1e-6, relW)
                        let drawH = size.height / max(1e-6, relH)
                        let dest = CGRect(x: -relX * drawW, y: -relY * drawH, width: drawW, height: drawH)
                        ctx.draw(Image(decorative: shown, scale: 1), in: dest)
                    } else if let previewImage {
                        let shown = decorated(previewImage)
                        let drawW = size.width / max(1e-6, region.width)
                        let drawH = size.height / max(1e-6, region.height)
                        let dest = CGRect(x: -region.minX * drawW, y: -region.minY * drawH, width: drawW, height: drawH)
                        ctx.draw(Image(decorative: shown, scale: 1), in: dest)
                    }
                }
                .clipped()

                // Fine center reticle
                Canvas { ctx, size in
                    let cx = size.width * 0.5, cy = size.height * 0.5
                    var cross = Path()
                    cross.move(to: CGPoint(x: cx - 8, y: cy)); cross.addLine(to: CGPoint(x: cx - 2.5, y: cy))
                    cross.move(to: CGPoint(x: cx + 2.5, y: cy)); cross.addLine(to: CGPoint(x: cx + 8, y: cy))
                    cross.move(to: CGPoint(x: cx, y: cy - 8)); cross.addLine(to: CGPoint(x: cx, y: cy - 2.5))
                    cross.move(to: CGPoint(x: cx, y: cy + 2.5)); cross.addLine(to: CGPoint(x: cx, y: cy + 8))
                    ctx.stroke(cross, with: .color(.black.opacity(0.55)), lineWidth: 2.2)
                    ctx.stroke(cross, with: .color(.white.opacity(0.85)), lineWidth: 1.0)
                }
                .allowsHitTesting(false)
            }
            .frame(width: d, height: d)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(alignment: .bottom) {
                HStack(spacing: 4) {
                    if !isNativeReady {
                        Circle().fill(Color.orange).frame(width: 5, height: 5)
                    } else {
                        Circle().fill(Color.marker).frame(width: 5, height: 5)
                    }
                    Text(badgeLabel)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isNativeReady ? Color.marker : .white)
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.black.opacity(0.76), in: Capsule())
                .padding(.bottom, 7)
                .accessibilityIdentifier("scan-loupe-badge")
            }
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isDragging ? Color.marker : Color.white.opacity(0.82), lineWidth: isDragging ? 2.2 : 1.4))
            .shadow(color: .black.opacity(0.55), radius: 10, x: 0, y: 4)
            .position(x: posX, y: posY)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStart == nil { dragStart = loupePoint }
                        guard let start = dragStart else { return }
                        let nx = start.x + value.translation.width / max(1, photoRect.width)
                        let ny = start.y + value.translation.height / max(1, photoRect.height)
                        loupePoint = CGPoint(x: min(0.98, max(0.02, nx)),
                                             y: min(0.98, max(0.02, ny)))
                    }
                    .onEnded { _ in
                        dragStart = nil
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("scan-native-loupe")
            .accessibilityLabel("Movable Native Loupe, \(badgeLabel)")
            .accessibilityValue(String(format: "X %.0f percent, Y %.0f percent", loupePoint.x * 100, loupePoint.y * 100))
            .accessibilityHint("Drag to inspect native detail anywhere on the photograph")
        }
        .frame(width: canvasBounds.width, height: canvasBounds.height)
        .task(id: proofKey, priority: .userInitiated) {
            let res: Resolution = adjusting ? .interactive : .proof
            if let hit = await Darkroom.shared.cachedProof(frame, edit, resolution: res) {
                previewImage = hit
                return
            }
            if let img = try? await Darkroom.shared.develop(frame, edit, resolution: res), !Task.isCancelled {
                previewImage = img
            }
        }
        .task(id: pendingNativeRequest, priority: .userInitiated) {
            guard let req = pendingNativeRequest else {
                loadingNative = false
                return
            }
            loadingNative = true
            do {
                try await Task.sleep(for: .milliseconds(90))
                try Task.checkCancellation()
                let token = pad_zoom_begin(PrintView.Pane.detail.rawValue)
                let (covered, tile) = try await withTaskCancellationHandler {
                    try await Darkroom.shared.developRegion(frame, edit, visible: req.region, cancelToken: token)
                } onCancel: {
                    pad_zoom_cancel_token(token)
                }
                try Task.checkCancellation()
                nativeTile = (req, covered, tile)
                loadingNative = false
            } catch {
                if !Task.isCancelled { loadingNative = false }
            }
        }
    }
}
