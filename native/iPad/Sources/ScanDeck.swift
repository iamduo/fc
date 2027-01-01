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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.opticalLightTable) private var lightTable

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

    // Synchronized comparison of all negative outputs.
    private enum Display: Equatable {
        case single(ScanComparisonMode), outputs, pinned
    }
    @State private var display: Display
    @State private var showingGuide = false
    private var showingOutputs: Bool { display == .outputs }
    private var comparison: ScanComparisonMode {
        if case let .single(mode) = display { return mode }
        return .adjusted
    }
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
    @State private var wipeSplit: CGFloat = 0.5
    @State private var zoom = Zoom()
    @State private var primaryPoint: CGPoint
    @State private var secondaryPoint: CGPoint?
    @State private var placingSecondary = false
    @State private var deckCollapsed = false
    @State private var precisionControl: ScanControl?
    @State private var showNavigationGuard = false
    @State private var accessibleBypass = false
    @GestureState private var holdingBypass = false

    init(session: Session, presetStore: PresetStore = .shared, compareOutputs: Bool = false) {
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
        // Comparison starts with the saved finishes, including an untouched output.
        let isFreshUntouched = !compareOutputs && start.isIdentity && base.scans[base.scanStorageKey] == nil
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
            savedMap[startOut] = start.isIdentity ? nil : start
        }
        self.entryEdit = entry
        self.baseEdit = base
        self.initialDraft = start
        self.isNegative = neg
        self.nativeOutput = nativeOut
        self.entryOutput = startOut
        self.entryPerOutput = savedMap
        if neg { savedMap[startOut] = workingStart.isIdentity ? nil : workingStart }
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
        if neg && compareOutputs {
            _display = State(initialValue: .outputs)
            _outputCompareMode = State(initialValue: .saved)
        } else {
            _display = State(initialValue: session.pinnedProof == nil ? .single(.adjusted) : .pinned)
        }
        _primaryPoint = State(initialValue: session.point)
        _loupePoint = State(initialValue: session.point)
    }

    private var bypassing: Bool { holdingBypass || accessibleBypass }
    private var showingClipping: Bool { holdingClipping || accessibleClipping }
    private var isDirty: Bool {
        draft != initialDraft || draftOutput != entryOutput || draftPerOutput != entryPerOutput
    }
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

    static func scanSnapshot(_ edit: Edit, outputDrafts: [String: ScanFinish]) -> Edit {
        var copy = edit
        copy.storeScan(edit.activeScan, outputDrafts: outputDrafts)
        return copy
    }

    private func outputsCandidateEdit() -> Edit {
        Self.scanSnapshot(editFor(scan: liveDraft), outputDrafts: draftPerOutput)
    }

    private var proofEdit: Edit {
        // A proof records committed stops, even if a preview is still being auditioned.
        Self.scanSnapshot(editFor(scan: draft), outputDrafts: draftPerOutput)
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
            edit: adjustedEdit,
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
        deckCollapsed = false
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

    static func resolveFadeGlow(from entry: ScanFinish, onto current: ScanFinish,
                                fade: Double, glow: Double) -> ScanFinish {
        // Only the linked tone values use the original baseline. Keep intervening edits.
        var base = current
        base.blacks = entry.blacks
        base.black_clip = entry.black_clip
        base.shadow_rolloff = entry.shadow_rolloff
        base.whites = entry.whites
        base.highlights = entry.highlights
        base.highlight_rolloff = entry.highlight_rolloff
        return ScanFinish.resolvingFadeGlow(from: base, fade: fade, glow: glow)
    }

    private func previewFadeGlow(fade: Double, glow: Double) {
        let f = max(-100.0, min(100.0, fade.rounded()))
        let g = max(-100.0, min(100.0, glow.rounded()))
        let base = fadeGlowEntry ?? draft
        if fadeGlowEntry == nil { fadeGlowEntry = base }
        fadeValue = f
        glowValue = g
        macroAudition = Self.resolveFadeGlow(from: base, onto: draft, fade: f, glow: g)
    }

    private func commitFadeGlow() {
        guard let base = fadeGlowEntry else {
            macroAudition = nil
            return
        }
        let resolved = Self.resolveFadeGlow(from: base, onto: draft, fade: fadeValue, glow: glowValue)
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
        commit(Self.resolveFadeGlow(from: base, onto: draft, fade: 0, glow: 0),
               recenter: false, source: .fadeGlow)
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
                               outputDrafts: isNegative ? draftPerOutput : nil,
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
        let p = OpticalPalette(lightTable: lightTable)
        let base = AnyView(
            GeometryReader { geo in
                let sideInspector = geo.size.width > geo.size.height && geo.size.width >= 900
                let inspectorWidth = min(400, max(356, geo.size.width * 0.32))
                let compact = geo.size.width < 760
                VStack(spacing: 0) {
                    topBar(compact: compact, shortenTools: geo.size.width < 940)
                    OpticalHairline()
                    if sideInspector {
                        HStack(spacing: 0) {
                            canvasStage(width: geo.size.width - inspectorWidth - 1, collapsed: false)
                            OpticalHairline(vertical: true)
                            inspectorPanel(portrait: false, compact: false)
                                .frame(width: inspectorWidth)
                        }
                    } else {
                        canvasStage(width: geo.size.width, collapsed: deckCollapsed)
                        OpticalHairline()
                        inspectorPanel(portrait: true, compact: compact)
                            .frame(height: deckCollapsed ? 54 : min(410, geo.size.height * 0.35))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .buttonStyle(.plain)
            .foregroundStyle(p.ink)
            .background(p.bg)
            .preferredColorScheme(lightTable ? .light : .dark)
            .tint(p.coral)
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
                    // When Scopes are active, scanScopes already computes clipping stats on the same buffer.
                    guard !scopesTaskKey.enabled else { return }
                    if isAdjusting {
                        try? await Task.sleep(for: .milliseconds(45))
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
                        try? await Task.sleep(for: .milliseconds(45))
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
                        clippingStats = data.clipping
                    }
                }
        )
        return withTasks
            .confirmationDialog("Unsaved Finish changes", isPresented: $showNavigationGuard, titleVisibility: .visible) {
            Button("Apply") { applyAndDismiss() }
            Button("Discard", role: .destructive) { dismiss() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(draftOutput != entryOutput
                 ? "Apply the \(outputTitle) output and Finish adjustments, or discard your draft?"
                 : "Apply these digital adjustments to \(outputTitle), or discard your draft?")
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
            .environment(\.opticalLightTable, lightTable)
        }
        .sheet(isPresented: $showingGuide) {
            ScanGuide()
                .environment(\.opticalLightTable, lightTable)
        }
        .onChange(of: session.pinnedProof?.id) { _, id in
            if id != nil { selectDisplay(.pinned) }
            else if display == .pinned { selectDisplay(.single(.adjusted)) }
        }
        .onChange(of: samplingNeutral || tonalMaskZone != nil) { _, active in
            if active { display = .single(.adjusted) }
        }
        .onChange(of: loupeEnabled) { _, enabled in
            if enabled && (showingOutputs || display == .pinned) { display = .single(.adjusted) }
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
            .environment(\.opticalLightTable, lightTable)
        }
        .sheet(isPresented: $showingProofs) {
            ProofsHistorySheet(
                session: session,
                otherSessions: (library?.sessions ?? []).filter { $0.id != session.id },
                draftEdit: proofEdit,
                draftDecision: frozenDecision ?? session.stock.decision,
                onRestored: { dismiss() }
            )
            .environment(\.opticalLightTable, lightTable)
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

    // MARK: - Top bar

    private var outputLabel: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Finish").font(.system(size: 16.5, weight: .semibold)).foregroundStyle(p.ink)
                Text(session.filmName).font(.system(size: 14.5, weight: .medium)).foregroundStyle(p.inkSecondary)
            }
            HStack(spacing: 5) {
                Text(outputTitle).font(.system(size: 12.5, weight: .medium, design: .monospaced))
                if isNegative { Image(systemName: "chevron.up.chevron.down").font(.caption2) }
                if !draft.isIdentity { Text("MODIFIED").font(.system(size: 9.5, weight: .semibold, design: .monospaced)) }
            }
            .foregroundStyle(draft.isIdentity && draftOutput == entryOutput ? p.inkSecondary : p.coral)
        }
        .lineLimit(1)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func topBar(compact: Bool, shortenTools: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return HStack(spacing: compact ? 6 : 10) {
            Button { requestCancel() } label: {
                Text("Cancel")
                    .font(.system(size: 15.5, weight: .regular))
                    .foregroundStyle(p.inkSecondary)
                    .frame(minWidth: 54, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-cancel")
            .keyboardShortcut(.escape, modifiers: [])

            if isNegative {
                Menu {
                    ForEach(NegativeOutputCode.allCases) { code in
                        Button {
                            selectNegativeOutput(code)
                        } label: {
                            if draftOutput == code.rawValue { Label(code.title, systemImage: "checkmark") }
                            else { Text(code.title) }
                        }
                    }
                } label: { outputLabel }
                .accessibilityIdentifier("scan-output-menu")
                .accessibilityLabel("Output, \(outputTitle)")
            } else {
                outputLabel
            }
            Spacer(minLength: 4)

            HStack(spacing: compact ? 2 : 4) {
                Button { draftUndo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 16.5))
                        .foregroundStyle(p.ink)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-undo")
                .accessibilityLabel("Undo Finish change")
                .disabled(!canDraftUndo).opacity(canDraftUndo ? 1 : 0.40)
                .keyboardShortcut("z")

                Button { draftRedo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 16.5))
                        .foregroundStyle(p.ink)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-redo")
                .accessibilityLabel("Redo Finish change")
                .disabled(!canDraftRedo).opacity(canDraftRedo ? 1 : 0.40)
                .keyboardShortcut("z", modifiers: [.command, .shift])

                clippingButton(compact: shortenTools)
                bypassButton(compact: shortenTools)
                Button { showingGuide = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "book")
                        if !compact { Text("Guide") }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(p.ink)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 40, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Finish guide")
                .accessibilityIdentifier("scan-guide")
                presetsButton(compact: compact)
                proofsButton(compact: compact)

                Button { applyAndDismiss() } label: {
                    Text("Apply")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(p.invInk)
                        .padding(.horizontal, compact ? 12 : 16)
                        .frame(height: 36)
                        .background(p.invBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-apply")
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, compact ? 12 : 20)
        .frame(height: 58)
        .background(p.rail)
        .lineLimit(1)
    }

    private func clippingButton(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let warns = clippingStats.hasOutputClipping || clippingStats.hasInputDiscard
        let tint: Color = showingClipping ? p.signal : (warns ? p.redRay : p.ink)
        let iconName = (showingClipping || warns) ? "exclamationmark.triangle.fill" : "exclamationmark.triangle"
        let dotColor: Color = clippingStats.output_high_pct >= clippingStats.output_low_pct ? p.signal : p.blueRay
        let bgColor: Color = showingClipping
            ? p.signal.opacity(0.20)
            : (warns ? p.redRay.opacity(0.14) : p.surface)
        let borderColor: Color = showingClipping
            ? p.signal
            : (warns ? p.redRay.opacity(0.6) : p.line)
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
        let p = OpticalPalette(lightTable: lightTable)
        return HStack(spacing: 5) {
            Image(systemName: bypassing ? "eye.slash.fill" : "eye")
                .font(.system(size: 14, weight: .medium))
            if !compact {
                Text("Bypass").font(.system(size: 13, weight: .medium))
            }
        }
        .foregroundStyle(bypassing ? p.coral : p.ink)
        .padding(.horizontal, compact ? 9 : 11)
        .frame(height: 36)
        .background(bypassing ? p.coral.opacity(0.18) : p.surface,
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(bypassing ? p.coral : p.line, lineWidth: 0.75))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($holdingBypass) { _, state, _ in state = true })
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("scan-bypass")
        .accessibilityLabel("Hold Bypass")
        .accessibilityValue(bypassing ? "Bypassing Finish" : "Finish active")
        .accessibilityHint("Hold to compare against the unadjusted output")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { accessibleBypass.toggle() }
    }

    private func presetsButton(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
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
            .foregroundStyle(modified ? p.redRay : (hasActive ? p.signal : p.ink))
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: 36)
            .background(hasActive ? p.signal.opacity(0.14) : p.surface,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(modified ? p.redRay.opacity(0.7) : (hasActive ? p.signal.opacity(0.6) : p.line),
                              lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("scan-open-presets")
        .accessibilityLabel(modified ? "Finish Presets, active preset modified" : "Finish Presets")
    }

    private func proofsButton(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let pinned = session.pinnedProof != nil
        return Button { showingProofs = true } label: {
            HStack(spacing: 5) {
                Image(systemName: pinned ? "pin.fill" : "clock.arrow.circlepath")
                    .font(.system(size: 13.5, weight: .medium))
                if !compact {
                    Text("Proofs").font(.system(size: 13, weight: pinned ? .semibold : .medium))
                }
            }
            .foregroundStyle(pinned ? p.coral : p.ink)
            .padding(.horizontal, compact ? 9 : 11)
            .frame(height: 36)
            .background(pinned ? p.coral.opacity(0.16) : p.surface,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(pinned ? p.coral.opacity(0.6) : p.line, lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("scan-open-proofs")
        .accessibilityLabel(pinned ? "Proofs and History, comparison pinned" : "Proofs and History")
    }

    private func selectDisplay(_ next: Display) {
        display = next
        samplingNeutral = false
        placingSecondary = false
        tonalMaskZone = nil
        if next == .pinned || next == .outputs { loupeEnabled = false }
    }

    private func compareButton(_ title: String, id: String, mode: Display, compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let selected = display == mode
        return Button { selectDisplay(mode) } label: {
            Text(title)
                .font(.system(size: compact ? 13 : 13.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? p.ink : p.inkSecondary)
                .padding(.horizontal, compact ? 8 : 11)
                .frame(height: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if selected { NavigationRule() }
                }
        }
        .accessibilityIdentifier("scan-compare-\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func comparisonBar(compact: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(comparisonModes) { item in
                compareButton(item.rawValue, id: item.rawValue.lowercased(), mode: .single(item), compact: compact)
            }
            if isNegative { compareButton("\(NegativeOutputCode.allCases.count) Outputs", id: "outputs", mode: .outputs, compact: compact) }
            if session.pinnedProof != nil { compareButton("Pinned", id: "pinned", mode: .pinned, compact: compact) }
        }
    }

    // Keep comparison, detail crops and the ruler in reach while scrolling the inspector.
    private func canvasStage(width: CGFloat, collapsed: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let stripWidth = max(240, width - 32)
        let compact = width < 730
        let single = !showingOutputs && display != .pinned
        let tiles = ScanTiles(width: stripWidth, paired: secondaryPoint != nil)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                comparisonBar(compact: compact)
                Spacer(minLength: 0)
                if single && width >= 630 { zoomAndPinControls(compact: compact) }
            }
            .padding(.horizontal, 10)
            .background(p.rail)
            if single && width < 630 {
                zoomAndPinControls(compact: true).padding(.horizontal, 12).background(p.rail)
            }
            OpticalHairline()
            canvasSection(tileAspect: tiles.aspect)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .padding(10)
                .background(showingOutputs ? p.photoWell : (surround == .dark ? p.photoWell : surround.backgroundColor))
            if single && !collapsed && activeTab != .inspect {
                OpticalHairline()
                scaleSection(stripWidth: stripWidth, compact: compact)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(p.rail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func canvasSection(tileAspect: CGFloat) -> some View {
        if isNegative && showingOutputs {
            AnyView(outputsGridSection)
        } else if display == .pinned, let pinned = session.pinnedProof {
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
        let gold = FilmIdentity.signal
        let invWhite = Color(red: 0.953, green: 0.949, blue: 0.933)
        let invInk = Color(red: 0.047, green: 0.047, blue: 0.055)
        let dim = Color.white.opacity(0.62)
        let line = Color.white.opacity(0.14)
        return GeometryReader { geo in
            let compactGrid = geo.size.width < 580
            VStack(spacing: 10) {
                // Controls above the output grid
                HStack(spacing: compactGrid ? 6 : 10) {
                    // Same settings vs Saved finishes picker
                    HStack(spacing: 2) {
                        ForEach(ScanOutputCompareMode.allCases) { mode in
                            let selected = outputCompareMode == mode
                            Button { outputCompareMode = mode } label: {
                                Text(mode.title)
                                    .font(.system(size: compactGrid ? 11.5 : 12.5, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? invInk : dim)
                                    .padding(.horizontal, compactGrid ? 8 : 11)
                                    .frame(height: 30)
                                    .background(selected ? invWhite : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("scan-outputs-compare-\(mode.rawValue)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(line, lineWidth: 0.7))

                    // Full frame vs Linked detail toggle
                    HStack(spacing: 2) {
                        Button { outputLinkedDetail = false } label: {
                            Text("Full frame")
                                .font(.system(size: compactGrid ? 11.5 : 12.5, weight: !outputLinkedDetail ? .semibold : .regular))
                                .foregroundStyle(!outputLinkedDetail ? .white : dim)
                                .padding(.horizontal, compactGrid ? 8 : 10)
                                .frame(height: 30)
                                .background(!outputLinkedDetail ? Color.white.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("scan-outputs-full-frame")
                        .accessibilityAddTraits(!outputLinkedDetail ? .isSelected : [])

                        Button { outputLinkedDetail = true } label: {
                            Text("Linked detail")
                                .font(.system(size: compactGrid ? 11.5 : 12.5, weight: outputLinkedDetail ? .semibold : .regular))
                                .foregroundStyle(outputLinkedDetail ? .white : dim)
                                .padding(.horizontal, compactGrid ? 8 : 10)
                                .frame(height: 30)
                                .background(outputLinkedDetail ? Color.white.opacity(0.14) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("scan-outputs-linked-detail")
                        .accessibilityAddTraits(outputLinkedDetail ? .isSelected : [])
                    }
                    .padding(2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(line, lineWidth: 0.7))

                    Spacer(minLength: 4)

                    if !compactGrid {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.fill").font(.system(size: 10))
                            Text("Fixed dev · grain · crop · Lab Tech")
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(dim)
                        .lineLimit(1)
                    }
                }

                if let outputsError {
                    Text(outputsError)
                        .font(.system(size: 12))
                        .foregroundStyle(gold)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Match the Mac comparison with all the rendered outputs, including Drum Scan.
                let codes = NegativeOutputCode.allCases
                let columns = compactGrid ? 2 : 3
                let rows = stride(from: 0, to: codes.count, by: columns).map {
                    Array(codes.dropFirst($0).prefix(columns))
                }
                VStack(spacing: 10) {
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        HStack(spacing: 10) {
                            ForEach(rows[rowIndex]) { code in
                                negativeOutputTileView(
                                    code: code,
                                    tile: tileByCode[code],
                                    fallbackEV: defaultEV,
                                    compact: geo.size.width / CGFloat(columns) < 340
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
                            .foregroundStyle(gold)
                        Text("Apply switches to \(outputTitle) while holding Lab Tech totals. You can re-evaluate Lab Tech afterward.")
                            .font(.system(size: 11))
                            .foregroundStyle(dim)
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
        let level = String(format: "%+.2f EV", abs(ev) < 0.005 ? 0.0 : ev)
        let evText = EditingStage.outputExposureTitle(code.rawValue) + " " + level
        let gold = FilmIdentity.signal
        let invWhite = Color(red: 0.953, green: 0.949, blue: 0.933)
        let invInk = Color(red: 0.047, green: 0.047, blue: 0.055)
        let dim = Color.white.opacity(0.62)
        let line = Color.white.opacity(0.14)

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
                        ProgressView().tint(gold).controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isActive ? gold : line,
                                  lineWidth: isActive ? 2.0 : 0.75))

                HStack(spacing: 5) {
                    Text(code.title)
                        .font(.system(size: compact ? 11.5 : 13, weight: isActive ? .semibold : .medium))
                        .foregroundStyle(isActive ? .white : dim)
                        .lineLimit(1).minimumScaleFactor(0.8)

                    if isNative {
                        Text("NATIVE")
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.88))
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    }
                    if isActive {
                        Text("ACTIVE")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(invInk)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(invWhite, in: RoundedRectangle(cornerRadius: 4))
                    }
                    if let status {
                        Text(status.label.uppercased())
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(status.isDraft ? gold : dim)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(status.isDraft ? gold.opacity(0.16) : Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 4))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text(compact ? level : evText)
                        .font(.system(size: compact ? 9.5 : 10.5, design: .monospaced))
                        .foregroundStyle(dim)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .padding(8)
            .background(Color.white.opacity(isActive ? 0.065 : 0.025), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isActive ? gold.opacity(0.55) : line, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("scan-output-tile-\(code.rawValue)")
        .accessibilityLabel("\(code.title)\(isNative ? ", stock native" : "")\(isActive ? ", active" : "")\(status.map { ", \($0.label)" } ?? ""), \(evText)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func showActualPixels() {
        if showingOutputs || display == .pinned { selectDisplay(.single(.adjusted)) }
        // Resolve the scale inside the visible canvas with its current viewport.
        zoom.showingPixels = true
    }

    private func zoomAndPinControls(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return HStack(spacing: compact ? 4 : 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { zoom = Zoom() }
            } label: {
                Text("Fit")
                    .font(.system(size: 14, weight: zoom.factor == 1 && !zoom.showingPixels ? .semibold : .regular))
                    .foregroundStyle(zoom.factor == 1 && !zoom.showingPixels ? p.ink : p.inkSecondary)
                    .frame(minWidth: 40, minHeight: 38).contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-zoom-fit")
            .accessibilityAddTraits(zoom.factor == 1 && !zoom.showingPixels ? .isSelected : [])

            Button { showActualPixels() } label: {
                Text("1:1")
                    .font(.system(size: 14, weight: zoom.showingPixels ? .semibold : .regular))
                    .foregroundStyle(zoom.showingPixels ? p.coral : p.inkSecondary)
                    .frame(minWidth: 40, minHeight: 38).contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-zoom-1to1")
            .accessibilityAddTraits(zoom.showingPixels ? .isSelected : [])
            .accessibilityLabel("Actual 1 to 1 pixels")

            if zoom.factor > 1.01 && !compact {
                Text(String(format: "%.1f×", zoom.factor))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(p.inkSecondary)
            }

            OpticalHairline(vertical: true).frame(height: 18)

            Button { toggleSecondaryPin() } label: {
                HStack(spacing: 5) {
                    Image(systemName: secondaryPoint != nil ? "pin.slash" : "pin")
                        .font(.system(size: 12, weight: .medium))
                    Text(secondaryPoint != nil ? "Clear 2nd" : "Pin 2nd detail")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(secondaryPoint != nil ? p.coral : p.inkSecondary)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(secondaryPoint != nil ? p.coral.opacity(0.14) : p.surface,
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(secondaryPoint != nil ? p.coral.opacity(0.5) : p.line, lineWidth: 0.75))
            }
            .accessibilityIdentifier("scan-pin-secondary")
            .accessibilityAddTraits(secondaryPoint != nil ? .isSelected : [])
            .accessibilityHint("Pin a second detail crop to inspect shadows and highlights together")
        }
    }

    // MARK: - Tone | Color | Detail | Inspect Tab Bar

    private func tabBar(compact: Bool, equalWidth: Bool = false) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return HStack(spacing: compact ? 2 : 3) {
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
                            .foregroundStyle(selected ? p.invInk : p.inkSecondary)
                            .lineLimit(1).minimumScaleFactor(0.82)
                        if hasChanges {
                            Circle()
                                .fill(p.coral)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .padding(.horizontal, equalWidth ? 6 : (compact ? 8 : 11))
                    .frame(maxWidth: equalWidth ? .infinity : nil)
                    .frame(height: 36)
                    .background(selected ? p.invBg : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(selected ? p.invBg : Color.clear, lineWidth: 0.75))
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-tab-\(tab.rawValue.lowercased())")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(p.line, lineWidth: 0.7))
    }

    // MARK: - Fixed tabs with independently scrolling controls

    private func inspectorPanel(portrait: Bool, compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let collapsed = portrait && deckCollapsed
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if portrait {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { deckCollapsed.toggle() }
                    } label: {
                        Image(systemName: collapsed ? "chevron.up" : "chevron.down")
                            .foregroundStyle(p.ink)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("scan-deck-toggle")
                    .accessibilityLabel(collapsed ? "Expand Finish controls" : "Collapse Finish controls")
                }
                tabBar(compact: compact, equalWidth: true)
            }
            .padding(.horizontal, 12)
            .frame(height: 54)
            if !collapsed {
                OpticalHairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !draft.isIdentity {
                            HStack {
                                if activeTab == .tone && draft.hasToneChanges {
                                    Button("Reset Tone") { resetToneGroup() }.foregroundStyle(p.ink).accessibilityIdentifier("scan-reset-tone")
                                } else if activeTab == .color && draft.hasColorChanges {
                                    Button("Reset Color") { resetColorGroup() }.foregroundStyle(p.ink).accessibilityIdentifier("scan-reset-color")
                                } else if activeTab == .detail && hasAnyDetailDeviation {
                                    Button("Reset Detail") { resetDetailGroup() }.foregroundStyle(p.ink).accessibilityIdentifier("scan-reset-detail")
                                }
                                Spacer()
                                Button("Reset All") { resetAllScan() }
                                    .foregroundStyle(p.coral)
                                    .accessibilityIdentifier("scan-reset")
                                    .accessibilityLabel("Reset all Finish controls")
                            }
                            .font(.system(size: 13, weight: .medium))
                            .frame(minHeight: 30)
                        }
                        if personalDefaultApplied != nil || activePreset != nil {
                            activeFinishPresetBanner(compact: compact)
                            OpticalHairline()
                        }
                        activeTabBody(compact: compact)
                        if activeTab != .inspect && showScopes && !showingOutputs {
                            scopesPanel
                        }
                    }
                    .padding(16)
                }
                .id(activeTab)
            }
        }
        .background(p.rail)
    }

    private var scopesPanel: some View {
        ScanScopesPanel(scopes: scopesData, finish: liveDraft, selectedKind: $selectedScopeKind)
    }

    private func finishToneReticleHeader(_ p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            OpticalSectionHeader(title: "01 / TONE LOUPE", detail: activeControl.title.uppercased())
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(activeControl.format(liveDraft.value(for: activeControl)))
                        .font(.system(size: 32, weight: .light).monospacedDigit())
                        .tracking(-1.2)
                        .foregroundStyle(p.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text("EV \(String(format: "%+.2f", liveDraft.exposure)) · C \(Int(liveDraft.contrast.rounded()))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)
                }
                Spacer(minLength: 4)
                OpticalReticleView(
                    mode: .toneLoupe(
                        ev: liveDraft.exposure,
                        contrast: liveDraft.contrast,
                        shadows: liveDraft.shadows,
                        highlights: liveDraft.highlights
                    ),
                    size: 92
                )
            }
        }
        .padding(12)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
    }

    private func finishColorReticleHeader(_ p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            OpticalSectionHeader(title: "02 / COLOR HEAD", detail: "WARMTH × TINT")
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(activeControl.format(liveDraft.value(for: activeControl)))
                        .font(.system(size: 32, weight: .light).monospacedDigit())
                        .tracking(-1.2)
                        .foregroundStyle(p.ink)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(String(format: "W %+.2f · T %+.2f", liveDraft.warmth, liveDraft.tint))
                        .font(.system(size: 10, design: .monospaced).monospacedDigit())
                        .foregroundStyle(p.inkSecondary)
                }
                Spacer(minLength: 4)
                OpticalReticleView(
                    mode: .colorHead(
                        warmth: liveDraft.warmth,
                        tint: liveDraft.tint,
                        value: liveDraft.warmth,
                        domain: ScanControl.warmth.low...ScanControl.warmth.high
                    ),
                    size: 92,
                    onColorDrag: { w, t in
                        var next = draft
                        next.set(ScanControl.warmth.clamp(w), for: .warmth)
                        next.set(ScanControl.tint.clamp(t), for: .tint)
                        macroAudition = next
                    },
                    onCommit: {
                        if let pending = macroAudition {
                            commit(pending, recenter: false, source: .manual(.warmth))
                        }
                    }
                )
            }
        }
        .padding(12)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
    }

    private func activeTabBody(compact: Bool) -> AnyView {
        let p = OpticalPalette(lightTable: lightTable)
        switch activeTab {
        case .tone:
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                finishToneReticleHeader(p)
                AnyView(toneProfileSection(compact: compact))
                OpticalHairline()
                ForEach(ScanControl.tonePrimaryControls) { control in
                    toneSliderRow(control)
                }
                OpticalHairline()
                AnyView(toneCurveAndClippingSection(compact: compact))
                OpticalHairline()
                AnyView(fadeGlowSection(compact: compact))
                OpticalHairline()
                AnyView(advancedToneSection(compact: compact))
            })
        case .color:
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                finishColorReticleHeader(p)
                AnyView(colorTreatmentsSection(compact: compact))
                OpticalHairline()
                AnyView(globalColorSection(compact: compact))
                OpticalHairline()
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
        let p = OpticalPalette(lightTable: lightTable)
        OpticalCard(highlighted: true, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if let def = personalDefaultApplied {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.signal)
                        Text("Personal default · \(def.name)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                        Spacer()
                        Button("Use neutral") {
                            resetAllScan()
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.signal)
                        .accessibilityIdentifier("scan-clear-personal-default")
                    }
                }

                if let preset = activePreset {
                    let modified = isActivePresetModified
                    HStack(spacing: 6) {
                        Text("Finish preset: \(preset.name)")
                            .font(.system(size: compact ? 12 : 12.5, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                        if modified {
                            Text("MODIFIED")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.redRay)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                                .accessibilityIdentifier("scan-active-preset-modified")
                        }
                        Spacer()
                        Text("\(Int((activePresetStrength * 100).rounded()))%")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(p.signal)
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
                    .tint(p.signal)
                    .accessibilityIdentifier("scan-active-preset-strength")
                    .accessibilityLabel("Finish preset strength")

                    HStack(spacing: 6) {
                        Button("Reload") { reloadActivePreset() }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.ink)
                            .padding(.horizontal, 8).frame(height: 26)
                            .background(p.elevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
                            .accessibilityIdentifier("scan-preset-reload")

                        Button("Update") { updateActivePreset() }
                            .font(.system(size: 11.5, weight: modified ? .semibold : .medium))
                            .foregroundStyle(modified ? p.invInk : p.ink)
                            .padding(.horizontal, 8).frame(height: 26)
                            .background(modified ? p.invBg : p.elevated,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(modified ? p.invBg : p.line, lineWidth: 0.7))
                            .accessibilityIdentifier("scan-preset-update")

                        Button("Save As…") {
                            inlineSaveAsName = "\(preset.name) Copy"
                            inlineSaveAsGroup = preset.group
                            showingInlineSaveAs = true
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.ink)
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(p.elevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))
                        .accessibilityIdentifier("scan-preset-save-as")

                        Spacer()

                        Button("Presets…") { showingPresets = true }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.signal)
                    }
                }
            }
        }
    }

    // MARK: - Primary 5-Control Visual Scale

    private func scaleSection(stripWidth: CGFloat, compact: Bool) -> some View {
        ScanVisualScale(
            frame: session.frame,
            aspect: aspect,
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
        let p = OpticalPalette(lightTable: lightTable)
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
                                .foregroundStyle(p.redRay)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                        } else if stats.hasOutputClipping {
                            OpticalTag(text: "OUT CLIP", highlighted: true)
                        } else {
                            OpticalTag(text: "CLEAR")
                        }
                    }

                    // Separate Input vs Output clipping rows
                    HStack(spacing: 8) {
                        Text("Input").font(.system(size: 11, weight: .medium)).foregroundStyle(p.inkSecondary)
                            .frame(width: 44, alignment: .leading)
                        clipPill(label: "Lo", pct: stats.input_low_pct, tint: p.blueRay, warn: stats.input_low_pct > 0.05, palette: p)
                        clipPill(label: "Hi", pct: stats.input_high_pct, tint: p.redRay, warn: stats.input_high_pct > 0.05, palette: p)
                    }
                    HStack(spacing: 8) {
                        Text("Output").font(.system(size: 11, weight: .medium)).foregroundStyle(p.inkSecondary)
                            .frame(width: 44, alignment: .leading)
                        clipPill(label: "Lo", pct: stats.output_low_pct, tint: p.blueRay, warn: stats.output_low_pct > 0.05, palette: p)
                        clipPill(label: "Hi", pct: stats.output_high_pct, tint: p.signal, warn: stats.output_high_pct > 0.05, palette: p)
                    }

                    Text(String(format: "Floor %.1f%% · Ceiling %.1f%%", liveDraft.blacks, liveDraft.whites))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)
                        .lineLimit(1)
                }
            }

            // Per-channel R / G / B low & high readout with text badges for accessibility
            HStack(spacing: 6) {
                channelClippingCard(channel: "R", swatch: p.redRay,
                                    low: stats.r_low_pct, high: stats.r_high_pct, palette: p)
                channelClippingCard(channel: "G", swatch: p.greenRay,
                                    low: stats.g_low_pct, high: stats.g_high_pct, palette: p)
                channelClippingCard(channel: "B", swatch: p.blueRay,
                                    low: stats.b_low_pct, high: stats.b_high_pct, palette: p)
            }
            .accessibilityIdentifier("scan-clipping-channels")
        }
    }

    private func clipPill(label: String, pct: Double, tint: Color, warn: Bool, palette p: OpticalPalette) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(warn ? tint : p.inkSecondary)
            Text(String(format: "%.1f%%", pct))
                .font(.system(size: 10.5, weight: warn ? .semibold : .regular, design: .monospaced).monospacedDigit())
                .foregroundStyle(warn ? p.ink : p.inkSecondary)
        }
        .padding(.horizontal, 6).padding(.vertical, 2.5)
        .background(warn ? tint.opacity(0.16) : p.surface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(warn ? tint.opacity(0.55) : p.line, lineWidth: 0.6))
    }

    private func channelClippingCard(channel: String, swatch: Color, low: Double, high: Double, palette p: OpticalPalette) -> some View {
        let lowWarn = low > 0.05
        let highWarn = high > 0.05
        let badgeText = (highWarn && lowWarn) ? "L/H" : (highWarn ? "HI" : "LO")
        let badgeColor: Color = highWarn ? p.signal : p.blueRay
        let lowColor: Color = lowWarn ? p.blueRay : p.inkSecondary
        let highColor: Color = highWarn ? p.signal : p.inkSecondary
        let bgColor: Color = (lowWarn || highWarn) ? p.elevated : p.surface
        let borderColor: Color = highWarn
            ? p.signal.opacity(0.5)
            : (lowWarn ? p.blueRay.opacity(0.5) : p.line)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle().fill(swatch).frame(width: 6, height: 6)
                Text(channel).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(p.ink)
                Spacer(minLength: 2)
                if lowWarn || highWarn {
                    Text(badgeText)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeColor)
                }
            }
            HStack(spacing: 4) {
                Text("Lo").font(.system(size: 9.5)).foregroundStyle(p.inkSecondary)
                Spacer(minLength: 0)
                Text(String(format: "%.1f%%", low))
                    .font(.system(size: 10, weight: lowWarn ? .semibold : .regular, design: .monospaced).monospacedDigit())
                    .foregroundStyle(lowColor)
            }
            HStack(spacing: 4) {
                Text("Hi").font(.system(size: 9.5)).foregroundStyle(p.inkSecondary)
                Spacer(minLength: 0)
                Text(String(format: "%.1f%%", high))
                    .font(.system(size: 10, weight: highWarn ? .semibold : .regular, design: .monospaced).monospacedDigit())
                    .foregroundStyle(highColor)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(borderColor, lineWidth: 0.7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(channel) channel clipping")
        .accessibilityValue(String(format: "Low %.1f percent, High %.1f percent", low, high))
    }

    // MARK: - Tone Profiles (6 profiles + 0-100% Strength relative to profileEntry)

    private func toneProfileSection(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    SectionCaption("Tone Profiles")
                    if let selectedProfile {
                        Text(profileRefined ? "\(selectedProfile.title) · Refined" : selectedProfile.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.signal)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if selectedProfile != nil && profileEntry != nil {
                    Button("Reset profile") { resetToneProfile() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.signal)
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
                            .foregroundStyle(active ? p.invInk : p.inkSecondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .padding(.horizontal, 6)
                            .background(active ? p.invBg : p.surface,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(active ? p.invBg : p.line, lineWidth: active ? 1.0 : 0.7))
                    }
                    .accessibilityIdentifier("scan-profile-\(profile.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            if let selectedProfile {
                OpticalCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Profile strength")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(p.ink)
                            Spacer()
                            Text("\(Int((profileStrength * 100).rounded()))%")
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(p.signal)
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
                        .tint(p.signal)
                        .accessibilityIdentifier("scan-profile-strength")
                        .accessibilityLabel("Tone profile strength")
                        .accessibilityValue("\(Int((profileStrength * 100).rounded())) percent")

                        // Affected controls summary
                        let affected = profileAffectedControls(for: selectedProfile)
                        if affected.isEmpty {
                            Text("Linear neutral curve · 0% restores your starting tone edit.")
                                .font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                        } else {
                            Text(affected.map { "\($0.shortTitle) \($0.format(liveDraft.value(for: $0), compact: true))" }.joined(separator: "  ·  "))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(p.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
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
        let p = OpticalPalette(lightTable: lightTable)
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
                        .foregroundStyle(p.signal)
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
                    palette: p,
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
                    palette: p,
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

    private func macroRow(title: String, id: String, value: Double, caption: String, active: Bool, palette p: OpticalPalette,
                          onChange: @escaping (Double) -> Void, onEnd: @escaping () -> Void) -> some View {
        OpticalCard(highlighted: active, padding: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? p.ink : p.inkSecondary)
                    Spacer()
                    Text(String(format: "%+.0f", abs(value) < 0.5 ? 0.0 : value))
                        .font(.system(size: 12.5, weight: active ? .semibold : .regular, design: .monospaced).monospacedDigit())
                        .foregroundStyle(active ? p.signal : p.inkSecondary)
                }
                Slider(
                    value: Binding(get: { value }, set: { onChange($0) }),
                    in: -100.0...100.0,
                    step: 1.0,
                    onEditingChanged: { editing in if !editing { onEnd() } }
                )
                .tint(p.signal)
                .accessibilityIdentifier(id)
                .accessibilityLabel(title)
                .accessibilityValue(String(format: "%+.0f", value))
                Text(caption)
                    .font(.system(size: 10.5, design: active ? .monospaced : .default))
                    .foregroundStyle(active ? p.signal : p.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Advanced Tone Collapsible Disclosure

    private func advancedToneSection(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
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
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 14)
                    SectionCaption("Advanced Tone")
                    if modifiedCount > 0 {
                        OpticalTag(text: "\(modifiedCount)", highlighted: true)
                    }
                    if inputThresholdsDiscard {
                        Text("INPUT CLIP")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(p.redRay)
                    }
                    Spacer()
                    Text(showAdvancedTone ? "Hide" : "Levels & Roll-off")
                        .font(.system(size: 11.5)).foregroundStyle(p.inkSecondary)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-advanced-tone-toggle")
            .accessibilityLabel(showAdvancedTone ? "Collapse Advanced Tone" : "Expand Advanced Tone")

            if showAdvancedTone {
                OpticalCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 10) {
                        // 1. Input Clipping (discarding thresholds)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("INPUT CLIPPING (PRE-CURVE)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(p.inkSecondary)
                                Spacer()
                                Text(String(format: "Lo %.1f%% · Hi %.1f%%",
                                            clippingStats.input_low_pct, clippingStats.input_high_pct))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(clippingStats.hasInputDiscard ? p.redRay : p.inkSecondary)
                            }

                            toneSliderRow(.blackClip)
                            toneSliderRow(.whiteClip)

                            if inputThresholdsDiscard {
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(p.redRay)
                                        .padding(.top, 1)
                                    Text(inputDiscardMessage)
                                        .font(.system(size: 11))
                                        .foregroundStyle(p.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(p.redRay.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.redRay.opacity(0.45), lineWidth: 0.7))
                                .accessibilityIdentifier("scan-input-clip-warning")
                            } else if recoveringHeadroom {
                                Text("White clip above 100% pulls linear highlight headroom back into range before shaping.")
                                    .font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        OpticalHairline()

                        // 2. Output Floor & Ceiling (non-destructive mapping)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("OUTPUT LEVELS (FLOOR / CEILING)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .tracking(0.8)
                                    .foregroundStyle(p.inkSecondary)
                                Spacer()
                                Text(String(format: "%.1f%% – %.1f%%", liveDraft.blacks, liveDraft.whites))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(p.inkSecondary)
                            }
                            toneSliderRow(.blacks)
                            toneSliderRow(.whites)
                            Text("Maps the output range without merging bright or dark detail.")
                                .font(.system(size: 10.5)).foregroundStyle(p.inkSecondary)
                        }

                        OpticalHairline()

                        // 3. Toe & Shoulder Roll-off
                        VStack(alignment: .leading, spacing: 6) {
                            Text("TOE & SHOULDER ROLL-OFF")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .tracking(0.8)
                                .foregroundStyle(p.inkSecondary)
                            toneSliderRow(.shadowRolloff)
                            toneSliderRow(.highlightRolloff)
                        }
                    }
                }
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

    private func toneSliderRow(_ control: ScanControl) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let val = liveDraft.value(for: control)
        let changed = abs(draft.value(for: control) - control.resetValue) > 1e-6
        let selectedOnStrip = activeControl == control
        return VStack(spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    audition = nil
                    macroAudition = nil
                    activeControl = control
                } label: {
                    HStack(spacing: 5) {
                        if selectedOnStrip {
                            Circle().fill(p.coral).frame(width: 5, height: 5)
                        }
                        Text(control.title)
                            .font(.system(size: 12.5, weight: selectedOnStrip ? .semibold : .regular))
                            .foregroundStyle(selectedOnStrip ? p.ink : p.inkSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier(ScanControl.tonePrimaryControls.contains(control)
                    ? "scan-control-\(control.rawValue)" : "scan-advanced-\(control.rawValue)")
                .accessibilityLabel(control.accessibilityText(for: val))
                .accessibilityAddTraits(selectedOnStrip ? .isSelected : [])
                .accessibilityHint("Load \(control.title) on the five-stop visual strip")

                Spacer(minLength: 4)

                Button {
                    activeControl = control
                    precisionControl = control
                } label: {
                    Text(control.format(val))
                        .font(.system(size: 11.5, weight: changed ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(changed ? p.coral : p.inkSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.6))
                }
                .accessibilityLabel("Enter numeric \(control.title), currently \(control.format(val))")

                if changed {
                    Button { resetControl(control) } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.inkSecondary)
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel("Reset \(control.title)")
                }
            }
            CalibratedScale(
                value: val,
                range: control.low...control.high,
                defaultValue: control.resetValue,
                step: control.fineStep,
                majorCount: 4,
                minorPerMajor: 10,
                height: 32,
                focused: selectedOnStrip,
                onPreview: { nextVal in
                    if activeControl != control { activeControl = control }
                    macroAudition = draft.with(nextVal, for: control)
                },
                onCommit: {
                    if let pending = macroAudition {
                        commit(pending, recenter: activeControl == control, source: .manual(control))
                    }
                },
                onCancel: {
                    macroAudition = nil
                }
            )
            .accessibilityIdentifier("scan-slider-\(control.rawValue)")
            .accessibilityLabel(control.title)
            .accessibilityValue(control.format(val))
        }
    }

    // MARK: - Milestone 3: Color Treatments (4 treatments + independent 0-100% Strength)

    private func colorTreatmentsSection(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 2)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    SectionCaption("Color Treatments")
                    if let selectedColorTreatment {
                        Text(colorTreatmentRefined ? "\(selectedColorTreatment.title) · Refined" : selectedColorTreatment.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.signal)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if selectedColorTreatment != nil && colorEntry != nil {
                    Button("Reset color treatment") { resetColorTreatment() }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.signal)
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
                            .foregroundStyle(active ? p.invInk : p.inkSecondary)
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .padding(.horizontal, 8)
                            .background(active ? p.invBg : p.surface,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(active ? p.invBg : p.line, lineWidth: active ? 1.0 : 0.7))
                    }
                    .accessibilityIdentifier("scan-color-treatment-\(treatment.rawValue)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }

            if let selectedColorTreatment {
                OpticalCard(padding: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Color treatment strength")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(p.ink)
                            Spacer()
                            Text("\(Int((colorTreatmentStrength * 100).rounded()))%")
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(p.signal)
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
                        .tint(p.signal)
                        .accessibilityIdentifier("scan-color-treatment-strength")
                        .accessibilityLabel("Color treatment strength")
                        .accessibilityValue("\(Int((colorTreatmentStrength * 100).rounded())) percent")

                        let affected = colorTreatmentAffectedControls(for: selectedColorTreatment)
                        if affected.isEmpty {
                            Text("Original neutral color · 0% restores your starting color edit without affecting tone.")
                                .font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                        } else {
                            Text(affected.map { "\($0.shortTitle) \($0.format(liveDraft.value(for: $0), compact: true))" }.joined(separator: "  ·  "))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(p.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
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
        let p = OpticalPalette(lightTable: lightTable)
        return VStack(alignment: .leading, spacing: 10) {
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
                    .foregroundStyle(p.inkSecondary)
                    .accessibilityIdentifier("scan-reset-global-color")
                }
            }

            // Explicit Neutral Sampling & Suggested Balance action buttons
            HStack(spacing: 8) {
                Button { toggleNeutralSampler() } label: {
                    HStack(spacing: 6) {
                        if samplingBusy {
                            ProgressView().controlSize(.mini).tint(samplingNeutral ? p.invInk : p.signal)
                        } else {
                            Image(systemName: samplingNeutral ? "eyedropper.full" : "eyedropper")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(samplingNeutral ? p.signal : p.ink)
                        }
                        Text(samplingNeutral ? "Cancel Sample" : "Sample Neutral")
                            .font(.system(size: compact ? 12 : 12.5, weight: .medium))
                    }
                    .foregroundStyle(samplingNeutral ? p.invInk : p.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(samplingNeutral ? p.invBg : p.surface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(samplingNeutral ? p.signal : p.line, lineWidth: samplingNeutral ? 1.1 : 0.75))
                }
                .accessibilityIdentifier("scan-sample-neutral")
                .accessibilityHint("Tap then tap a neutral area on the photograph to compute white balance")

                Button { requestBalanceSuggestion() } label: {
                    HStack(spacing: 6) {
                        if suggestingBalance {
                            ProgressView().controlSize(.mini).tint(p.signal)
                        } else {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        Text("Suggested Balance")
                            .font(.system(size: compact ? 12 : 12.5, weight: .medium))
                    }
                    .foregroundStyle(showBalanceProofs ? p.signal : p.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(showBalanceProofs ? p.elevated : p.surface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(showBalanceProofs ? p.signal.opacity(0.75) : p.line, lineWidth: 0.75))
                }
                .disabled(suggestingBalance)
                .accessibilityIdentifier("scan-suggest-balance")
                .accessibilityHint("Estimate Original, Neutral, Warmer, and Cooler balance proofs on request")
            }

            if samplingNeutral {
                HStack(spacing: 8) {
                    Image(systemName: "scope")
                        .font(.system(size: 13))
                        .foregroundStyle(p.signal)
                    Text("Tap a midtone neutral surface on the photograph to sample balance.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.ink)
                    Spacer()
                }
                .padding(9)
                .background(p.signal.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.signal.opacity(0.55), lineWidth: 0.75))
                .accessibilityIdentifier("scan-sample-armed-banner")
            }

            if let sampleError {
                Text(sampleError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.redRay)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.redRay.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if let sample = neutralSample {
                neutralSamplerCard(sample)
            }

            if let suggestError {
                Text(suggestError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.redRay)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.redRay.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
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
        let p = OpticalPalette(lightTable: lightTable)
        let baseW = neutralBase?.warmth ?? draft.warmth
        let baseT = neutralBase?.tint ?? draft.tint
        return OpticalCard(highlighted: sample.ok, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: sample.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(sample.ok ? (sample.limited ? p.redRay : p.greenRay) : p.redRay)
                        Text(sample.ok ? "Neutral Sample" : "Sample Rejected")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(p.ink)
                    }
                    Spacer()
                    Button("Resample") { toggleNeutralSampler() }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                    Button("Cancel") { cancelNeutralSampler() }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.signal)
                        .accessibilityIdentifier("scan-neutral-cancel")
                }

                if !sample.ok {
                    Text(sample.reason)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.redRay)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("scan-neutral-rejected")
                } else {
                    Text(String(format: "Solved cast: Warmth %+.2f · Tint %+.2f",
                                sample.requestedWarmth, sample.requestedTint))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)

                    if sample.limited {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(p.redRay)
                                .padding(.top, 1)
                            Text(sample.reason)
                                .font(.system(size: 11))
                                .foregroundStyle(p.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(p.redRay.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                            .foregroundStyle(p.inkSecondary)
                        Spacer()
                        Button("Done") { finishNeutralSampler() }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.signal)
                            .accessibilityIdentifier("scan-neutral-done")
                    }
                }
            }
        }
    }

    private func neutralChoiceButton(id: String, title: String, subtitle: String, selected: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return Button { applyNeutralChoice(id) } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? p.invInk : p.ink)
                Text(subtitle)
                    .font(.system(size: 9.5, design: .monospaced).monospacedDigit())
                    .foregroundStyle(selected ? p.invInk.opacity(0.8) : p.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6).padding(.horizontal, 4)
            .background(selected ? p.invBg : p.elevated,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(selected ? p.invBg : p.line, lineWidth: 0.7))
        }
        .accessibilityIdentifier("scan-neutral-\(id)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func suggestedBalanceProofsCard(_ suggestion: ScanBalanceSuggestion, compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
        return OpticalCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        Text("Suggested Balance Proofs")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(p.ink)
                        if !suggestion.withheld {
                            Text("\(Int((suggestion.confidence * 100).rounded()))%")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced).monospacedDigit())
                                .foregroundStyle(p.greenRay)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(p.greenRay.opacity(0.14), in: Capsule())
                        }
                    }
                    Spacer()
                    Button("Close") { showBalanceProofs = false }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                        .accessibilityIdentifier("scan-suggest-close")
                }

                if suggestion.withheld {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.redRay)
                            .padding(.top, 1)
                        Text(suggestion.reason)
                            .font(.system(size: 11))
                            .foregroundStyle(p.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.redRay.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.redRay.opacity(0.45), lineWidth: 0.7))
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
                                            .foregroundStyle(p.redRay)
                                            .padding(.horizontal, 7).padding(.vertical, 3)
                                            .background(.black.opacity(0.75), in: Capsule())
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5)
                                    .strokeBorder(applied ? p.signal : p.line,
                                                  lineWidth: applied ? 1.5 : 0.7))

                                HStack(spacing: 4) {
                                    Text(candidate.title)
                                        .font(.system(size: 11.5, weight: applied ? .semibold : .medium))
                                        .foregroundStyle(candidate.available ? p.ink : p.inkTertiary)
                                    Spacer(minLength: 2)
                                    Text(String(format: "W%+.2f T%+.2f", candidate.warmth, candidate.tint))
                                        .font(.system(size: 9.5, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(applied ? p.signal : p.inkSecondary)
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                }
                            }
                            .padding(6)
                            .background(applied ? p.elevated : p.bg.opacity(0.45), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(applied ? p.signal.opacity(0.5) : p.line, lineWidth: 0.7))
                        }
                        .disabled(!candidate.available)
                        .accessibilityIdentifier("scan-suggest-\(candidate.id)")
                        .accessibilityLabel("\(candidate.title) balance proof, warmth \(String(format: "%+.2f", candidate.warmth)), tint \(String(format: "%+.2f", candidate.tint))")
                        .accessibilityAddTraits(applied ? .isSelected : [])
                    }
                }
            }
        }
    }

    // MARK: - Milestone 3: Three-Way Color by Tone + Ranges/Feather + Mask Preview

    private func colorByToneSection(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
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
                        .foregroundStyle(p.inkSecondary)
                        .accessibilityIdentifier("scan-reset-zone-\(selectedColorZone.rawValue)")
                }
                Button { toggleTonalMaskPreview() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: maskActive ? "circle.lefthalf.filled" : "circle.dashed")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(maskActive ? p.signal : p.inkSecondary)
                        Text("Mask preview")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(maskActive ? p.invInk : p.ink)
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(maskActive ? p.invBg : p.surface,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(maskActive ? p.signal : p.line, lineWidth: 0.75))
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
                                .foregroundStyle(sel ? p.invInk : p.inkSecondary)
                                .frame(maxWidth: .infinity).frame(height: 26)
                                .background(sel ? p.invBg : p.surface,
                                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(sel ? p.invBg : p.line, lineWidth: 0.65))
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
                        ? p.blueRay
                        : (zone == .midtones ? p.greenRay : p.signal)
                    Button { selectColorZone(zone) } label: {
                        HStack(spacing: 5) {
                            Circle().fill(swatch).frame(width: 6, height: 6)
                            Text(zone.title)
                                .font(.system(size: compact ? 12 : 12.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? p.ink : p.inkSecondary)
                            if hasEdit {
                                Circle().fill(p.signal).frame(width: 4.5, height: 4.5)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(selected ? p.elevated : p.surface,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(selected ? swatch.opacity(0.9) : p.line,
                                          lineWidth: selected ? 1.1 : 0.7))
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
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("TONAL RANGES & FEATHER")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(p.inkSecondary)
                        Spacer()
                        Text(String(format: "Sh %.2f · Hi %.2f · Fth %.2f",
                                    liveDraft.shadow_end, liveDraft.highlight_start, liveDraft.feather))
                            .font(.system(size: 10, design: .monospaced).monospacedDigit())
                            .foregroundStyle(p.inkSecondary)
                    }

                    ScanTonalWeightPlot(finish: liveDraft, activeZone: selectedColorZone)
                        .frame(height: compact ? 42 : 48)

                    ForEach(ScanControl.colorRangeControls) { control in
                        colorSliderRow(control)
                    }
                }
            }
        }
    }

    private func linkedBalanceReadoutBar(warmth: Double, tint: Double, idPrefix: String) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let r = ScanMath.linkedColorReadouts(warmth: warmth, tint: tint)
        let items: [(String, Double, Color)] = [
            ("R–C", r.redCyan, p.redRay),
            ("G–M", r.greenMagenta, p.greenRay),
            ("B–Y", r.blueYellow, p.blueRay),
        ]
        return HStack(spacing: 6) {
            ForEach(items, id: \.0) { label, val, swatch in
                let active = abs(val) > 0.004
                HStack(spacing: 4) {
                    Circle().fill(swatch).frame(width: 5.5, height: 5.5)
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)
                    Spacer(minLength: 2)
                    Text(String(format: "%+.2f", abs(val) < 0.0005 ? 0.0 : val))
                        .font(.system(size: 10.5, weight: active ? .semibold : .regular, design: .monospaced).monospacedDigit())
                        .foregroundStyle(active ? p.ink : p.inkSecondary)
                }
                .padding(.horizontal, 7).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(active ? p.elevated : p.surface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(active ? swatch.opacity(0.55) : p.line, lineWidth: 0.7))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("\(idPrefix)-balance-readouts")
        .accessibilityLabel("Linked color balance readouts")
        .accessibilityValue(String(format: "Red Cyan %+.2f, Green Magenta %+.2f, Blue Yellow %+.2f",
                                   r.redCyan, r.greenMagenta, r.blueYellow))
    }

    private func colorSliderRow(_ control: ScanControl) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let val = liveDraft.value(for: control)
        let changed = abs(draft.value(for: control) - control.resetValue) > 1e-6
        let selectedOnStrip = activeControl == control
        let ends = control.axisEndLabels
        return VStack(spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    audition = nil
                    macroAudition = nil
                    activeControl = control
                } label: {
                    HStack(spacing: 5) {
                        if selectedOnStrip {
                            Circle().fill(p.coral).frame(width: 5, height: 5)
                        }
                        Text(control.title)
                            .font(.system(size: 12.5, weight: selectedOnStrip ? .semibold : .regular))
                            .foregroundStyle(selectedOnStrip ? p.ink : p.inkSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-color-select-\(control.rawValue)")
                .accessibilityHint("Load \(control.title) on the five-stop visual strip")

                Spacer(minLength: 4)

                Button { activeControl = control; precisionControl = control } label: {
                    Text(control.format(val))
                        .font(.system(size: 11.5, weight: changed ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(changed ? p.coral : p.inkSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.6))
                }
                .accessibilityLabel("Enter numeric \(control.title), currently \(control.format(val))")

                if changed {
                    Button { resetControl(control) } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.inkSecondary)
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel("Reset \(control.title)")
                }
            }
            CalibratedScale(
                value: val,
                range: control.low...control.high,
                defaultValue: control.resetValue,
                step: control.fineStep,
                majorCount: 4,
                minorPerMajor: 10,
                height: 32,
                focused: selectedOnStrip,
                onPreview: { nextVal in
                    if activeControl != control { activeControl = control }
                    macroAudition = draft.with(nextVal, for: control)
                },
                onCommit: {
                    if let pending = macroAudition {
                        commit(pending, recenter: activeControl == control, source: .manual(control))
                    }
                },
                onCancel: {
                    macroAudition = nil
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
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(p.inkTertiary)
            }
        }
    }

    // MARK: - Milestone 5: Manual Scanner Detail Tab

    private func detailSection(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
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
        let badgeColor: Color = (isNativeMain || loupeEnabled) ? p.signal : p.redRay

        return VStack(alignment: .leading, spacing: 12) {
            // Clear Preview vs Native 1:1 banner + quick zoom / loupe actions
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(badgeColor)
                                .frame(width: 6.5, height: 6.5)
                            Text(badgeText)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(badgeColor)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3.5)
                        .background(badgeColor.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(badgeColor.opacity(0.5), lineWidth: 0.7))
                        .accessibilityIdentifier("scan-detail-resolution-badge")

                        Spacer(minLength: 4)

                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                if zoom.showingPixels {
                                    zoom = Zoom()
                                } else { showActualPixels() }
                            }
                        } label: {
                            Text(isNativeMain ? "Fit" : "1:1")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(isNativeMain ? p.invInk : p.ink)
                                .padding(.horizontal, 9).frame(height: 28)
                                .background(isNativeMain ? p.invBg : p.elevated,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isNativeMain ? p.invBg : p.line, lineWidth: 0.7))
                        }
                        .accessibilityIdentifier("scan-detail-toggle-1to1")

                        Button {
                            loupeEnabled.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(loupeEnabled ? p.signal : p.ink)
                                Text("Loupe")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(loupeEnabled ? p.invInk : p.ink)
                            .padding(.horizontal, 9).frame(height: 28)
                            .background(loupeEnabled ? p.invBg : p.elevated,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(loupeEnabled ? p.signal : p.line, lineWidth: 0.7))
                        }
                        .accessibilityIdentifier("scan-detail-toggle-loupe")
                    }

                    Text(badgeCaption)
                        .font(.system(size: 11))
                        .foregroundStyle(p.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Editable Detail presets: Off | Gentle | Crisp
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        SectionCaption("Detail Presets")
                        Text(activePreset?.title ?? "Custom")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(activePreset == .off ? p.inkSecondary : p.signal)
                    }
                    Spacer()
                    if hasAnyDetailDeviation {
                        Button("Reset Detail") { resetDetailGroup() }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.signal)
                            .accessibilityIdentifier("scan-detail-reset-inline")
                    }
                }

                HStack(spacing: 6) {
                    ForEach(ScanDetailPreset.allCases) { preset in
                        let selected = activePreset == preset
                        Button { applyDetailPreset(preset) } label: {
                            Text(preset.title)
                                .font(.system(size: compact ? 12 : 12.5, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? p.invInk : p.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(selected ? p.invBg : p.surface,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? p.invBg : p.line, lineWidth: selected ? 1.0 : 0.7))
                        }
                        .accessibilityIdentifier("scan-detail-preset-\(preset.rawValue)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            // Edge sharpening group (Amount, Radius px, Threshold)
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("EDGE SHARPENING")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(p.inkSecondary)
                        Spacer()
                        if liveDraft.sharpen_amount > 0 {
                            Text(String(format: "%.0f · %.1f px", liveDraft.sharpen_amount, liveDraft.sharpen_radius))
                                .font(.system(size: 10, design: .monospaced).monospacedDigit())
                                .foregroundStyle(p.signal)
                        }
                    }
                    detailSliderRow(.sharpenAmount, labelOverride: "Amount")
                    detailSliderRow(.sharpenRadius, labelOverride: "Radius (px)")
                    detailSliderRow(.sharpenThreshold, labelOverride: "Threshold")
                }
            }

            // Grain smoothing & Chroma smoothing
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("NOISE & GRAIN SMOOTHING")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .tracking(0.8)
                        .foregroundStyle(p.inkSecondary)
                    detailSliderRow(.grainSmooth)
                    detailSliderRow(.chromaSmooth)
                }
            }

            Text("Check edges at 1:1. Sharpening and smoothing leave film development and the grain seed unchanged.")
                .font(.system(size: 11))
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detailSliderRow(_ control: ScanControl, labelOverride: String? = nil) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let val = liveDraft.value(for: control)
        let changed = abs(draft.value(for: control) - control.resetValue) > 1e-6
        let selectedOnStrip = activeControl == control
        let title = labelOverride ?? control.title
        return VStack(spacing: 2) {
            HStack(spacing: 6) {
                Button {
                    audition = nil
                    macroAudition = nil
                    activeControl = control
                } label: {
                    HStack(spacing: 5) {
                        if selectedOnStrip {
                            Circle().fill(p.coral).frame(width: 5, height: 5)
                        }
                        Text(title)
                            .font(.system(size: 12.5, weight: selectedOnStrip ? .semibold : .regular))
                            .foregroundStyle(selectedOnStrip ? p.ink : p.inkSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-detail-select-\(control.rawValue)")
                .accessibilityHint("Load \(control.title) on the five-stop visual strip")

                Spacer(minLength: 4)

                Button { activeControl = control; precisionControl = control } label: {
                    Text(control.format(val))
                        .font(.system(size: 11.5, weight: changed ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(changed ? p.coral : p.inkSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.6))
                }
                .accessibilityLabel("Enter numeric \(control.title), currently \(control.format(val))")

                if changed {
                    Button { resetControl(control) } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.inkSecondary)
                            .frame(width: 24, height: 24)
                    }
                    .accessibilityLabel("Reset \(control.title)")
                }
            }
            CalibratedScale(
                value: val,
                range: control.low...control.high,
                defaultValue: control.resetValue,
                step: control.fineStep,
                majorCount: 4,
                minorPerMajor: 10,
                height: 32,
                focused: selectedOnStrip,
                onPreview: { nextVal in
                    if activeControl != control { activeControl = control }
                    macroAudition = draft.with(nextVal, for: control)
                },
                onCommit: {
                    if let pending = macroAudition {
                        commit(pending, recenter: activeControl == control, source: .manual(control))
                    }
                },
                onCancel: {
                    macroAudition = nil
                }
            )
            .accessibilityIdentifier("scan-slider-\(control.rawValue)")
            .accessibilityLabel(control.title)
            .accessibilityValue(control.format(val))
        }
    }

    // MARK: - Milestone 5: Inspect Tab (Scopes, Neutral Surround, Movable Native Loupe)

    private func inspectSection(compact: Bool) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let scopeTag = baseEdit.crop == nil ? "Frame" : "Crop"
        let statusTag = scopesData?.statusLabel ?? (isAdjusting ? "Draft" : "Settled")

        return VStack(alignment: .leading, spacing: 12) {
            // 1. Live Scopes toggle + quick kind selector
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        SectionCaption("Scopes")
                        Spacer()
                        Button { toggleScopes() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: showScopes ? "chart.bar.fill" : "chart.bar")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(showScopes ? p.signal : p.inkSecondary)
                                Text(showScopes ? "Visible" : "Show Scopes")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(showScopes ? p.invInk : p.ink)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(showScopes ? p.invBg : p.elevated,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(showScopes ? p.signal : p.line, lineWidth: 0.75))
                        }
                        .accessibilityIdentifier("scan-scopes-toggle")
                        .accessibilityAddTraits(showScopes ? .isSelected : [])
                    }

                    Text("Output · sRGB · \(scopeTag) · \(statusTag)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(p.inkSecondary)

                    if showScopes && !showingOutputs { scopesPanel }

                    if let s = scopesData, showScopes {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("COLOR BY BRIGHTNESS (Cb / Cr)")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(p.inkSecondary)
                            HStack(spacing: 6) {
                                scopeZoneBadge("Sh", cb: s.shadowCast.cb, cr: s.shadowCast.cr, palette: p)
                                scopeZoneBadge("Mid", cb: s.midtoneCast.cb, cr: s.midtoneCast.cr, palette: p)
                                scopeZoneBadge("Hi", cb: s.highlightCast.cb, cr: s.highlightCast.cr, palette: p)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }

            // 2. Neutral Surround selector (Dark | Mid-gray | Light)
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        SectionCaption("Surround")
                        Spacer()
                        Text("Viewing matte only")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.inkSecondary)
                    }

                    HStack(spacing: 6) {
                        ForEach(ScanSurround.allCases) { option in
                            let selected = surround == option
                            Button { surround = option } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(option.backgroundColor)
                                        .frame(width: 14, height: 14)
                                        .overlay(Circle().strokeBorder(p.lineStrong, lineWidth: 0.9))
                                    Text(option.rawValue)
                                        .font(.system(size: compact ? 11.5 : 12, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? p.ink : p.inkSecondary)
                                        .lineLimit(1).minimumScaleFactor(0.85)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .padding(.horizontal, 6)
                                .background(selected ? p.elevated : p.bg.opacity(0.45),
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(selected ? p.signal : p.line,
                                                  lineWidth: selected ? 1.2 : 0.7))
                            }
                            .accessibilityIdentifier("scan-surround-\(option.rawValue.lowercased())")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }

            // 3. Movable Native Loupe toggle & controls
            OpticalCard(padding: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        SectionCaption("Movable Native Loupe")
                        Spacer()
                        Button { loupeEnabled.toggle() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: loupeEnabled ? "magnifyingglass.circle.fill" : "magnifyingglass.circle")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(loupeEnabled ? p.signal : p.inkSecondary)
                                Text(loupeEnabled ? "Active" : "Enable")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(loupeEnabled ? p.invInk : p.ink)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(loupeEnabled ? p.invBg : p.elevated,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(loupeEnabled ? p.signal : p.line, lineWidth: 0.75))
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
                                            .foregroundStyle(sel ? p.invInk : p.inkSecondary)
                                            .padding(.horizontal, 10).frame(height: 28)
                                            .background(sel ? p.invBg : Color.clear,
                                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    }
                                    .accessibilityIdentifier("scan-loupe-power-\(title)")
                                }
                            }
                            .padding(2)
                            .background(p.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.65))

                            Text(String(format: "X %.0f%% · Y %.0f%%", loupePoint.x * 100, loupePoint.y * 100))
                                .font(.system(size: 10.5, design: .monospaced).monospacedDigit())
                                .foregroundStyle(p.inkSecondary)

                            Spacer()

                            Button("Center") {
                                loupePoint = CGPoint(x: 0.5, y: 0.5)
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.inkSecondary)
                            .accessibilityIdentifier("scan-loupe-center")
                        }
                    }

                    Text("Drag the loupe across the photograph for native 1:1 detail. Retains position across edits and never affects exports.")
                        .font(.system(size: 11))
                        .foregroundStyle(p.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func scopeZoneBadge(_ label: String, cb: Double, cr: Double, palette p: OpticalPalette) -> some View {
        let shifted = hypot(cb, cr) > 0.025
        return VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(shifted ? p.signal : p.inkSecondary)
            Text(String(format: "%+.2f / %+.2f", cb, cr))
                .font(.system(size: 9.5, design: .monospaced).monospacedDigit())
                .foregroundStyle(shifted ? p.ink : p.inkSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.elevated, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(p.line, lineWidth: 0.6))
    }
}

// MARK: - Live Tonal Color Weight Curve Plot (uses ScanMath.tonalWeights)

private struct ScanTonalWeightPlot: View {
    let finish: ScanFinish
    let activeZone: ScanColorZone
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        Canvas { ctx, size in
            let p = OpticalPalette(lightTable: lightTable)
            let inset: CGFloat = 5
            let w = max(1, size.width - inset * 2)
            let h = max(1, size.height - inset * 2)
            let rect = CGRect(x: inset, y: inset, width: w, height: h)

            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6),
                     with: .color(p.elevated))
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6),
                       with: .color(p.line), lineWidth: 0.7)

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
            let blue = p.blueRay
            let green = p.greenRay
            let gold = p.signal
            ctx.stroke(pSh, with: .color(blue.opacity(activeZone == .shadows ? 1.0 : 0.45)),
                       lineWidth: activeZone == .shadows ? 1.8 : 1.0)
            ctx.stroke(pMid, with: .color(green.opacity(activeZone == .midtones ? 1.0 : 0.45)),
                       lineWidth: activeZone == .midtones ? 1.8 : 1.0)
            ctx.stroke(pHi, with: .color(gold.opacity(activeZone == .highlights ? 1.0 : 0.45)),
                       lineWidth: activeZone == .highlights ? 1.8 : 1.0)

            // Vertical markers for shadow_end and highlight_start
            let sx = rect.minX + w * CGFloat(finish.shadow_end)
            let hx = rect.minX + w * CGFloat(finish.highlight_start)
            var m1 = Path(); m1.move(to: CGPoint(x: sx, y: rect.minY)); m1.addLine(to: CGPoint(x: sx, y: rect.maxY))
            var m2 = Path(); m2.move(to: CGPoint(x: hx, y: rect.minY)); m2.addLine(to: CGPoint(x: hx, y: rect.maxY))
            ctx.stroke(m1, with: .color(blue.opacity(0.55)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
            ctx.stroke(m2, with: .color(gold.opacity(0.55)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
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
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        Canvas { ctx, size in
            let p = OpticalPalette(lightTable: lightTable)
            let inset: CGFloat = 6
            let w = max(1, size.width - inset * 2)
            let h = max(1, size.height - inset * 2)
            let rect = CGRect(x: inset, y: inset, width: w, height: h)

            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 7),
                     with: .color(p.surface))
            ctx.stroke(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 7),
                       with: .color(p.line), lineWidth: 0.75)

            // Quarter grid
            for q in [0.25, 0.5, 0.75] {
                let gx = rect.minX + w * q
                let gy = rect.minY + h * q
                var v = Path()
                v.move(to: CGPoint(x: gx, y: rect.minY))
                v.addLine(to: CGPoint(x: gx, y: rect.maxY))
                ctx.stroke(v, with: .color(p.line), lineWidth: 0.55)
                var hz = Path()
                hz.move(to: CGPoint(x: rect.minX, y: gy))
                hz.addLine(to: CGPoint(x: rect.maxX, y: gy))
                ctx.stroke(hz, with: .color(p.line), lineWidth: 0.55)
            }

            // Diagonal identity line
            var diag = Path()
            diag.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            diag.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            ctx.stroke(diag, with: .color(p.ink.opacity(0.22)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

            // Input clipping markers (vertical)
            if finish.black_clip > 0 {
                let bx = rect.minX + w * CGFloat(min(1.0, finish.black_clip * 0.01))
                var bp = Path()
                bp.move(to: CGPoint(x: bx, y: rect.minY))
                bp.addLine(to: CGPoint(x: bx, y: rect.maxY))
                ctx.stroke(bp, with: .color(p.blueRay.opacity(0.8)), lineWidth: 0.85)
            }
            if finish.white_clip < 100 {
                let wx = rect.minX + w * CGFloat(min(1.0, finish.white_clip * 0.01))
                var wp = Path()
                wp.move(to: CGPoint(x: wx, y: rect.minY))
                wp.addLine(to: CGPoint(x: wx, y: rect.maxY))
                ctx.stroke(wp, with: .color(p.redRay.opacity(0.85)), lineWidth: 0.85)
            }

            // Output floor / ceiling markers (horizontal)
            if finish.blacks > 0 {
                let by = rect.maxY - h * CGFloat(min(1.0, finish.blacks * 0.01))
                var fp = Path()
                fp.move(to: CGPoint(x: rect.minX, y: by))
                fp.addLine(to: CGPoint(x: rect.maxX, y: by))
                ctx.stroke(fp, with: .color(p.ink.opacity(0.32)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
            }
            if finish.whites < 100 {
                let wy = rect.maxY - h * CGFloat(min(1.0, finish.whites * 0.01))
                var cp = Path()
                cp.move(to: CGPoint(x: rect.minX, y: wy))
                cp.addLine(to: CGPoint(x: rect.maxX, y: wy))
                ctx.stroke(cp, with: .color(p.ink.opacity(0.32)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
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
            ctx.stroke(curve, with: .color(finish.hasToneCurve ? p.signal : p.ink.opacity(0.85)), lineWidth: 1.7)

            // 18% gray contrast pivot indicator
            let py = min(1.0, max(0.0, ScanMath.evalToneCurve(0.18, finish)))
            let pivotPt = CGPoint(x: rect.minX + w * 0.18, y: rect.maxY - h * CGFloat(py))
            ctx.fill(Path(ellipseIn: CGRect(x: pivotPt.x - 2.5, y: pivotPt.y - 2.5, width: 5, height: 5)),
                     with: .color(p.ink))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Finish tone curve")
        .accessibilityValue(finish.hasToneCurve ? "Modified tone curve" : "Linear identity tone curve")
    }
}

// MARK: - Linked detail previews and rulers

/// The brackets on the canvas and both rows of previews must use the same crop.
private struct ScanTiles {
    let width: CGFloat
    let paired: Bool
    var tileWidth: CGFloat { max(44, (width - 12) / 5) }
    var height: CGFloat { min(paired ? 126 : 92, max(54, tileWidth * (paired ? 0.9 : 0.62))) }
    var cropHeight: CGFloat { paired ? (height - 1) / 2 : height }
    var aspect: CGFloat { tileWidth / cropHeight }
}

private struct ScanVisualScale: View {
    let frame: Frame
    let aspect: CGFloat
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

    @Environment(\.opticalLightTable) private var lightTable
    @GestureState private var sweeping = false
    @GestureState private var adjustingRuler = false
    @GestureState private var scrubbingRange = false

    private var currentValue: Double { draft.value(for: activeControl) }
    private var activeValue: Double { audition ?? liveDraft.value(for: activeControl) }
    private var tiles: ScanTiles { ScanTiles(width: stripWidth, paired: secondaryPoint != nil) }
    private var tileWidth: CGFloat { tiles.tileWidth }
    private var tileHeight: CGFloat { tiles.height }
    private var visibleStops: [Double] {
        let baseCenter = stripCenters[activeControl] ?? activeControl.resetValue
        let center: Double
        if scrubbingRange, let audition {
            center = audition
        } else {
            center = activeControl.alignCenter(baseCenter, for: currentValue)
        }
        return activeControl.stops(around: center, in: draft)
    }

    var body: some View {
        VStack(spacing: 6) {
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

    private var activeControlBar: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let changed = abs(draft.value(for: activeControl) - activeControl.resetValue) > 1e-6
        let isAdvanced = ScanControl.toneAdvancedControls.contains(activeControl)
        let isRange = ScanControl.colorRangeControls.contains(activeControl)
        return HStack(spacing: 8) {
            Button { onOpenPrecision(activeControl) } label: {
                HStack(spacing: 6) {
                    if isAdvanced || isRange {
                        Text(isAdvanced ? "ADV" : "RNG")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.invInk)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(p.inkSecondary, in: RoundedRectangle(cornerRadius: 3))
                    }
                    Text(activeControl.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                    Text(activeControl.format(activeValue))
                        .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.coral)
                    Image(systemName: "keyboard")
                        .font(.system(size: 10))
                        .foregroundStyle(p.inkSecondary)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("scan-active-numeric")
            .accessibilityLabel("Enter numeric \(activeControl.title), \(activeControl.format(activeValue))")

            Spacer()

            if let (loWord, hiWord) = activeControl.axisEndLabels, !changed {
                Text("\(loWord) ↔ \(hiWord)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(p.inkSecondary)
            }

            if changed {
                Button { onResetControl(activeControl) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Reset").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(p.inkSecondary)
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
        let subAspect = tiles.aspect
        let primaryCrop = port.crop(point: primaryPoint, tileAspect: subAspect)
        let secondaryCrop = secondaryPoint.map { port.crop(point: $0, tileAspect: subAspect) }

        return HStack(spacing: 3) {
            ForEach(Array(stops.enumerated()), id: \.offset) { i, stop in
                let candidate = draft.with(stop, for: activeControl)
                let candidateEdit = editForScan(candidate)
                let selected = abs(activeValue - stop) < activeControl.fineStep * 0.6
                Group {
                    if let secondaryCrop {
                        VStack(spacing: 1) {
                            PrintView(frame: frame, edit: candidateEdit, crop: primaryCrop, secondary: true)
                                .frame(width: tileWidth, height: tiles.cropHeight)
                                .clipped()
                                .overlay(alignment: .topLeading) {
                                    Text("1").font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 3).padding(.vertical, 1)
                                        .background(.black.opacity(0.65)).foregroundStyle(.white)
                                }
                            PrintView(frame: frame, edit: candidateEdit, crop: secondaryCrop, secondary: true)
                                .frame(width: tileWidth, height: tiles.cropHeight)
                                .clipped()
                                .overlay(alignment: .topTrailing) {
                                    Text("2").font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 3).padding(.vertical, 1)
                                        .background(.black.opacity(0.65)).foregroundStyle(FilmIdentity.signal)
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
        let p = OpticalPalette(lightTable: lightTable)
        let next = activeControl.clamp(currentValue + direction * activeControl.stripStep)
        let enabled = abs(next - currentValue) > 1e-6
        return Button {
            onCommit(next, false)
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? p.inkSecondary : p.inkTertiary.opacity(0.45))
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
            let p = OpticalPalette(lightTable: lightTable)
            let minor = travel / 40
            if hasMoreLeft {
                for j in 1...2 {
                    let cx = left - CGFloat(j) * minor * 2
                    if cx > 24 {
                        ctx.fill(Path(CGRect(x: cx - 0.5, y: 8, width: 1, height: 5.5)),
                                 with: .color(p.ink.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            if hasMoreRight {
                for j in 1...2 {
                    let cx = left + travel + CGFloat(j) * minor * 2
                    if cx < stripWidth - 24 {
                        ctx.fill(Path(CGRect(x: cx - 0.5, y: 8, width: 1, height: 5.5)),
                                 with: .color(p.ink.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            for i in 0...40 {
                let pos = left + travel * CGFloat(i) / 40
                let major = i.isMultiple(of: 10)
                let endStop = (i == 0 && !hasMoreLeft) || (i == 40 && !hasMoreRight)
                let h: CGFloat = major ? 12 : (i.isMultiple(of: 5) ? 8.5 : 5)
                ctx.fill(Path(CGRect(x: pos - (endStop ? 1 : 0.5), y: 8, width: endStop ? 2 : 1, height: h)),
                         with: .color(p.ink.opacity(major ? 0.90 : 0.42)))
                if major {
                    let stop = stops[i / 10]
                    let selected = abs(stop - activeValue) < activeControl.fineStep * 0.6
                    let text = Text(activeControl.format(stop, compact: true))
                        .font(.system(size: compact ? 10.5 : 11.5, weight: selected ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(selected ? p.ink : p.inkSecondary)
                    ctx.draw(text, at: CGPoint(x: pos, y: 31))
                }
            }
            FilmIdentity.drawIndex(in: &ctx, x: x, color: p.signal)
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
            let p = OpticalPalette(lightTable: lightTable)
            let midY = size.height * 0.5
            let endColor = p.ink.opacity(scrubbingRange ? 0.86 : 0.54)
            let font = Font.system(size: compact ? 9.5 : 10.5, design: .monospaced)
            ctx.draw(Text(leftLabel).font(font).foregroundStyle(endColor),
                     at: CGPoint(x: inset - 6, y: midY), anchor: .trailing)
            ctx.draw(Text(rightLabel).font(font).foregroundStyle(endColor),
                     at: CGPoint(x: size.width - inset + 6, y: midY), anchor: .leading)

            ctx.fill(Path(CGRect(x: inset, y: midY - 0.5, width: railWidth, height: 1)),
                     with: .color(p.ink.opacity(scrubbingRange ? 0.30 : 0.18)))

            let steps = Int((span / activeControl.stripStep).rounded())
            if steps > 0 && steps <= 24 {
                for i in 0...steps {
                    let v = activeControl.low + Double(i) * activeControl.stripStep
                    let x = pos(v)
                    let isReset = abs(v - activeControl.resetValue) < 1e-6
                    let tickH: CGFloat = isReset ? 9 : 4.5
                    ctx.fill(Path(CGRect(x: x - 0.5, y: midY - tickH / 2, width: 1, height: tickH)),
                             with: .color(p.ink.opacity(isReset ? 0.55 : 0.22)))
                }
            }

            let x0 = pos(stops[0]), x1 = pos(stops[4])
            let rect = CGRect(x: x0, y: midY - 6, width: max(8, x1 - x0), height: 12)
            ctx.fill(Path(rect), with: .color(p.ink.opacity(scrubbingRange ? 0.18 : 0.11)))
            ctx.stroke(Path(rect), with: .color(p.ink.opacity(scrubbingRange ? 0.80 : 0.50)), lineWidth: 1)

            let mx = pos(activeValue)
            ctx.fill(Path(CGRect(x: mx - 1.5, y: midY - 7, width: 3, height: 14)),
                     with: .color(p.coral))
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
    @Environment(\.opticalLightTable) private var lightTable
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
        let p = OpticalPalette(lightTable: lightTable)
        ToolPanel(width: 360) {
            VStack(spacing: 12) {
                HStack {
                    PanelHeading(title: control.title,
                                 caption: control.unit.isEmpty ? "Post-development \(control.group.lowercased())"
                                                               : "Post-development (\(control.unit))")
                    OpticalPrimaryButton(title: "Apply", disabled: numeric == nil, height: 34) { apply() }
                        .accessibilityIdentifier("scan-precision-apply")
                }
                HStack {
                    stepButton(-1, palette: p)
                    TextField("Value", text: Binding(get: { entry }, set: { edited = true; entry = $0 }))
                        .font(.system(size: 32, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.ink)
                        .multilineTextAlignment(.center)
                        .keyboardType(.numbersAndPunctuation)
                        .submitLabel(.done).onSubmit { apply() }
                    stepButton(1, palette: p)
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
                        .font(.footnote).foregroundStyle(p.signal)
                }
                HStack {
                    Button("Reset") {
                        onReset()
                        dismiss()
                    }
                    .foregroundStyle(p.signal)
                    .frame(minHeight: 44)
                    .disabled(abs(committed - control.resetValue) < 1e-6)
                    Spacer()
                    Text("Step  \(control.format(control.fineStep, compact: true))")
                        .monospacedDigit().foregroundStyle(p.inkSecondary)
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

    private func stepButton(_ direction: Double, palette p: OpticalPalette) -> some View {
        Button {
            set((numeric ?? committed) + direction * control.fineStep)
        } label: {
            Image(systemName: direction > 0 ? "plus" : "minus")
                .foregroundStyle(p.ink)
                .frame(width: 48, height: 48)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
        }
        .accessibilityIdentifier(direction > 0 ? "scan-precision-increase" : "scan-precision-decrease")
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
                                .accessibilityLabel("Finish comparison divider")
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
            .onChange(of: zoom.showingPixels) { _, showing in
                if showing { zoom.actual(primaryPoint, port: port, pixels: printSize.width, scale: displayScale) }
            }
            .onChange(of: proxy.size, initial: true) { _, next in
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
                .foregroundStyle(FilmIdentity.signal)
            Text("Tap neutral surface")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
            Button("Cancel") { onCancelSampling() }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(FilmIdentity.signal)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.80), in: Capsule())
        .overlay(Capsule().strokeBorder(FilmIdentity.signal, lineWidth: 0.9))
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
                    Circle().fill(FilmIdentity.signal).frame(width: 6.5, height: 6.5)
                    Text("Hi").font(.system(size: 10.5)).foregroundStyle(.white)
                }
            }
            Button("Hide") { onClearTonalMask() }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(FilmIdentity.signal)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.76), in: Capsule())
        .overlay(Capsule().strokeBorder(FilmIdentity.signal.opacity(0.6), lineWidth: 0.75))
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
        .overlay(Capsule().strokeBorder(FilmIdentity.signal.opacity(0.6), lineWidth: 0.75))
    }

    private func pill(_ title: String, accent: Bool) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(accent ? FilmIdentity.signal : .white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.black.opacity(0.68), in: Capsule())
            .overlay(Capsule().strokeBorder(accent ? FilmIdentity.signal.opacity(0.6) : Color.white.opacity(0.22), lineWidth: 0.75))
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
            context.stroke(corners, with: .color(FilmIdentity.signal), lineWidth: 1.8)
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
                    .strokeBorder(FilmIdentity.signal, lineWidth: 1.5)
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
                        Circle().fill(FilmIdentity.signal).frame(width: 5, height: 5)
                    }
                    Text(badgeLabel)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isNativeReady ? FilmIdentity.signal : .white)
                }
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(.black.opacity(0.76), in: Capsule())
                .padding(.bottom, 7)
                .accessibilityIdentifier("scan-loupe-badge")
            }
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isDragging ? FilmIdentity.signal : Color.white.opacity(0.82), lineWidth: isDragging ? 2.2 : 1.4))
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
