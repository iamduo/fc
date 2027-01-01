import AppKit
import SwiftUI

/// Isolated draft session for the Mac Finish workspace.
/// Previews never mutate Studio.edit or committed undo history until Apply.
@MainActor
final class ScanSession: ObservableObject {
    @Published var draft: ScanFinish
    @Published var tab: ScanTab = .tone
    @Published var activeControl: ScanControl = .exposure
    @Published var comparison: ScanComparisonMode = .adjusted
    @Published var wipeBaseline: String = "original" // "original" or "lightbox"
    @Published var wipeSplit: Double = 0.5
    @Published var bypassHeld = false
    @Published var clippingHeld = false
    @Published var clippingStats = ScanClippingStats()
    @Published var showAdvancedTone = false
    @Published var selectedProfile: ScanToneProfile? = nil
    @Published var profileStrength: Double = 1.0
    @Published var selectedColorTreatment: ScanColorTreatment? = nil
    @Published var colorStrength: Double = 1.0
    @Published var activeColorZone: ScanColorZone = .shadows
    @Published var maskPreviewZone: String? = nil
    @Published var samplingNeutral = false {
        didSet { if !samplingNeutral { sampleTask?.cancel() } }
    }
    @Published var neutralSample: ScanNeutralSample? = nil
    @Published var balanceSuggestion: ScanBalanceSuggestion? = nil
    @Published var balanceProofs: [NSImage] = []
    @Published var showSuggestSheet = false
    @Published var showOutputsGrid = false
    @Published var outputCompareMode: ScanOutputCompareMode = .same
    @Published var outputLinkedDetail = false
    @Published var draftOutputCode: String
    @Published var draftPerOutput: [String: ScanFinish]
    @Published var outputImages: [NSImage] = []
    @Published var outputMeta: [Object] = []
    @Published var showScopes = false
    @Published var scopeKind: ScanScopeKind = .histogram
    @Published var scopesData: ScanScopesData? = nil
    @Published var surround: ScanSurround = .dark
    @Published var loupeActive = false {
        didSet {
            if !loupeActive {
                loupeTask?.cancel()
                loupeImage = nil
                loupeLoading = false
            }
        }
    }
    @Published var loupePoint = CGPoint(x: 0.5, y: 0.5)
    @Published var loupeImage: NSImage? = nil
    @Published var loupeLoading = false
    @Published var fadeMacro: Double = 0.0
    @Published var glowMacro: Double = 0.0
    @Published var secondaryPoint: CGPoint? = nil
    @Published var inspecting1to1 = false {
        didSet {
            if !inspecting1to1 {
                detailTask?.cancel()
                detailImage = nil
            }
        }
    }
    @Published var detailImage: NSImage? = nil
    @Published private(set) var detailBypassed = false
    @Published var mainImage: NSImage? = nil
    @Published var clippingImage: NSImage? = nil
    @Published var maskImage: NSImage? = nil
    @Published var originalImage: NSImage? = nil
    @Published var lightboxImage: NSImage? = nil
    @Published var stripItems: [ProofItem] = []
    @Published var hoveredStop: Int? = nil
    @Published var windowCenters: [ScanControl: Double] = [:]
    @Published private var pendingRenders = 0
    var busy: Bool { pendingRenders > 0 }
    @Published var error = ""
    @Published var activePreset: FinishPreset? = nil
    @Published var presetStrength: Double = 1.0
    @Published var includePresetOutput = false
    @Published var showPresetsSheet = false
    @Published var personalDefaultNotice: String? = nil
    @Published var showPinnedComparison = false

    let entryFinish: ScanFinish
    let entryOutputCode: String
    let isReversal: Bool
    let isNegative: Bool
    let nativeOutputCode: String
    var outputLabel: String {
        if isReversal { return "\(stockDisplayName) · Lab Scan" }
        let title = NegativeOutputCode(rawValue: draftOutputCode)?.title ?? draftOutputCode
        return "\(stockDisplayName) · \(title)"
    }
    private let stockDisplayName: String
    private var profileEntry: ScanFinish
    private var colorEntry: ScanFinish
    private var fadeEntry: ScanFinish
    private var glowEntry: ScanFinish
    private var presetEntry: ScanFinish
    private var presetEntryOutputCode: String
    private let entryOutputs: [String: ScanFinish]
    private var outputHistory: [String: (past: [ScanFinish], future: [ScanFinish])] = [:]
    private var past: [ScanFinish] = []
    private var future: [ScanFinish] = []
    private var dragRecorded = false
    private var baselineTask: Task<Void, Never>?
    private var sampleTask: Task<Void, Never>?
    private var suggestionTask: Task<Void, Never>?
    private var mainTask: Task<Void, Never>?
    private var stripTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    private var outputsTask: Task<Void, Never>?
    private var loupeTask: Task<Void, Never>?

    init(studio: Studio, initialDraft: ScanFinish? = nil, initialGrid: Bool = false) {
        let existing = studio.edit.scanForScanWorkspace()
        let outCode = studio.edit.material == "reversal" ? "lab_scan" : studio.edit.scanOutputID
        let comparingOutputs = initialGrid && studio.edit.material == "negative"
        var startDraft = initialDraft ?? existing
        var appliedDefault: FinishPreset? = nil
        // Output → Compare Outputs must open the saved render of each output.
        // A personal default is offered only when entering Finish to edit.
        if !comparingOutputs && initialDraft == nil && existing.isIdentity,
           let def = studio.presetLibrary.personalDefault,
           def.supportsOutput(outCode) {
            startDraft = def.apply(to: .identity, strength: 1.0)
            appliedDefault = def
        }
        self.entryFinish = existing
        self.draft = startDraft
        self.profileEntry = startDraft
        self.colorEntry = startDraft
        self.fadeEntry = startDraft
        self.glowEntry = startDraft
        self.presetEntry = existing
        self.presetEntryOutputCode = outCode
        self.activePreset = appliedDefault
        self.personalDefaultNotice = appliedDefault?.name
        self.isReversal = studio.edit.material == "reversal"
        self.isNegative = studio.edit.material == "negative"
        self.showOutputsGrid = comparingOutputs
        self.outputCompareMode = comparingOutputs ? .saved : .same
        self.stockDisplayName = studio.edit.stockName
        self.nativeOutputCode = studio.edit.defaultPaper ?? "endura"
        self.entryOutputCode = outCode
        self.draftOutputCode = outCode
        var map: [String: ScanFinish] = [:]
        if isNegative {
            let prefix = "\(studio.edit.scanStockKey)::"
            for (k, v) in (studio.edit.scans ?? [:]) where k.hasPrefix(prefix) {
                map[String(k.dropFirst(prefix.count))] = v
            }
            if !existing.isIdentity { map[outCode] = existing }
        }
        self.entryOutputs = map
        self.draftPerOutput = map
        for c in ScanControl.allCases {
            windowCenters[c] = c.alignCenter(c.resetValue, for: startDraft.value(for: c))
        }
    }

    var isActivePresetModified: Bool {
        guard let p = activePreset else { return false }
        return p.isModified(in: draft, relativeTo: presetEntry, strength: presetStrength)
    }

    func selectFinishPreset(_ preset: FinishPreset, studio: Studio) {
        if activePreset == nil {
            presetEntry = draft
            presetEntryOutputCode = draftOutputCode
        }
        activePreset = preset
        presetStrength = 1.0
        includePresetOutput = false
        personalDefaultNotice = nil
        applyDraftTransition(preset.apply(to: presetEntry, strength: 1.0), grouped: false)
    }

    func setPresetStrength(_ strength: Double, grouped: Bool = true) {
        guard let preset = activePreset else { return }
        presetStrength = max(0.0, min(1.0, strength))
        applyDraftTransition(preset.apply(to: presetEntry, strength: presetStrength), grouped: grouped)
    }

    func setIncludePresetOutput(_ include: Bool, studio: Studio) {
        guard let preset = activePreset, isNegative else { return }
        let targetOutput = include ? (preset.preferred_output ?? presetEntryOutputCode) : presetEntryOutputCode
        guard NegativeOutputCode(rawValue: targetOutput) != nil else { return }
        if targetOutput != draftOutputCode {
            let strength = presetStrength
            let originalOutput = presetEntryOutputCode
            // Preview the preset against each paper's own unmodified values.
            draft = presetEntry
            selectNegativeOutput(targetOutput, studio: studio, preset: preset, strength: strength)
            presetEntryOutputCode = originalOutput
        }
        includePresetOutput = include
    }

    func reloadActivePreset() {
        guard let preset = activePreset else { return }
        applyDraftTransition(preset.apply(to: presetEntry, strength: presetStrength), grouped: false)
    }

    func syncUpdatedPreset(_ preset: FinishPreset) {
        activePreset = preset
        presetEntry = draft
        presetStrength = 1.0
    }

    func clearActivePreset() {
        guard activePreset != nil else { return }
        let restored = presetEntry
        activePreset = nil
        presetStrength = 1.0
        includePresetOutput = false
        personalDefaultNotice = nil
        applyDraftTransition(restored, grouped: false)
    }

    func detachActivePresetWithoutReverting() {
        activePreset = nil
        presetStrength = 1.0
        includePresetOutput = false
        personalDefaultNotice = nil
    }

    var resolvedOutputDrafts: [String: ScanFinish] {
        guard isNegative else { return [:] }
        var map = draftPerOutput.filter { !$0.value.isIdentity }
        map[draftOutputCode] = draft.isIdentity ? nil : draft
        return map
    }

    func selectNegativeOutput(_ code: String, studio: Studio, preset: FinishPreset? = nil, strength: Double = 1) {
        guard isNegative, NegativeOutputCode(rawValue: code) != nil, code != draftOutputCode else { return }
        // Keep inactive range/radius choices while switching papers, even if
        // they do not yet contribute a visible finish to a saved recipe.
        draftPerOutput[draftOutputCode] = draft == .identity ? nil : draft
        outputHistory[draftOutputCode] = (past, future)
        draftOutputCode = code
        past = outputHistory[code]?.past ?? []
        future = outputHistory[code]?.future ?? []
        dragRecorded = false
        let restored = draftPerOutput[code] ?? .identity
        draft = restored
        profileEntry = restored
        colorEntry = restored
        selectedProfile = nil
        selectedColorTreatment = nil
        fadeMacro = 0
        glowMacro = 0
        detachActivePresetWithoutReverting()
        if let preset {
            presetEntry = restored
            activePreset = preset
            setPresetStrength(strength, grouped: false)
        }
        for c in ScanControl.allCases {
            windowCenters[c] = c.alignCenter(c.resetValue, for: draft.value(for: c))
        }

        sampleTask?.cancel()
        suggestionTask?.cancel()
        detailTask?.cancel()
        loupeTask?.cancel()
        samplingNeutral = false
        neutralSample = nil
        balanceSuggestion = nil
        showSuggestSheet = false
        mainImage = nil
        detailImage = nil
        loupeImage = nil
        clippingImage = nil
        maskImage = nil
        scopesData = nil
        hoveredStop = nil
        loadInitial(studio: studio)
        refreshStrip(studio: studio)
        if showOutputsGrid { refreshOutputsGrid(studio: studio) }
        if loupeActive { refreshLoupe(studio: studio) }
    }

    func refreshOutputsGrid(studio: Studio) {
        guard isNegative else { return }
        outputsTask?.cancel()
        let saved = resolvedOutputDrafts
        let mode = outputCompareMode
        let current = draft
        outputsTask = Task {
            pendingRenders += 1
            defer { pendingRenders -= 1 }
            do {
                let (meta, imgs) = try await studio.renderNegativeOutputs(
                    compareMode: mode, draftScan: current, savedScans: saved
                )
                if !Task.isCancelled {
                    self.outputMeta = meta
                    self.outputImages = imgs
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var isDirty: Bool {
        isNegative ? draftOutputCode != entryOutputCode || resolvedOutputDrafts != entryOutputs : draft != entryFinish
    }

    var activeCenter: Double {
        windowCenters[activeControl] ?? activeControl.resetValue
    }

    var activeStops: [Double] {
        activeControl.stops(around: activeCenter, in: draft)
    }

    @Published private(set) var isDragging = false

    func setValue(_ value: Double, for control: ScanControl? = nil, grouped: Bool = false) {
        let c = control ?? activeControl
        if grouped && !isDragging { isDragging = true }
        let next = draft.with(value, for: c)
        guard next != draft else { return }
        if !grouped || !dragRecorded {
            past.append(draft)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
            if grouped { dragRecorded = true }
        }
        draft = next
        if !grouped {
            windowCenters[c] = c.alignCenter(windowCenters[c] ?? c.resetValue, for: draft.value(for: c))
        }
    }

    func endDrag() {
        dragRecorded = false
        if isDragging { isDragging = false }
        windowCenters[activeControl] = activeControl.alignCenter(
            windowCenters[activeControl] ?? activeControl.resetValue,
            for: draft.value(for: activeControl)
        )
    }

    func recenterWindow(for control: ScanControl, around value: Double) {
        let half = 2.0 * control.stripStep
        windowCenters[control] = max(control.low + half, min(control.high - half, value))
    }

    func adoptStop(_ index: Int) {
        let stops = activeStops
        guard stops.indices.contains(index) else { return }
        let value = stops[index]
        setValue(value, for: activeControl)
        if index == 0 || index == stops.count - 1 {
            let shifted = stops[2] + (index == 0 ? -activeControl.stripStep : activeControl.stripStep)
            recenterWindow(for: activeControl, around: shifted)
        }
    }

    func resetControl(_ control: ScanControl) {
        setValue(control.resetValue, for: control)
    }

    private func clearToneSelection() {
        selectedProfile = nil
        fadeMacro = 0
        glowMacro = 0
    }

    func resetGroup(_ tab: ScanTab) {
        var next = draft
        switch tab {
        case .tone:
            clearToneSelection()
            next.resetTone()
        case .color:
            selectedColorTreatment = nil
            next.resetColor()
        case .detail: next.resetDetail()
        case .inspect: return
        }
        guard next != draft else { return }
        past.append(draft)
        if past.count > 100 { past.removeFirst() }
        future.removeAll()
        draft = next
        recenterWindow(for: activeControl, around: draft.value(for: activeControl))
    }

    func resetAll() {
        clearToneSelection()
        selectedColorTreatment = nil
        detachActivePresetWithoutReverting()
        guard draft != .identity else { return }
        past.append(draft)
        if past.count > 100 { past.removeFirst() }
        future.removeAll()
        draft = .identity
        for c in ScanControl.allCases {
            windowCenters[c] = c.alignCenter(c.resetValue, for: c.resetValue)
        }
    }

    func undo() {
        guard let prev = past.popLast() else { return }
        future.append(draft)
        restoreDraft(prev)
    }

    func redo() {
        guard let next = future.popLast() else { return }
        past.append(draft)
        restoreDraft(next)
    }

    private func restoreDraft(_ next: ScanFinish) {
        dragRecorded = false
        // History stores resolved values. A stale linked control must not
        // reapply a different set of values after Undo or Redo.
        if ScanControl.toneFields.contains(where: { $0 != .exposure && draft.value(for: $0) != next.value(for: $0) }) {
            clearToneSelection()
        }
        if ScanControl.colorFields.contains(where: { draft.value(for: $0) != next.value(for: $0) }) {
            selectedColorTreatment = nil
        }
        draft = next
        windowCenters[activeControl] = activeControl.alignCenter(activeCenter, for: draft.value(for: activeControl))
    }

    func applyDetailPreset(_ preset: ScanDetailPreset) {
        applyDraftTransition(preset.apply(to: draft), grouped: false)
    }

    func refreshLoupe(studio: Studio) {
        guard loupeActive else { return }
        loupeTask?.cancel()
        let currentDraft = draft
        let bypass = bypassHeld
        let pt = loupePoint
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        let pOverride: String? = isNegative ? draftOutputCode : nil
        loupeLoading = true
        loupeTask = Task {
            do {
                let tile = try await studio.renderScanDetail(
                    scan: bypass ? nil : currentDraft,
                    slideViewOverride: viewOverride,
                    paperOverride: pOverride,
                    point: pt, viewport: CGSize(width: 240, height: 240), bypass: bypass, loupe: true
                )
                if !Task.isCancelled {
                    self.loupeImage = tile
                    self.loupeLoading = false
                }
            } catch {
                if !Task.isCancelled {
                    self.loupeLoading = false
                    self.loupeImage = nil
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func cancelTasks() {
        baselineTask?.cancel()
        sampleTask?.cancel()
        suggestionTask?.cancel()
        mainTask?.cancel()
        stripTask?.cancel()
        detailTask?.cancel()
        outputsTask?.cancel()
        loupeTask?.cancel()
    }

    // Restore only the fields owned by the selected operation. Using the
    // complete entry edit would silently undo changes made in other tabs.
    private func restoring(_ fields: [WritableKeyPath<ScanFinish, Double>], from entry: ScanFinish) -> ScanFinish {
        var result = draft
        for field in fields { result[keyPath: field] = entry[keyPath: field] }
        return result
    }

    private var toneBase: ScanFinish {
        restoring([\.midtones, \.contrast, \.shadows, \.highlights, \.black_clip, \.white_clip,
                   \.blacks, \.whites, \.shadow_rolloff, \.highlight_rolloff], from: profileEntry)
    }

    private var colorBase: ScanFinish {
        restoring([\.warmth, \.tint, \.saturation, \.shadows_warmth, \.shadows_tint, \.midtones_warmth,
                   \.midtones_tint, \.highlights_warmth, \.highlights_tint, \.shadow_end, \.highlight_start,
                   \.feather], from: colorEntry)
    }

    func selectToneProfile(_ profile: ScanToneProfile) {
        if selectedProfile == nil { profileEntry = draft }
        selectedProfile = profile
        setProfileStrength(1, grouped: false)
    }

    func setProfileStrength(_ strength: Double, grouped: Bool = true) {
        guard let profile = selectedProfile else { return }
        profileStrength = max(0.0, min(1.0, strength))
        fadeMacro = 0
        glowMacro = 0
        applyDraftTransition(profile.apply(to: toneBase, strength: profileStrength), grouped: grouped)
    }

    func resetToneProfile() {
        guard selectedProfile != nil else { return }
        setProfileStrength(0, grouped: false)
        selectedProfile = nil
        profileStrength = 1.0
    }

    func selectColorTreatment(_ treatment: ScanColorTreatment) {
        if selectedColorTreatment == nil { colorEntry = draft }
        selectedColorTreatment = treatment
        setColorStrength(1, grouped: false)
    }

    func setColorStrength(_ strength: Double, grouped: Bool = true) {
        guard let treatment = selectedColorTreatment else { return }
        colorStrength = max(0.0, min(1.0, strength))
        applyDraftTransition(treatment.apply(to: colorBase, strength: colorStrength), grouped: grouped)
    }

    func resetColorTreatment() {
        guard selectedColorTreatment != nil else { return }
        setColorStrength(0, grouped: false)
        selectedColorTreatment = nil
        colorStrength = 1.0
    }

    func applyBalance(warmth: Double, tint: Double) {
        var next = draft
        next.set(warmth, for: .warmth)
        next.set(tint, for: .tint)
        applyDraftTransition(next, grouped: false)
    }

    func sampleNeutral(studio: Studio, at point: CGPoint) {
        sampleTask?.cancel()
        let paper = isNegative ? draftOutputCode : nil
        sampleTask = Task {
            do {
                let result = try await studio.sampleScanNeutral(
                    at: point, slideViewOverride: isReversal ? "lab_scan" : nil, paperOverride: paper)
                guard !Task.isCancelled, samplingNeutral else { return }
                neutralSample = result
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            samplingNeutral = false
        }
    }

    func requestSuggestedBalance(studio: Studio) {
        suggestionTask?.cancel()
        let currentDraft = draft
        let paper = isNegative ? draftOutputCode : nil
        suggestionTask = Task {
            pendingRenders += 1
            defer { pendingRenders -= 1 }
            do {
                let (sug, imgs) = try await studio.suggestScanBalance(
                    scan: currentDraft, slideViewOverride: isReversal ? "lab_scan" : nil, paperOverride: paper
                )
                guard !Task.isCancelled, currentDraft == draft else { return }
                self.balanceSuggestion = sug
                self.balanceProofs = imgs
                self.showSuggestSheet = true
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func setFadeGlow(fade: Double? = nil, glow: Double? = nil, grouped: Bool = true) {
        var base = draft
        if let fade {
            if fadeMacro == 0 { fadeEntry = draft }
            base.blacks = fadeEntry.blacks
            base.black_clip = fadeEntry.black_clip
            base.shadow_rolloff = fadeEntry.shadow_rolloff
            fadeMacro = max(-100, min(100, fade))
        }
        if let glow {
            if glowMacro == 0 { glowEntry = draft }
            base.whites = glowEntry.whites
            base.highlights = glowEntry.highlights
            base.highlight_rolloff = glowEntry.highlight_rolloff
            glowMacro = max(-100, min(100, glow))
        }
        let resolved = ScanFinish.resolvingFadeGlow(from: base, fade: fade == nil ? 0 : fadeMacro,
                                                    glow: glow == nil ? 0 : glowMacro)
        applyDraftTransition(resolved, grouped: grouped)
    }

    private func applyDraftTransition(_ next: ScanFinish, grouped: Bool) {
        guard next != draft else { return }
        if !grouped || !dragRecorded {
            past.append(draft)
            if past.count > 100 { past.removeFirst() }
            future.removeAll()
            if grouped { dragRecorded = true }
        }
        draft = next
    }

    func loadInitial(studio: Studio) {
        refreshMain(studio: studio)
        // Comparison references depend on the paper, never on slider movement.
        // A drag or scope change must not cancel these renders.
        baselineTask?.cancel()
        originalImage = nil
        lightboxImage = nil
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        let paper = isNegative ? draftOutputCode : nil
        baselineTask = Task {
            do {
                let (orig, _, _) = try await studio.renderScanPreview(
                    scan: nil, slideViewOverride: viewOverride, paperOverride: paper, bypass: true, baseline: true
                )
                guard !Task.isCancelled else { return }
                originalImage = orig
                if isReversal {
                    let (box, _, _) = try await studio.renderScanPreview(
                        scan: nil, slideViewOverride: "lightbox", bypass: true, baseline: true
                    )
                    if !Task.isCancelled { lightboxImage = box }
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func refreshMain(studio: Studio, edge: Int = 1160) {
        mainTask?.cancel()
        let currentDraft = draft
        let showClip = clippingHeld
        let maskZone = showClip ? nil : maskPreviewZone
        let wantScopes = showScopes || tab == .inspect
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        let pOverride: String? = isNegative ? draftOutputCode : nil
        mainTask = Task {
            pendingRenders += 1
            defer { pendingRenders -= 1 }
            do {
                let (img, stats, sc) = try await studio.renderScanPreview(
                    scan: currentDraft,
                    slideViewOverride: viewOverride,
                    paperOverride: pOverride,
                    bypass: false,
                    edge: edge,
                    clippingOverlay: showClip,
                    tonalMask: maskZone,
                    includeScopes: wantScopes
                )
                if !Task.isCancelled {
                    if showClip {
                        self.clippingImage = img
                    } else if maskZone != nil {
                        self.maskImage = img
                    } else {
                        self.mainImage = img
                        self.clippingImage = nil
                        self.maskImage = nil
                    }
                    self.clippingStats = stats
                    if let sc { self.scopesData = sc }
                    self.error = ""
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private struct StripKey: Equatable {
        let output: String
        let control: ScanControl
        let stops: [Double]
        let finish: ScanFinish
    }
    private var loadedStrip: StripKey?
    var canonicalStripFinish: ScanFinish {
        draft.with(activeControl.resetValue, for: activeControl)
    }
    private var stripKey: StripKey {
        StripKey(output: draftOutputCode, control: activeControl, stops: activeStops, finish: canonicalStripFinish)
    }
    var stripReady: Bool { loadedStrip == stripKey && stripItems.count == 5 }

    func refreshStrip(studio: Studio) {
        let key = stripKey
        if loadedStrip == key && stripItems.count == 5 { return }
        stripTask?.cancel()
        if loadedStrip?.control != key.control || loadedStrip?.output != key.output {
            stripItems = []
            hoveredStop = nil
        }
        let axis = activeControl
        let stops = activeStops
        let currentDraft = draft
        stripTask = Task {
            do {
                let items = try await studio.scanScaleFrames(
                    axis: axis, stops: stops, scan: currentDraft,
                    slideViewOverride: isReversal ? "lab_scan" : nil,
                    paperOverride: isNegative ? draftOutputCode : nil
                )
                if !Task.isCancelled && key == stripKey {
                    loadedStrip = key
                    self.stripItems = items
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func refreshDetail(studio: Studio, point: CGPoint, viewport: CGSize) {
        detailTask?.cancel()
        guard inspecting1to1 else { detailImage = nil; return }
        let currentDraft = draft
        let bypass = bypassHeld
        detailTask = Task {
            do {
                let tile = try await studio.renderScanDetail(
                    scan: bypass ? nil : currentDraft,
                    slideViewOverride: isReversal ? "lab_scan" : nil,
                    paperOverride: isNegative ? draftOutputCode : nil,
                    point: point, viewport: viewport, bypass: bypass
                )
                guard !Task.isCancelled, inspecting1to1, bypassHeld == bypass, currentDraft == draft else { return }
                detailBypassed = bypass
                detailImage = tile
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

extension ScanSession {
    /// Canvas modes are mutually exclusive. A hidden grid or tile must never
    /// intercept a comparison, eyedropper click, or mask preview.
    func showFrame(_ mode: ScanComparisonMode = .adjusted, studio: Studio? = nil) {
        comparison = mode
        showOutputsGrid = false
        showPinnedComparison = false
        if inspecting1to1 {
            detailTask?.cancel()
            detailTask = nil
            detailImage = nil
            inspecting1to1 = false
        }
        samplingNeutral = false
        maskPreviewZone = nil
        hoveredStop = nil
        if mode != .adjusted { loupeActive = false }
        if let studio, mainImage == nil {
            refreshMain(studio: studio)
        }
    }

    var showsFrame: Bool { !showOutputsGrid && !showPinnedComparison && !inspecting1to1 }

    func showGrid() {
        let open = !showOutputsGrid
        showFrame()
        loupeActive = false
        showOutputsGrid = open
    }

    func setInspecting1to1(_ on: Bool, studio: Studio? = nil) {
        guard inspecting1to1 != on || showOutputsGrid || showPinnedComparison else { return }
        if on {
            comparison = .adjusted
            showOutputsGrid = false
            showPinnedComparison = false
            samplingNeutral = false
            maskPreviewZone = nil
            hoveredStop = nil
            loupeActive = false
            clippingHeld = false
            inspecting1to1 = true
        } else {
            showFrame(.adjusted, studio: studio)
        }
    }

    func toggleDetail(studio: Studio? = nil) {
        setInspecting1to1(!inspecting1to1, studio: studio)
    }
}

struct ScanStudio: View {
    @ObservedObject var m: Studio
    let titleInset: CGFloat
    @StateObject private var s: ScanSession
    @AppStorage("opticalLightTable") private var lightTable = false
    @Environment(\.displayScale) private var displayScale
    @ViewState private var numericControl: ScanControl?
    @ViewState private var numericText = ""
    @ViewState private var canvasPixels = CGSize(width: 1024, height: 768)
    @ViewState private var showRanges = false
    @ViewState private var confirmDiscard = false
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    init(m: Studio, titleInset: CGFloat, initialDraft: ScanFinish? = nil, initialSecondary: CGPoint? = nil,
         initialAdvanced: Bool = false, initialTab: ScanTab = .tone, initialScopes: Bool = false,
         initialGrid: Bool = false, session: ScanSession? = nil) {
        self.m = m
        self.titleInset = titleInset
        self._s = StateObject(wrappedValue: session ?? Self.makeSession(
            m, initialDraft, initialSecondary, initialAdvanced, initialTab, initialScopes, initialGrid))
    }

    private static func makeSession(_ m: Studio, _ draft: ScanFinish?, _ secondary: CGPoint?,
                                    _ advanced: Bool, _ tab: ScanTab, _ scopes: Bool, _ grid: Bool) -> ScanSession {
        let session = ScanSession(studio: m, initialDraft: draft, initialGrid: grid)
        session.secondaryPoint = secondary
        session.showAdvancedTone = advanced
        session.tab = tab
        session.showScopes = scopes
        if tab == .color { session.activeControl = .warmth }
        if tab == .detail { session.activeControl = .sharpenAmount }
        return session
    }

    private var primaryPoint: CGPoint { m.scalePoint ?? CGPoint(x: 0.5, y: 0.5) }
    private var showsStrip: Bool { s.tab != .inspect && !s.showOutputsGrid && !s.showPinnedComparison }
    private var canAudition: Bool {
        s.showsFrame && s.comparison == .adjusted && !s.samplingNeutral && s.maskPreviewZone == nil
    }
    private var displayedImage: NSImage? {
        if s.bypassHeld { return s.originalImage }
        if s.clippingHeld { return s.clippingImage ?? s.mainImage }
        if s.maskPreviewZone != nil { return s.maskImage ?? s.mainImage }
        if canAudition, s.stripReady, let hovered = s.hoveredStop, s.stripItems.indices.contains(hovered) {
            return s.stripItems[hovered].image
        }
        switch s.comparison {
        case .adjusted: return s.mainImage
        case .original: return s.originalImage
        case .lightbox: return s.lightboxImage
        case .wipe: return nil
        }
    }

    var body: some View {
        layout
            .onAppear {
                if m.scalePoint == nil { m.placeScale(primaryPoint) }
                if s.showOutputsGrid { s.refreshOutputsGrid(studio: m) }
                s.loadInitial(studio: m)
                if showsStrip { s.refreshStrip(studio: m) }
            }
            .onDisappear { s.cancelTasks() }
            .onChange(of: s.draft) { _, _ in
                s.refreshMain(studio: m)
                if s.showOutputsGrid { s.refreshOutputsGrid(studio: m) }
                if s.loupeActive { s.refreshLoupe(studio: m) }
                if s.comparison == .original || s.comparison == .lightbox { s.showFrame() }
                refreshTile()
            }
            .onChange(of: s.draftOutputCode) { _, _ in refreshTile() }
            .onChange(of: s.bypassHeld) { _, _ in
                refreshTile()
                if s.loupeActive { s.refreshLoupe(studio: m) }
            }
            .onChange(of: s.clippingHeld) { _, _ in s.refreshMain(studio: m) }
            .onChange(of: s.maskPreviewZone) { _, _ in s.refreshMain(studio: m) }
            .onChange(of: s.showOutputsGrid) { _, on in
                if on { s.refreshOutputsGrid(studio: m) }
            }
            .onChange(of: s.outputCompareMode) { _, _ in
                if s.showOutputsGrid { s.refreshOutputsGrid(studio: m) }
            }
            .onChange(of: m.pinnedProof?.id) { _, id in
                s.showFrame()
                s.loupeActive = false
                s.showPinnedComparison = id != nil
            }
            .onChange(of: s.tab) { _, next in changeTab(next) }
            .onChange(of: s.showAdvancedTone) { _, expanded in
                if !expanded && ScanControl.toneAdvancedControls.contains(s.activeControl) {
                    s.activeControl = .exposure
                }
            }
            .onChange(of: showRanges) { _, expanded in
                if !expanded && ScanControl.colorRangeControls.contains(s.activeControl) {
                    s.activeControl = .warmth
                }
            }
            .onChange(of: s.showScopes) { _, on in if on { s.refreshMain(studio: m) } }
            .onChange(of: s.loupeActive) { _, on in if on { s.refreshLoupe(studio: m) } }
            .onChange(of: s.loupePoint) { _, _ in if s.loupeActive { s.refreshLoupe(studio: m) } }
            .alert("Discard Finish changes?", isPresented: $confirmDiscard) {
                Button("Keep editing", role: .cancel) {}
                Button("Discard", role: .destructive) { cancelAndClose() }
            } message: {
                Text("Changes to all outputs in this draft will be discarded. Saved proofs will stay in Proofs.")
            }
            .sheet(isPresented: $s.showSuggestSheet) { suggestedBalanceSheet.environment(\.opticalLightTable, lightTable) }
            .sheet(isPresented: $s.showPresetsSheet) { ScanPresetsSheet(m: m, s: s).environment(\.opticalLightTable, lightTable) }
            .sheet(isPresented: $m.showProofsSheet) { ProofsHistorySheet(m: m, scan: s).environment(\.opticalLightTable, lightTable) }
    }

    private func refreshTile() {
        s.refreshDetail(studio: m, point: primaryPoint, viewport: canvasPixels)
    }

    private func changeTab(_ next: ScanTab) {
        s.hoveredStop = nil
        s.samplingNeutral = false
        s.maskPreviewZone = nil
        if next != .inspect { s.loupeActive = false }
        switch next {
        case .tone:
            if !ScanControl.toneFields.contains(s.activeControl) { s.activeControl = .exposure }
        case .color:
            if !ScanControl.colorFields.contains(s.activeControl) { s.activeControl = .warmth }
        case .detail:
            if !ScanControl.detailFields.contains(s.activeControl) { s.activeControl = .sharpenAmount }
        case .inspect:
            s.refreshMain(studio: m)
        }
    }

    private struct StripRequest: Equatable {
        let axis: ScanControl
        let stops: [Double]
        let finish: ScanFinish
        let visible: Bool
    }

    private var layout: some View {
        GeometryReader { geo in
            let width = min(364, max(326, geo.size.width * 0.267))
            VStack(spacing: 0) {
                topBar
                divider
                if !s.error.isEmpty {
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                        Text(s.error).lineLimit(2).help(s.error)
                        Spacer()
                        Button("Dismiss") { s.error = "" }
                    }.padding(10).background(p.signal.opacity(0.14))
                }
                HStack(spacing: 0) {
                    stage
                    OpticalHairline(vertical: true)
                    inspector.frame(width: width)
                }
            }
        }
        .frame(minWidth: 1000, minHeight: 680)
        .font(.system(size: 12)).foregroundStyle(p.ink)
        .background(p.bg).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .ignoresSafeArea()
        .onChange(of: StripRequest(axis: s.activeControl, stops: s.activeStops, finish: s.canonicalStripFinish,
                                   visible: showsStrip && !s.isDragging)) { old, next in
            if old.axis != next.axis || old.stops != next.stops || !next.visible { s.hoveredStop = nil }
            if next.visible { s.refreshStrip(studio: m) }
        }
        .onChange(of: s.inspecting1to1) { _, _ in refreshTile() }
        .onChange(of: canvasPixels) { _, _ in refreshTile() }
        .onChange(of: primaryPoint) { _, _ in refreshTile() }
    }

    private var divider: some View { OpticalHairline() }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(EditingStage.finish.rawValue).font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(p.ink)
                    .fixedSize().help("Adjust the digital image after film and output processing.")
                OpticalTag(text: "DIGITAL", highlighted: true)
            }
            if s.isNegative {
                Menu(s.outputLabel) {
                    ForEach(NegativeOutputCode.allCases) { output in
                        Button(output.title) { s.selectNegativeOutput(output.rawValue, studio: m) }
                    }
                }.menuStyle(.borderlessButton).tint(p.inkSecondary).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                    .help("Each output keeps its own finish. Choose Apply to save changes.")
            } else {
                Text(s.outputLabel).foregroundStyle(p.inkSecondary).lineLimit(1).truncationMode(.middle).help(s.outputLabel)
            }
            ProgressView().controlSize(.small).opacity(s.busy ? 1 : 0).accessibilityHidden(!s.busy)
                .accessibilityLabel("Updating preview")
            Spacer(minLength: 0)
            HStack(spacing: 13) {
                OpticalModeToggle(lightTable: $lightTable)
                OpticalHairline(vertical: true).frame(height: 18)
                Button {
                    let guide = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ScanGuide")
                        ?? root.appendingPathComponent("docs/ScanGuide/index.html")
                    if !NSWorkspace.shared.open(guide) { s.error = "Could not open the Finish guide." }
                } label: { Label("Guide", systemImage: "questionmark.circle") }
                .help("Open the illustrated Finish guide")
                Button { s.showPresetsSheet = true } label: {
                    Label(s.isActivePresetModified ? "Presets •" : "Presets", systemImage: "slider.horizontal.3")
                }
                .foregroundStyle(s.activePreset == nil ? p.inkSecondary : p.signal)
                Button { m.showProofsSheet = true } label: {
                    Label("Proofs", systemImage: m.pinnedProof == nil ? "clock.arrow.circlepath" : "pin.fill")
                }
                .help("Named proofs, history and pinned comparisons")
                OpticalHairline(vertical: true).frame(height: 18)
                HStack(spacing: 2) {
                    Button { s.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 26, height: 26) }
                        .disabled(!s.canUndo).keyboardShortcut("z").help("Undo Finish edit (⌘Z)").accessibilityLabel("Undo Finish edit")
                    Button { s.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 26, height: 26) }
                        .disabled(!s.canRedo).keyboardShortcut("z", modifiers: [.command, .shift])
                        .help("Redo Finish edit (⇧⌘Z)").accessibilityLabel("Redo Finish edit")
                }
                Button("Reset") { s.resetAll() }.disabled(s.draft == .identity && s.activePreset == nil)
                    .help("Reset this output’s digital adjustments")
                OpticalHairline(vertical: true).frame(height: 18)
                Button("Cancel") {
                    if s.isDirty { confirmDiscard = true } else { cancelAndClose() }
                }.keyboardShortcut(.cancelAction)
                    .help("Close Finish without applying this draft")
                OpticalPrimaryButton(title: "Apply", disabled: !m.canCommitScan(outputPaper: s.draftOutputCode), height: 29) {
                    applyAndClose()
                }
                .keyboardShortcut(.defaultAction)
                .help(s.isReversal ? "Use Lab Scan and apply this finish. Lightbox stays unchanged."
                    : "Apply the selected output and all draft finishes as one undoable edit.")
            }
            .foregroundStyle(p.inkSecondary).fixedSize()
        }
        .padding(.leading, titleInset).padding(.trailing, 16)
        .buttonStyle(.plain).frame(height: 54)
        .background(p.rail)
    }

    private var stage: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 755
            let stripHeight: CGFloat = geo.size.height < 680 ? 56 : 78
            let cropHeight = s.secondaryPoint == nil ? stripHeight : (stripHeight + 16) / 2
            let cropAspect = max(1, (geo.size.width - 2 * 18 - 4 * 2) / 5 / cropHeight)
            VStack(spacing: 0) {
                comparisonBar(compact: compact).frame(height: 46)
                    .background(p.rail)
                OpticalHairline()
                canvasArea(cropAspect: cropAspect)
                    .background(s.surround == .dark ? p.photoWell : s.surround.backgroundColor)
                    .contentShape(Rectangle())
                    .clipped()
                if showsStrip {
                    OpticalHairline()
                    previewStrip(height: cropHeight)
                        .background(p.bg)
                }
            }
        }
    }

    private func modeButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? p.ink : p.inkSecondary).lineLimit(1)
                .frame(height: 32)
                .overlay(alignment: .bottom) { if selected { NavigationRule() } }
                .padding(.horizontal, 9).contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func comparisonBar(compact: Bool) -> some View {
        HStack(spacing: 3) {
            ForEach(s.isReversal ? ScanComparisonMode.allCases : [.adjusted, .original, .wipe]) { mode in
                modeButton(mode.rawValue, selected: s.showsFrame && s.comparison == mode) {
                    s.showFrame(mode, studio: m)
                }
            }
            if s.isNegative {
                modeButton("\(NegativeOutputCode.allCases.count) Outputs", selected: s.showOutputsGrid) { s.showGrid() }
                    .help("Compare Endura, Crystal Archive, Kodak 2383 and Lab Scan M")
            }
            if m.pinnedProof != nil {
                modeButton("Pinned", selected: s.showPinnedComparison) {
                    let show = !s.showPinnedComparison
                    s.showFrame(.adjusted, studio: m)
                    s.loupeActive = false
                    s.showPinnedComparison = show
                }
            }
            Spacer(minLength: 0)
            // Stable non-shifting Fit / 1:1 / Clipping / Bypass controls so buttons never jump under the pointer.
            HStack(spacing: 4) {
                Button {
                    s.setInspecting1to1(false, studio: m)
                } label: {
                    Text("Fit")
                        .font(.system(size: 10.5, weight: !s.inspecting1to1 ? .semibold : .medium, design: .monospaced))
                        .foregroundStyle(!s.inspecting1to1 ? p.invInk : p.inkSecondary)
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(!s.inspecting1to1 ? p.invBg : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                }
                .keyboardShortcut("0")
                .help("Fit photograph to frame (⌘0)")
                .accessibilityAddTraits(!s.inspecting1to1 ? .isSelected : [])

                Button {
                    s.setInspecting1to1(true, studio: m)
                } label: {
                    Text("1:1")
                        .font(.system(size: 10.5, weight: s.inspecting1to1 ? .semibold : .medium, design: .monospaced))
                        .foregroundStyle(s.inspecting1to1 ? p.invInk : p.inkSecondary)
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(s.inspecting1to1 ? p.invBg : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .contentShape(Rectangle())
                }
                .keyboardShortcut("1")
                .help("Inspect the selected detail at native 1:1 resolution (⌘1)")
                .accessibilityAddTraits(s.inspecting1to1 ? .isSelected : [])
            }
            .padding(2)
            .background(p.elevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.line, lineWidth: 0.7))

            if !s.showOutputsGrid && !s.showPinnedComparison {
                OpticalHairline(vertical: true).frame(height: 16).padding(.horizontal, 4)
                toggleInspectButton("Clipping", icon: "exclamationmark.triangle", compact: compact, active: s.clippingHeld, disabled: s.inspecting1to1) {
                    s.clippingHeld.toggle()
                }
                .help("Toggle clipped pixels overlay in the adjusted image")
                toggleInspectButton("Bypass", icon: "eye", compact: compact, active: s.bypassHeld, disabled: false) {
                    s.bypassHeld.toggle()
                }
                .help("Toggle unadjusted output preview without digital Finish edits")
            }
        }
        .buttonStyle(.plain).padding(.horizontal, 12)
    }

    private func toggleInspectButton(_ title: String, icon: String, compact: Bool, active: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                if !compact { Text(title).font(.system(size: 11, weight: active ? .semibold : .medium)) }
            }
            .foregroundStyle(active ? p.signal : p.inkSecondary)
            .padding(.horizontal, 8).frame(height: 26)
            .background(active ? p.signal.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(active ? p.signal.opacity(0.55) : Color.clear, lineWidth: 0.8))
            .contentShape(Rectangle())
        }
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel("Toggle \(title)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func canvasArea(cropAspect: CGFloat) -> some View {
        GeometryReader { geo in
            let px = CGSize(width: (geo.size.width * displayScale).rounded(.down),
                            height: (geo.size.height * displayScale).rounded(.down))
            ZStack {
                if s.showOutputsGrid && s.isNegative {
                    negativeOutputsGrid
                } else if s.showPinnedComparison, let pinned = m.pinnedProof, let working = s.mainImage {
                    PinnedComparisonStage(m: m, workingImage: working, pinnedRef: pinned)
                } else if s.inspecting1to1 {
                    if let tile = s.detailImage {
                        nativeImage(tile)
                        statusTag(s.detailBypassed ? "1:1 · Original" : "1:1 · Adjusted")
                    } else { ProgressView("Loading native pixels…") }
                } else if s.comparison == .wipe && !s.bypassHeld && !s.clippingHeld {
                    wipe
                } else if let image = displayedImage {
                    frame(image, cropAspect: cropAspect)
                    if s.bypassHeld {
                        statusTag("Bypass · Original")
                    } else if s.clippingHeld {
                        statusTag(s.clippingImage == nil ? "Checking clipping…" : "Clipping · Adjusted")
                    } else if s.samplingNeutral {
                        statusTag("Click a neutral gray area")
                    } else if let zone = s.maskPreviewZone {
                        statusTag("\(zone.capitalized) mask")
                    } else if canAudition, let i = s.hoveredStop, s.stripReady, s.stripItems.indices.contains(i) {
                        statusTag("Preview · \(s.activeControl.title)  \(s.activeControl.format(s.activeStops[i]))")
                    }
                } else if s.error.isEmpty { ProgressView("Preparing Finish…") }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onChange(of: px, initial: true) { _, next in
                if next.width > 0 && next.height > 0 { canvasPixels = next }
            }
        }
    }

    private func nativeImage(_ image: NSImage) -> some View {
        let rep = image.representations.first
        let w = CGFloat(rep?.pixelsWide ?? Int(image.size.width))
        let h = CGFloat(rep?.pixelsHigh ?? Int(image.size.height))
        return Image(nsImage: image).interpolation(.none).resizable()
            .frame(width: w / displayScale, height: h / displayScale)
    }

    private func statusTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(red: 0.06, green: 0.06, blue: 0.075).opacity(0.86), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
            .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .allowsHitTesting(false)
    }

    @ViewBuilder private var wipe: some View {
        let compareLightbox = s.isReversal && s.wipeBaseline == "lightbox"
        if let after = s.mainImage, let before = compareLightbox ? s.lightboxImage : s.originalImage {
            ScanWipeView(before: before, after: after, split: $s.wipeSplit,
                         beforeLabel: compareLightbox ? "Lightbox" : "Original", afterLabel: "Adjusted")
            if s.isReversal {
                Picker("Compare with", selection: $s.wipeBaseline) {
                    Text("Original").tag("original")
                    Text("Lightbox").tag("lightbox")
                }.labelsHidden().pickerStyle(.segmented).frame(width: 175)
                    .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        } else { ProgressView("Loading comparison…") }
    }

    private func frame(_ image: NSImage, cropAspect: CGFloat) -> some View {
        Image(nsImage: image).resizable().scaledToFit()
            .overlay {
                GeometryReader { g in
                    let w = max(g.size.width, 1), h = max(g.size.height, 1)
                    if let sample = s.neutralSample, s.tab == .color {
                        let rect = sample.box
                        Rectangle().stroke(sample.ok ? Color.green : accent, lineWidth: 1.5)
                            .frame(width: rect.width * w, height: rect.height * h)
                            .position(x: rect.midX * w, y: rect.midY * h)
                            .allowsHitTesting(false)
                    }
                    if s.loupeActive {
                        Circle().stroke(.cyan, lineWidth: 1.5).frame(width: 40, height: 40)
                            .background(.cyan.opacity(0.12), in: Circle())
                            .position(x: s.loupePoint.x * w, y: s.loupePoint.y * h)
                            .allowsHitTesting(false)
                    } else if showsStrip && !s.samplingNeutral && !s.clippingHeld && !s.bypassHeld {
                        target(primaryPoint, image: image, aspect: cropAspect, size: g.size, second: false)
                        if let point = s.secondaryPoint {
                            target(point, image: image, aspect: cropAspect, size: g.size, second: true)
                        }
                    }
                    if s.samplingNeutral || s.loupeActive || showsStrip {
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                                guard !s.samplingNeutral else { return }
                                let pt = CGPoint(x: min(max(v.location.x / w, 0), 1),
                                                 y: min(max(v.location.y / h, 0), 1))
                                if s.loupeActive { s.loupePoint = pt }
                                else if let second = s.secondaryPoint, draggingSecond(v.startLocation, second, w, h) {
                                    s.secondaryPoint = pt
                                } else { m.placeScale(pt) }
                            }.onEnded { v in
                                draggingTarget = nil
                                if s.samplingNeutral {
                                    s.sampleNeutral(studio: m, at: CGPoint(x: min(max(v.location.x / w, 0.02), 0.98),
                                                                          y: min(max(v.location.y / h, 0.02), 0.98)))
                                }
                            })
                    }
                }
            }
    }

    @ViewState private var draggingTarget: Bool?
    private func draggingSecond(_ start: CGPoint, _ point: CGPoint, _ w: CGFloat, _ h: CGFloat) -> Bool {
        if let draggingTarget { return draggingTarget }
        let hit = abs(start.x - point.x * w) < max(25, w * 0.065) && abs(start.y - point.y * h) < max(24, h * 0.065)
        draggingTarget = hit
        return hit
    }

    private func target(_ point: CGPoint, image: NSImage, aspect: CGFloat, size: CGSize, second: Bool) -> some View {
        let region = linkedRegion(at: point, image: image.size, aspect: aspect)
        let ink: Color = second ? accent : .white
        return Rectangle().stroke(ink, lineWidth: 1.5)
            .frame(width: region.width * size.width, height: region.height * size.height)
            .shadow(color: .black, radius: 1)
            .overlay(alignment: .topLeading) {
                Text(second ? "2" : "1").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black).frame(width: 15, height: 14).background(ink)
            }.position(x: region.midX * size.width, y: region.midY * size.height)
            .allowsHitTesting(false)
    }

    private func previewStrip(height: CGFloat) -> some View {
        let axis = s.activeControl
        let value = s.draft.value(for: axis)
        let stops = s.activeStops
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(axis.title).fontWeight(.semibold).foregroundStyle(p.ink)
                Text(axis.format(value)).foregroundStyle(p.signal).monospacedDigit()
                Spacer()
                if let ends = axis.axisEndLabels {
                    Text("\(ends.0) → \(ends.1)").foregroundStyle(p.inkSecondary)
                }
                Button {
                    if s.secondaryPoint != nil { s.secondaryPoint = nil }
                    else {
                        s.showFrame(.adjusted, studio: m)
                        let delta: CGFloat = primaryPoint.x > 0.6 ? -0.23 : 0.23
                        s.secondaryPoint = CGPoint(x: primaryPoint.x + delta, y: min(0.90, primaryPoint.y + 0.12))
                    }
                } label: {
                    Label(s.secondaryPoint == nil ? "Second detail" : "Remove second detail", systemImage: "viewfinder")
                        .foregroundStyle(s.secondaryPoint == nil ? p.inkSecondary : p.signal)
                        .padding(.leading, 10).frame(height: 22)
                }.help("Show two linked crops at every setting. Drag either marker on the photo.")
            }
            HStack(spacing: 2) {
                ForEach(0..<5, id: \.self) { i in
                    let selected = abs(stops[i] - value) < axis.fineStep * 0.5
                    Button {
                        if !s.inspecting1to1 { s.showFrame(.adjusted, studio: m) }
                        s.adoptStop(i)
                    } label: {
                        VStack(spacing: 4) {
                            VStack(spacing: 2) {
                                thumbnail(i, point: primaryPoint).frame(height: height)
                                if let second = s.secondaryPoint {
                                    thumbnail(i, point: second).frame(height: height)
                                }
                            }
                            .overlay {
                                if s.hoveredStop == i || (selected && s.hoveredStop == nil) {
                                    ProofOutline(preview: !selected)
                                }
                            }
                            Text(axis.format(stops[i], compact: true)).fontWeight(selected ? .semibold : .regular)
                                .monospacedDigit().foregroundStyle(selected ? p.signal : p.inkSecondary)
                        }.contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(axis.title) \(axis.format(stops[i]))")
                    .onHover { inside in
                        if inside && canAudition && s.stripReady { s.hoveredStop = i }
                        else if s.hoveredStop == i { s.hoveredStop = nil }
                    }
                }
            }
            ScanFineRuler(control: axis, value: value, stops: stops,
                          onChange: { s.setValue($0, grouped: true) }, onEnd: { s.endDrag() },
                          onStep: { s.setValue(value + $0) })
                .help("Drag for fine adjustments between the five values. Use the arrows for a single step.")
        }.buttonStyle(.plain).padding(.horizontal, 18).padding(.vertical, 10)
    }

    @ViewBuilder private func thumbnail(_ i: Int, point: CGPoint) -> some View {
        if s.stripItems.indices.contains(i) {
            LinkedCrop(image: s.stripItems[i].image, point: point).opacity(s.stripReady ? 1 : 0.4)
        } else {
            Rectangle().fill(p.surface)
        }
    }


    private var inspector: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(ScanTab.allCases) { tab in
                    let current = s.tab == tab
                    Button { s.tab = tab } label: {
                        Text(tab.rawValue).font(.system(size: 12.5, weight: current ? .semibold : .regular))
                            .foregroundStyle(current ? p.ink : p.inkSecondary)
                            .frame(height: 32)
                            .overlay(alignment: .bottom) { if current { NavigationRule() } }
                            .frame(maxWidth: .infinity).frame(height: 46).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            divider
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Optical Instrument v3 Finish Hero: Tabular Readout + Live Circular Reticle
                    VStack(alignment: .leading, spacing: 8) {
                        OpticalSectionHeader(title: s.tab == .color ? "01 / COLOR HEAD" : "01 / DIGITAL FINISH", detail: "DRAFT")
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                if s.tab == .color {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text(String(format: "%+.2f", abs(s.draft.warmth) < 0.005 ? 0 : s.draft.warmth))
                                            .font(.system(size: 34, weight: .light).monospacedDigit())
                                            .tracking(-1.4)
                                            .foregroundStyle(p.ink)
                                        Text("W")
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(p.inkSecondary)
                                    }
                                    Text(String(format: "TINT %+.2f  ·  SAT %+.0f%%", abs(s.draft.tint) < 0.005 ? 0 : s.draft.tint, s.draft.saturation))
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .tracking(0.8)
                                        .foregroundStyle(p.inkSecondary)
                                        .lineLimit(1)
                                } else {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text(String(format: s.draft.exposure >= 0 ? "%+.2f" : "%.2f", abs(s.draft.exposure) < 0.005 ? 0 : s.draft.exposure))
                                            .font(.system(size: 38, weight: .light).monospacedDigit())
                                            .tracking(-1.6)
                                            .foregroundStyle(p.ink)
                                        Text("EV")
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(p.inkSecondary)
                                    }
                                    Text(s.outputLabel.uppercased())
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .tracking(0.8)
                                        .foregroundStyle(p.inkSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if s.tab == .color {
                                OpticalReticleView(
                                    mode: .colorHead(
                                        warmth: s.draft.warmth,
                                        tint: s.draft.tint,
                                        value: s.draft.warmth,
                                        domain: -0.6...0.6
                                    ),
                                    size: 108,
                                    onColorDrag: { w, t in
                                        selectControl(.warmth)
                                        s.setValue(ScanControl.warmth.clamp(w), for: .warmth, grouped: true)
                                        s.setValue(ScanControl.tint.clamp(t), for: .tint, grouped: true)
                                    },
                                    onCommit: { s.endDrag() }
                                )
                            } else {
                                OpticalReticleView(
                                    mode: .toneLoupe(
                                        ev: s.draft.exposure,
                                        contrast: s.draft.contrast,
                                        shadows: s.draft.shadows,
                                        highlights: s.draft.highlights
                                    ),
                                    size: 108
                                )
                            }
                        }
                    }
                    .padding(.bottom, 4)
                    OpticalHairline()
                    if let name = s.personalDefaultNotice {
                        HStack {
                            Text("Default · \(name)").lineLimit(1).foregroundStyle(p.inkSecondary)
                            Spacer()
                            Button("Clear") { s.clearActivePreset() }.foregroundStyle(p.signal)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    }
                    switch s.tab {
                    case .tone: tonePanel
                    case .color: colorPanel
                    case .detail: detailPanel
                    case .inspect: inspectPanel
                    }
                    if s.tab != .inspect {
                        divider
                        Button {
                            s.showScopes.toggle()
                        } label: {
                            Label(s.showScopes ? "Hide scopes" : "Show scopes", systemImage: "waveform.path.ecg")
                                .foregroundStyle(s.showScopes ? p.signal : p.inkSecondary)
                        }.buttonStyle(.plain)
                    }
                    if s.tab == .inspect || s.showScopes {
                        ScanScopesPanel(scopes: s.scopesData, finish: s.draft, selectedKind: $s.scopeKind)
                    }
                }
                .controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }.id(s.tab)
        }.background(p.rail)
    }

    private func groupTitle(_ title: String, reset: ScanTab? = nil) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .tracking(1.0)
                .foregroundStyle(p.inkSecondary)
            Spacer()
            if let reset {
                Button("Reset \(reset.rawValue)") { s.resetGroup(reset) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(p.signal)
            }
        }
    }

    private func selectControl(_ control: ScanControl) {
        if s.activeControl != control { s.activeControl = control }
        if !s.inspecting1to1 && !s.showOutputsGrid && !s.showPinnedComparison && s.comparison != .adjusted && s.comparison != .wipe {
            s.showFrame(.adjusted, studio: m)
        }
    }

    private func controls(_ axes: [ScanControl]) -> some View {
        VStack(spacing: 9) {
            ForEach(axes) { control in
                let current = s.draft.value(for: control)
                let selected = s.activeControl == control
                let changed = abs(current - control.resetValue) > 1e-6
                VStack(spacing: 2) {
                    HStack(spacing: 6) {
                        Button {
                            selectControl(control)
                        } label: {
                            HStack(spacing: 7) {
                                Circle().fill(selected ? p.signal : Color.clear).frame(width: 5, height: 5)
                                Text(control.title).fontWeight(selected ? .semibold : .regular)
                                    .foregroundStyle(selected ? p.ink : p.inkSecondary)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 22).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                            .help(control == .exposure
                                ? "Adjust brightness after output. Positive EV brightens the digital image."
                                : "Show five previews for \(control.title)")
                        Button {
                            selectControl(control)
                            s.resetControl(control)
                        } label: { Image(systemName: "arrow.counterclockwise").frame(width: 20, height: 20) }
                            .foregroundStyle(p.inkSecondary).buttonStyle(.plain).opacity(changed ? 1 : 0).disabled(!changed)
                            .accessibilityLabel("Reset \(control.title)").help("Reset \(control.title)")
                        Button {
                            selectControl(control)
                            numericText = control.format(current, compact: true)
                            numericControl = control
                        } label: {
                            Text(control.format(current))
                                .font(.system(size: 11, weight: .medium, design: .monospaced)).monospacedDigit()
                                .foregroundStyle(changed ? p.signal : p.ink)
                                .frame(width: 73, height: 22)
                                .background(p.surface, in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(changed ? p.signal.opacity(0.45) : p.line, lineWidth: 0.7))
                        }.buttonStyle(.plain).help("Enter an exact value")
                            .accessibilityLabel("Enter \(control.accessibilityText(for: current))")
                            .popover(isPresented: Binding(
                                get: { numericControl == control },
                                set: { if !$0 { numericControl = nil } }
                            )) { numericPopover(control).environment(\.opticalLightTable, lightTable) }
                    }
                    CalibratedScale(
                        value: current,
                        range: control.low...control.high,
                        defaultValue: control.resetValue,
                        step: control.fineStep,
                        majorCount: 4,
                        minorPerMajor: 5,
                        height: 22,
                        focused: selected,
                        onPreview: { next in
                            selectControl(control)
                            s.setValue(next, for: control, grouped: true)
                        },
                        onCommit: { s.endDrag() }
                    )
                    .accessibilityLabel(control.title)
                    .accessibilityValue(control.format(current))
                }
            }
        }
    }

    private func numericPopover(_ control: ScanControl) -> some View {
        let value = Double(numericText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
        let valid = value.map { $0.isFinite && (control.low...control.high).contains($0) } ?? false
        return VStack(alignment: .leading, spacing: 10) {
            OpticalSectionHeader(title: "EXACT ENTRY", detail: control.title)
            if control == .exposure {
                Text("Positive EV brightens the digital image. Film exposure and lab settings stay fixed.")
                    .font(.caption).foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            TextField("Value", text: $numericText)
                .textFieldStyle(.plain)
                .font(.system(size: 16, weight: .medium, design: .monospaced))
                .foregroundStyle(p.ink)
                .padding(.horizontal, 10).frame(height: 34)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.lineStrong, lineWidth: 0.8))
            Text("\(control.format(control.low)) to \(control.format(control.high))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(valid ? p.inkSecondary : p.signal)
            HStack {
                OpticalSecondaryButton(title: "Reset", height: 28) { s.resetControl(control); numericControl = nil }
                Spacer()
                OpticalPrimaryButton(title: "Set", disabled: !valid, height: 28) {
                    guard let value, valid else { return }
                    s.setValue(value, for: control)
                    numericControl = nil
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14).frame(width: 240)
        .background(p.rail).foregroundStyle(p.ink)
        .preferredColorScheme(lightTable ? .light : .dark)
    }

    private func amount(_ title: String, _ value: Double, range: ClosedRange<Double> = 0...100,
                        set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(p.inkSecondary).frame(width: 64, alignment: .leading)
            CalibratedScale(
                value: value,
                range: range,
                defaultValue: range.lowerBound < 0 ? 0 : 100,
                step: 1,
                majorCount: 4,
                minorPerMajor: 5,
                height: 22,
                focused: true,
                onPreview: set,
                onCommit: { s.endDrag() }
            ).accessibilityLabel(title)
            Text("\(Int(value.rounded()))%")
                .font(.system(size: 11, design: .monospaced)).monospacedDigit()
                .foregroundStyle(p.ink).frame(width: 40, alignment: .trailing)
        }
    }

    @ViewBuilder private var tonePanel: some View {
        HStack {
            Text("Profile").foregroundStyle(p.inkSecondary)
            Spacer()
            Menu(s.selectedProfile?.title ?? "Choose profile") {
                ForEach(ScanToneProfile.allCases) { profile in
                    Button(profile.title) { s.selectToneProfile(profile) }
                }
                if s.selectedProfile != nil {
                    Divider()
                    Button("Remove profile") { s.resetToneProfile() }
                }
            }.frame(width: 174)
        }
        if s.selectedProfile != nil {
            amount("Strength", s.profileStrength * 100) { s.setProfileStrength($0 / 100) }
        }
        divider
        groupTitle("Light", reset: s.draft.hasToneChanges ? .tone : nil)
            .help(s.isReversal ? "Adjust the Lab Scan. Lightbox stays unchanged."
                  : "Adjust brightness after printing or scanning.")
        controls(ScanControl.tonePrimaryControls)
        divider
        DisclosureGroup(isExpanded: $s.showAdvancedTone) {
            VStack(spacing: 12) {
                controls(ScanControl.toneAdvancedControls)
                amount("Fade", s.fadeMacro, range: -100...100) { s.setFadeGlow(fade: $0) }
                amount("Glow", s.glowMacro, range: -100...100) { s.setFadeGlow(glow: $0) }
            }.padding(.top, 10)
        } label: {
            Text("Advanced tone").font(.system(size: 13, weight: .medium))
        }
        clippingReadout
    }

    private var clippingReadout: some View {
        let stats = s.clippingStats
        return VStack(alignment: .leading, spacing: 6) {
            groupTitle("Clipping")
            HStack {
                Text("Input · low / high")
                Spacer()
                Text(String(format: "%.1f%% / %.1f%%", stats.input_low_pct, stats.input_high_pct))
                    .foregroundStyle(stats.hasInputDiscard ? p.signal : p.inkSecondary)
            }
            HStack {
                Text("Output · low / high")
                Spacer()
                Text(String(format: "%.1f%% / %.1f%%", stats.output_low_pct, stats.output_high_pct))
                    .foregroundStyle(stats.hasOutputClipping ? p.signal : p.inkSecondary)
            }
            Text(String(format: "RGB highs   %.1f%%   %.1f%%   %.1f%%", stats.r_high_pct, stats.g_high_pct, stats.b_high_pct))
        }
        .font(.system(size: 10.5, design: .monospaced)).monospacedDigit().foregroundStyle(p.inkSecondary)
        .padding(10)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
    }

    @ViewBuilder private var colorPanel: some View {
        HStack {
            Text("Treatment").foregroundStyle(p.inkSecondary)
            Spacer()
            Menu(s.selectedColorTreatment?.title ?? "Choose treatment") {
                ForEach(ScanColorTreatment.allCases) { treatment in
                    Button(treatment.title) { s.selectColorTreatment(treatment) }
                }
                if s.selectedColorTreatment != nil {
                    Divider()
                    Button("Remove treatment") { s.resetColorTreatment() }
                }
            }.frame(width: 174)
        }
        if s.selectedColorTreatment != nil {
            amount("Strength", s.colorStrength * 100) { s.setColorStrength($0 / 100) }
        }
        divider
        groupTitle("Balance", reset: s.draft.hasColorChanges ? .color : nil)
        HStack(spacing: 7) {
            Button {
                let arm = !s.samplingNeutral
                s.showFrame()
                s.neutralSample = nil
                s.samplingNeutral = arm
            } label: {
                Label(s.samplingNeutral ? "Stop sampling" : "Sample neutral", systemImage: "eyedropper")
            }
            Button { s.requestSuggestedBalance(studio: m) } label: { Label("Suggested", systemImage: "wand.and.stars") }
        }.controlSize(.regular)
        if let sample = s.neutralSample { sampleActions(sample) }
        controls(ScanControl.colorGlobalControls)
        divider
        HStack {
            Text("Tonal color").font(.system(size: 13, weight: .semibold))
            Spacer()
            Button(s.maskPreviewZone == nil ? "Show mask" : "Hide mask") {
                let show = s.maskPreviewZone == nil
                s.showFrame()
                if show { s.maskPreviewZone = s.activeColorZone.rawValue }
            }
        }
        Picker("Color range", selection: $s.activeColorZone) {
            ForEach(ScanColorZone.allCases) { zone in Text(zone.title).tag(zone) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.regular)
            .onChange(of: s.activeColorZone) { _, zone in
                selectControl(zone.warmthControl)
                if s.maskPreviewZone != nil { s.maskPreviewZone = zone.rawValue }
            }
        controls([s.activeColorZone.warmthControl, s.activeColorZone.tintControl])
        colorReadout
        DisclosureGroup("Range boundaries", isExpanded: $showRanges) {
            controls(ScanControl.colorRangeControls).padding(.top, 10)
        }
    }

    private var colorReadout: some View {
        let zone = s.activeColorZone
        let tonal = [zone.warmthControl, zone.tintControl].contains(s.activeControl)
        let linked = ScanMath.linkedColorReadouts(warmth: s.draft.value(for: tonal ? zone.warmthControl : .warmth),
                                                  tint: s.draft.value(for: tonal ? zone.tintControl : .tint))
        return Text(String(format: "R–C %+.2f   G–M %+.2f   B–Y %+.2f", linked.redCyan, linked.greenMagenta, linked.blueYellow))
            .font(.system(size: 10.5, design: .monospaced)).monospacedDigit().foregroundStyle(p.inkSecondary).help(tonal ? zone.title : "Global color")
    }

    private func sampleActions(_ sample: ScanNeutralSample) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if sample.ok {
                Text(sample.limited ? "Correction limited to the available range" : "Use the sampled balance?")
                HStack {
                    Button("Current") { s.neutralSample = nil }
                    Button("Half") {
                        s.applyBalance(warmth: sample.halfWarmth, tint: sample.halfTint)
                        s.neutralSample = nil
                    }.help(String(format: "Warmth %+.2f · Tint %+.2f", sample.halfWarmth, sample.halfTint))
                    Button("Full") {
                        s.applyBalance(warmth: sample.fullWarmth, tint: sample.fullTint)
                        s.neutralSample = nil
                    }.help(String(format: "Warmth %+.2f · Tint %+.2f", sample.fullWarmth, sample.fullTint))
                }
            } else {
                Text(sample.reason).foregroundStyle(p.signal).fixedSize(horizontal: false, vertical: true)
                OpticalSecondaryButton(title: "Dismiss", height: 24) { s.neutralSample = nil }
            }
        }
        .padding(10)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.line, lineWidth: 0.7))
    }

    @ViewBuilder private var detailPanel: some View {
        groupTitle("Detail preset", reset: s.draft.hasDetailChanges ? .detail : nil)
        HStack {
            ForEach(ScanDetailPreset.allCases) { preset in
                Button { s.applyDetailPreset(preset) } label: { Text(preset.title).frame(maxWidth: .infinity) }
            }
        }.controlSize(.regular)
        Text(s.inspecting1to1 ? "You’re viewing native pixels." : "Choose 1:1 above the photo to judge sharpening and grain at native size.")
            .foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
        divider
        controls(ScanControl.detailControls)
    }

    @ViewBuilder private var inspectPanel: some View {
        groupTitle("Surround")
        Picker("Surround", selection: $s.surround) {
            ForEach(ScanSurround.allCases) { option in Text(option.rawValue).tag(option) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.regular)
        Text("The surround, loupe and scopes only affect the preview. Scopes measure the adjusted output.")
            .foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
        divider
        Toggle("Native loupe", isOn: Binding(get: { s.loupeActive }, set: { on in
            if on { s.showFrame() }
            s.loupeActive = on
        })).toggleStyle(.switch).fontWeight(.medium)
        if s.loupeActive {
            Text("Drag on the photo to inspect a different area.").foregroundStyle(p.inkSecondary)
            ZStack {
                if let image = s.loupeImage { nativeImage(image) }
                if s.loupeLoading { ProgressView().controlSize(.small) }
            }.frame(maxWidth: .infinity, minHeight: 240 / displayScale)
                .background(p.photoWell, in: RoundedRectangle(cornerRadius: 6))
                .clipped()
        }
        clippingReadout
    }


    private var suggestedBalanceSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            OpticalSheetHeader(code: "01 / COLOR CALIBRATION", title: "Suggested Balance") {
                OpticalSecondaryButton(title: "Close", height: 30) { s.showSuggestSheet = false }
            }
            if let sug = s.balanceSuggestion {
                if sug.withheld {
                    Text(sug.reason).font(.system(size: 12)).foregroundStyle(p.signal)
                } else {
                    Text("Select a starting balance proof (confidence \(Int((sug.confidence * 100).rounded()))%).")
                        .font(.system(size: 12)).foregroundStyle(p.inkSecondary)
                }
                HStack(spacing: 12) {
                    ForEach(Array(sug.candidates.enumerated()), id: \.element.id) { idx, cand in
                        Button {
                            guard cand.available else { return }
                            s.applyBalance(warmth: cand.warmth, tint: cand.tint)
                            s.showSuggestSheet = false
                        } label: {
                            VStack(spacing: 6) {
                                if s.balanceProofs.indices.contains(idx) {
                                    Image(nsImage: s.balanceProofs[idx])
                                        .resizable().aspectRatio(contentMode: .fit)
                                        .frame(width: 150, height: 110)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                Text(cand.title).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(cand.available ? p.ink : p.inkTertiary)
                                Text(cand.available ? String(format: "W %+.2f · T %+.2f", cand.warmth, cand.tint) : "Withheld")
                                    .font(.system(size: 10, design: .monospaced)).monospacedDigit()
                                    .foregroundStyle(cand.available ? p.inkSecondary : p.signal)
                            }
                            .padding(8)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .disabled(!cand.available)
                    }
                }
            }
        }
        .padding(18).frame(width: 720)
        .background(p.bg).foregroundStyle(p.ink)
        .preferredColorScheme(lightTable ? .light : .dark)
    }

    private var negativeOutputsGrid: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Compare", selection: $s.outputCompareMode) {
                    ForEach(ScanOutputCompareMode.allCases) { mode in Text(mode.title).tag(mode) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 253)
                Spacer()
                Toggle("Linked detail", isOn: $s.outputLinkedDetail).toggleStyle(.checkbox)
            }
            GeometryReader { geo in
                let total = NegativeOutputCode.allCases.count
                let topCount = min(total, 3)
                let botCount = max(0, total - topCount)
                let height = max(1, (geo.size.height - 12) / 2)
                let topW = max(1, (geo.size.width - CGFloat(max(0, topCount - 1)) * 12) / CGFloat(max(1, topCount)))
                let botW = max(1, (geo.size.width - CGFloat(max(0, botCount - 1)) * 12) / CGFloat(max(1, botCount)))
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        ForEach(0..<topCount, id: \.self) { idx in
                            outputCell(idx, size: CGSize(width: topW, height: height))
                        }
                    }
                    if botCount > 0 {
                        HStack(spacing: 12) {
                            ForEach(topCount..<total, id: \.self) { idx in
                                outputCell(idx, size: CGSize(width: botW, height: height))
                            }
                        }
                    }
                }
            }
            Text(s.outputCompareMode == .same
                 ? "The same finish is previewed on all five outputs. Select a tile to edit its own finish."
                 : "Each output shows its own finish. Select a tile and choose Apply to keep it or Adjusted to edit it.")
                .foregroundStyle(p.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).background(p.bg)
    }

    private func outputCell(_ index: Int, size: CGSize) -> some View {
        let output = NegativeOutputCode.allCases[index]
        let selected = output.rawValue == s.draftOutputCode
        let edited = s.resolvedOutputDrafts[output.rawValue] != nil
        let available = s.outputImages.indices.contains(index)
        return Button {
            s.selectNegativeOutput(output.rawValue, studio: m)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    p.photoWell
                    if available {
                        if s.outputLinkedDetail { LinkedCrop(image: s.outputImages[index], point: primaryPoint) }
                        else { Image(nsImage: s.outputImages[index]).resizable().scaledToFit() }
                    } else { ProgressView().controlSize(.small) }
                }
                .frame(width: size.width - 12, height: max(1, size.height - 45))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                HStack(spacing: 5) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(p.signal) }
                    Text(output.title).fontWeight(.medium).foregroundStyle(p.ink)
                    if output.rawValue == s.nativeOutputCode { Text("Native").font(.caption).foregroundStyle(p.inkSecondary) }
                    if edited { Image(systemName: "slider.horizontal.3").foregroundStyle(p.signal).help("Has Finish edits") }
                    Spacer(minLength: 1)
                    if s.outputMeta.indices.contains(index), let ev = s.outputMeta[index]["print_ev"] as? Double {
                        Text(String(format: "%+.2f EV", ev))
                            .font(.system(size: 10.5, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(p.inkSecondary)
                            .help("\(EditingStage.outputExposureTitle(output.rawValue)) · \(EditingStage.outputExposureHelp(output.rawValue))")
                    }
                }.lineLimit(1).padding(.horizontal, 10)
            }
            .frame(width: size.width, height: size.height).background(p.surface)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? p.signal : p.line, lineWidth: selected ? 1.5 : 0.8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!available)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func applyAndClose() {
        guard m.canCommitScan(outputPaper: s.draftOutputCode) else { return }
        s.cancelTasks()
        m.applyScanDraft(s.draft, outputPaper: s.isNegative ? s.draftOutputCode : nil,
                         outputDrafts: s.isNegative ? s.resolvedOutputDrafts : nil)
    }

    private func cancelAndClose() {
        s.cancelTasks()
        m.cancelScanDraft()
    }
}


private struct ScanWipeView: View {
    let before: NSImage
    let after: NSImage
    @Binding var split: Double
    let beforeLabel: String
    let afterLabel: String

    var body: some View {
        let aspect = max(after.size.width, 1) / max(after.size.height, 1)
        ZStack {
            Image(nsImage: after).resizable().aspectRatio(aspect, contentMode: .fit)
                .overlay {
                    GeometryReader { g in
                        let cut = g.size.width * split
                        Image(nsImage: before).resizable().frame(width: g.size.width, height: g.size.height)
                            .mask(alignment: .leading) { Rectangle().frame(width: max(0, cut)) }
                        Rectangle().fill(.white.opacity(0.9)).frame(width: 1.5, height: g.size.height)
                            .position(x: cut, y: g.size.height * 0.5)
                        HStack {
                            Text(beforeLabel).font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                            Spacer()
                            Text(afterLabel).font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        }.padding(10)
                    }
                }
                .overlay {
                    GeometryReader { g in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                                split = min(max(v.location.x / max(g.size.width, 1), 0.02), 0.98)
                            })
                    }
                }
        }
    }
}

private struct ScanFineRuler: View {
    let control: ScanControl
    let value: Double
    let stops: [Double]
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (Double) -> Void
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let lo = stops.first ?? control.low
        let hi = stops.last ?? control.high
        let span = max(hi - lo, 1e-6)
        let frac = min(max((value - lo) / span, 0), 1)
        GeometryReader { geometry in
            // Line up major ticks with the five crop centers at every window width.
            let inset = max(22, (geometry.size.width - 4 * 8) / 10)
            HStack(spacing: 0) {
                Button { onStep(-control.fineStep) } label: {
                    Image(systemName: "chevron.left").frame(width: 22, height: 24)
                }.foregroundStyle(p.inkSecondary).accessibilityLabel("Decrease \(control.title)")
                    .frame(width: inset, alignment: .leading)
                GeometryReader { g in
                    Canvas { ctx, size in
                        let ticks = 32
                        for i in 0...ticks {
                            let x = CGFloat(i) / CGFloat(ticks) * size.width
                            let major = i % 8 == 0
                            let h: CGFloat = major ? 12 : 6
                            let y = (size.height - h) * 0.5
                            ctx.fill(Path(CGRect(x: x - 0.5, y: y, width: 1, height: h)),
                                     with: .color(p.ink.opacity(major ? 0.55 : 0.22)))
                        }
                        let px = CGFloat(frac) * size.width
                        FilmIdentity.drawIndex(in: &ctx, x: px, color: p.signal)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let f = min(max(v.location.x / max(g.size.width, 1), 0), 1)
                            onChange(control.clamp(lo + f * span))
                        }
                        .onEnded { _ in onEnd() })
                }
                Button { onStep(control.fineStep) } label: {
                    Image(systemName: "chevron.right").frame(width: 22, height: 24)
                }.foregroundStyle(p.inkSecondary).accessibilityLabel("Increase \(control.title)")
                    .frame(width: inset, alignment: .trailing)
            }
        }.frame(height: 24)
    }
}
