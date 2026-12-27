import AppKit
import SwiftUI

/// Isolated draft session for the Mac Scan workspace.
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
    @Published var samplingNeutral = false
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
    @Published var loupeActive = false
    @Published var loupePoint = CGPoint(x: 0.5, y: 0.5)
    @Published var loupeImage: NSImage? = nil
    @Published var loupeLoading = false
    @Published var fadeMacro: Double = 0.0
    @Published var glowMacro: Double = 0.0
    @Published var secondaryPoint: CGPoint? = nil
    @Published var inspecting1to1 = false
    @Published var detailImage: NSImage? = nil
    @Published var mainImage: NSImage? = nil
    @Published var clippingImage: NSImage? = nil
    @Published var maskImage: NSImage? = nil
    @Published var originalImage: NSImage? = nil
    @Published var lightboxImage: NSImage? = nil
    @Published var stripItems: [ProofItem] = []
    @Published var hoveredStop: Int? = nil
    @Published var windowCenters: [ScanControl: Double] = [:]
    @Published var busy = false
    @Published var error = ""
    @Published var confirmLeave = false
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
    private var macroEntry: ScanFinish
    private var presetEntry: ScanFinish
    private var presetEntryOutputCode: String
    private var past: [ScanFinish] = []
    private var future: [ScanFinish] = []
    private var dragRecorded = false
    private var mainTask: Task<Void, Never>?
    private var stripTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?
    private var outputsTask: Task<Void, Never>?
    private var loupeTask: Task<Void, Never>?

    init(studio: Studio, initialDraft: ScanFinish? = nil) {
        let existing = studio.edit.scanForScanWorkspace()
        let outCode = studio.edit.scanOutputID
        var startDraft = initialDraft ?? existing
        var appliedDefault: FinishPreset? = nil
        if initialDraft == nil && existing.isIdentity,
           let def = studio.presetLibrary.personalDefault,
           def.supportsOutput(studio.edit.material == "reversal" ? "lab_scan" : outCode) {
            startDraft = def.apply(to: .identity, strength: 1.0)
            appliedDefault = def
        }
        self.entryFinish = existing
        self.draft = startDraft
        self.profileEntry = startDraft
        self.colorEntry = startDraft
        self.macroEntry = startDraft
        self.presetEntry = existing
        self.presetEntryOutputCode = outCode
        self.activePreset = appliedDefault
        self.personalDefaultNotice = appliedDefault?.name
        self.isReversal = studio.edit.material == "reversal"
        self.isNegative = studio.edit.material == "negative"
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
            if !startDraft.isIdentity { map[outCode] = startDraft }
        }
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
        includePresetOutput = include
        let targetOutput = include ? (preset.preferred_output ?? presetEntryOutputCode) : presetEntryOutputCode
        if targetOutput != draftOutputCode {
            draftOutputCode = targetOutput
            refreshMain(studio: studio)
            refreshStrip(studio: studio)
        }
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

    func selectNegativeOutput(_ code: String, studio: Studio) {
        guard isNegative, code != draftOutputCode else { return }
        if draft.isIdentity { draftPerOutput.removeValue(forKey: draftOutputCode) }
        else { draftPerOutput[draftOutputCode] = draft }
        draftOutputCode = code
        let restored = draftPerOutput[code] ?? .identity
        draft = restored
        profileEntry = restored
        colorEntry = restored
        macroEntry = restored
        selectedProfile = nil
        selectedColorTreatment = nil
        refreshMain(studio: studio)
        refreshStrip(studio: studio)
        if showOutputsGrid { refreshOutputsGrid(studio: studio) }
    }

    func refreshOutputsGrid(studio: Studio) {
        guard isNegative else { return }
        outputsTask?.cancel()
        var saved = draftPerOutput
        if draft.isIdentity { saved.removeValue(forKey: draftOutputCode) } else { saved[draftOutputCode] = draft }
        let mode = outputCompareMode
        let current = draft
        outputsTask = Task {
            busy = true
            defer { if !Task.isCancelled { busy = false } }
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
    var isDirty: Bool { draft != entryFinish }

    var activeCenter: Double {
        windowCenters[activeControl] ?? activeControl.resetValue
    }

    var activeStops: [Double] {
        activeControl.stops(around: activeCenter)
    }

    func setValue(_ value: Double, for control: ScanControl? = nil, grouped: Bool = false) {
        let c = control ?? activeControl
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
            let shifted = activeCenter + (index == 0 ? -activeControl.stripStep : activeControl.stripStep)
            recenterWindow(for: activeControl, around: shifted)
        }
    }

    func resetControl(_ control: ScanControl) {
        setValue(control.resetValue, for: control)
    }

    func resetGroup(_ tab: ScanTab) {
        var next = draft
        switch tab {
        case .tone: next.resetTone()
        case .color: next.resetColor()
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
        draft = prev
        windowCenters[activeControl] = activeControl.alignCenter(activeCenter, for: draft.value(for: activeControl))
    }

    func redo() {
        guard let next = future.popLast() else { return }
        past.append(draft)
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
                    point: pt, viewport: CGSize(width: 240, height: 240), bypass: bypass
                )
                if !Task.isCancelled {
                    self.loupeImage = tile
                    self.loupeLoading = false
                }
            } catch {
                if !Task.isCancelled { self.loupeLoading = false }
            }
        }
    }

    func cancelTasks() {
        mainTask?.cancel()
        stripTask?.cancel()
        detailTask?.cancel()
        outputsTask?.cancel()
        loupeTask?.cancel()
    }

    func selectToneProfile(_ profile: ScanToneProfile) {
        if selectedProfile == nil { profileEntry = draft }
        selectedProfile = profile
        profileStrength = 1.0
        applyDraftTransition(profile.apply(to: profileEntry, strength: 1.0), grouped: false)
    }

    func setProfileStrength(_ strength: Double, grouped: Bool = true) {
        guard let profile = selectedProfile else { return }
        profileStrength = max(0.0, min(1.0, strength))
        applyDraftTransition(profile.apply(to: profileEntry, strength: profileStrength), grouped: grouped)
    }

    func resetToneProfile() {
        guard selectedProfile != nil else { return }
        let restored = profileEntry
        selectedProfile = nil
        profileStrength = 1.0
        applyDraftTransition(restored, grouped: false)
    }

    func selectColorTreatment(_ treatment: ScanColorTreatment) {
        if selectedColorTreatment == nil { colorEntry = draft }
        selectedColorTreatment = treatment
        colorStrength = 1.0
        applyDraftTransition(treatment.apply(to: colorEntry, strength: 1.0), grouped: false)
    }

    func setColorStrength(_ strength: Double, grouped: Bool = true) {
        guard let treatment = selectedColorTreatment else { return }
        colorStrength = max(0.0, min(1.0, strength))
        applyDraftTransition(treatment.apply(to: colorEntry, strength: colorStrength), grouped: grouped)
    }

    func resetColorTreatment() {
        guard selectedColorTreatment != nil else { return }
        let restored = colorEntry
        selectedColorTreatment = nil
        colorStrength = 1.0
        applyDraftTransition(restored, grouped: false)
    }

    func applyBalance(warmth: Double, tint: Double) {
        var next = draft
        next.set(warmth, for: .warmth)
        next.set(tint, for: .tint)
        applyDraftTransition(next, grouped: false)
    }

    func sampleNeutral(studio: Studio, at point: CGPoint) {
        Task {
            do {
                let res = try await studio.sampleScanNeutral(at: point, slideViewOverride: isReversal ? "lab_scan" : nil)
                self.neutralSample = res
                self.samplingNeutral = false
            } catch {
                self.error = error.localizedDescription
                self.samplingNeutral = false
            }
        }
    }

    func requestSuggestedBalance(studio: Studio) {
        let currentDraft = draft
        Task {
            busy = true
            defer { busy = false }
            do {
                let (sug, imgs) = try await studio.suggestScanBalance(
                    scan: currentDraft, slideViewOverride: isReversal ? "lab_scan" : nil
                )
                self.balanceSuggestion = sug
                self.balanceProofs = imgs
                self.showSuggestSheet = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func setFadeGlow(fade: Double? = nil, glow: Double? = nil, grouped: Bool = true) {
        if !dragRecorded { macroEntry = draft }
        if let f = fade { fadeMacro = max(-100, min(100, f)) }
        if let g = glow { glowMacro = max(-100, min(100, g)) }
        let resolved = ScanFinish.resolvingFadeGlow(from: macroEntry, fade: fadeMacro, glow: glowMacro)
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
        mainTask?.cancel()
        let currentDraft = draft
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        let pOverride: String? = isNegative ? draftOutputCode : nil
        let wantScopes = showScopes || tab == .inspect
        mainTask = Task {
            busy = true
            defer { if !Task.isCancelled { busy = false } }
            do {
                let (img, stats, sc) = try await studio.renderScanPreview(
                    scan: currentDraft.isIdentity ? nil : currentDraft,
                    slideViewOverride: viewOverride,
                    paperOverride: pOverride,
                    bypass: false, edge: 1160, includeScopes: wantScopes
                )
                if !Task.isCancelled {
                    self.mainImage = img; self.clippingStats = stats
                    if let sc { self.scopesData = sc }
                    self.error = ""
                }
                let (orig, _, _) = try await studio.renderScanPreview(
                    scan: nil, slideViewOverride: viewOverride, paperOverride: pOverride, bypass: true, edge: 1160
                )
                if !Task.isCancelled { self.originalImage = orig }
                if isReversal {
                    let (box, _, _) = try await studio.renderScanPreview(
                        scan: nil, slideViewOverride: "lightbox", bypass: true, edge: 1160
                    )
                    if !Task.isCancelled { self.lightboxImage = box }
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func refreshMain(studio: Studio, edge: Int = 1160) {
        mainTask?.cancel()
        let currentDraft = draft
        let bypass = bypassHeld
        let showClip = clippingHeld
        let maskZone = maskPreviewZone
        let wantScopes = showScopes || tab == .inspect
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        let pOverride: String? = isNegative ? draftOutputCode : nil
        mainTask = Task {
            busy = true
            defer { if !Task.isCancelled { busy = false } }
            do {
                let (img, stats, sc) = try await studio.renderScanPreview(
                    scan: bypass ? nil : currentDraft,
                    slideViewOverride: viewOverride,
                    paperOverride: pOverride,
                    bypass: bypass,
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

    func refreshStrip(studio: Studio) {
        stripTask?.cancel()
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
                if !Task.isCancelled {
                    self.stripItems = items
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func refreshDetail(studio: Studio, point: CGPoint, viewport: CGSize) {
        guard inspecting1to1 else { return }
        detailTask?.cancel()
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
                if !Task.isCancelled { self.detailImage = tile }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct ScanStudio: View {
    @ObservedObject var m: Studio
    let titleInset: CGFloat
    @StateObject private var s: ScanSession
    @ViewState private var showNumeric = false
    @ViewState private var numericText = ""
    @ViewState private var canvasPixels = CGSize(width: 1024, height: 768)

    init(m: Studio, titleInset: CGFloat, initialDraft: ScanFinish? = nil, initialSecondary: CGPoint? = nil, initialAdvanced: Bool = false, initialTab: ScanTab = .tone, initialScopes: Bool = false) {
        self.m = m
        self.titleInset = titleInset
        let sess = ScanSession(studio: m, initialDraft: initialDraft)
        sess.secondaryPoint = initialSecondary
        sess.showAdvancedTone = initialAdvanced
        sess.tab = initialTab
        sess.showScopes = initialScopes || initialTab == .inspect
        if initialTab == .color { sess.activeControl = .warmth }
        else if initialTab == .detail { sess.activeControl = .sharpenAmount }
        self._s = StateObject(wrappedValue: sess)
    }

    private var primaryPoint: CGPoint { m.scalePoint ?? CGPoint(x: 0.5, y: 0.5) }

    private var displayedImage: NSImage? {
        if let hovered = s.hoveredStop, s.stripItems.indices.contains(hovered) {
            return s.stripItems[hovered].image
        }
        if s.clippingHeld, let clip = s.clippingImage { return clip }
        if s.maskPreviewZone != nil, let mask = s.maskImage { return mask }
        if s.bypassHeld { return s.originalImage ?? s.mainImage }
        switch s.comparison {
        case .adjusted: return s.mainImage ?? s.originalImage
        case .original: return s.originalImage ?? s.mainImage
        case .lightbox: return s.lightboxImage ?? s.originalImage ?? s.mainImage
        case .wipe: return s.mainImage ?? s.originalImage
        }
    }

    var body: some View {
        let base = AnyView(
            GeometryReader { geo in
                let narrow = geo.size.width < 1120
                VStack(spacing: 0) {
                    AnyView(topBar)
                    Rectangle().fill(hairline).frame(height: 1)
                    if !s.error.isEmpty {
                        HStack {
                            Text(s.error).lineLimit(2)
                            Spacer()
                            Button("Dismiss") { s.error = "" }
                        }.padding(10).background(accent.opacity(0.15))
                    }
                    HStack(spacing: 14) {
                        AnyView(canvasArea(narrow: narrow))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(s.surround.backgroundColor, in: RoundedRectangle(cornerRadius: 6))
                        if s.showScopes && !narrow {
                            VStack(spacing: 10) {
                                ScanScopesPanel(scopes: s.scopesData, finish: s.draft, selectedKind: $s.scopeKind)
                                if s.loupeActive {
                                    loupeSideCard
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(width: 310)
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 14)
                    Rectangle().fill(hairline).frame(height: 1).padding(.horizontal, 24)
                    AnyView(bottomDeck(narrow: narrow))
                }
            }
            .frame(minWidth: 1000, minHeight: 680)
            .background(graphite).foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
            .ignoresSafeArea()
        )
        return base
        .onAppear {
            if m.scalePoint == nil { m.placeScale(CGPoint(x: 0.5, y: 0.5)) }
            s.loadInitial(studio: m)
            s.refreshStrip(studio: m)
        }
        .onDisappear { s.cancelTasks() }
        .onChange(of: s.draft) { _, _ in
            s.refreshMain(studio: m)
            s.refreshStrip(studio: m)
            if s.inspecting1to1 { s.refreshDetail(studio: m, point: primaryPoint, viewport: canvasPixels) }
            if s.loupeActive { s.refreshLoupe(studio: m) }
        }
        .onChange(of: s.activeControl) { _, _ in
            s.refreshStrip(studio: m)
        }
        .onChange(of: s.windowCenters) { _, _ in
            s.refreshStrip(studio: m)
        }
        .onChange(of: s.bypassHeld) { _, _ in
            if s.inspecting1to1 { s.refreshDetail(studio: m, point: primaryPoint, viewport: canvasPixels) }
        }
        .onChange(of: s.clippingHeld) { _, _ in
            s.refreshMain(studio: m)
        }
        .onChange(of: s.maskPreviewZone) { _, _ in
            s.refreshMain(studio: m)
        }
        .onChange(of: s.showOutputsGrid) { _, on in
            if on { s.refreshOutputsGrid(studio: m) }
        }
        .onChange(of: s.outputCompareMode) { _, _ in
            if s.showOutputsGrid { s.refreshOutputsGrid(studio: m) }
        }
        .onChange(of: s.tab) { _, next in
            if next == .tone && !ScanControl.toneFields.contains(s.activeControl) {
                s.activeControl = .exposure
            } else if next == .color && !ScanControl.colorFields.contains(s.activeControl) {
                s.activeControl = .warmth
            } else if next == .detail && !ScanControl.detailFields.contains(s.activeControl) {
                s.activeControl = .sharpenAmount
            }
            if next == .inspect && !s.showScopes {
                s.showScopes = true
            }
            if next != .color && s.maskPreviewZone != nil {
                s.maskPreviewZone = nil
            }
        }
        .onChange(of: s.showScopes) { _, on in
            if on { s.refreshMain(studio: m) }
        }
        .onChange(of: s.loupeActive) { _, on in
            if on { s.refreshLoupe(studio: m) }
        }
        .onChange(of: s.loupePoint) { _, _ in
            if s.loupeActive { s.refreshLoupe(studio: m) }
        }
        .sheet(isPresented: $s.showSuggestSheet) {
            suggestedBalanceSheet
        }
        .sheet(isPresented: $s.showPresetsSheet) {
            ScanPresetsSheet(m: m, s: s)
        }
        .sheet(isPresented: $m.showProofsSheet) {
            ProofsHistorySheet(m: m)
        }
        .onChange(of: s.inspecting1to1) { _, on in
            if on { s.refreshDetail(studio: m, point: primaryPoint, viewport: canvasPixels) }
        }
        .alert("Apply Scan changes?", isPresented: $s.confirmLeave) {
            Button("Apply") { applyAndClose() }
            Button("Discard", role: .destructive) { cancelAndClose() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text("Your Scan adjustments have not been applied to \(s.outputLabel) yet.")
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("Scan").font(.system(size: 14, weight: .semibold))
                Text("·").foregroundStyle(silver)
                Text(s.outputLabel).font(.system(size: 12)).foregroundStyle(silver).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 12) {
                ForEach(s.isReversal ? ScanComparisonMode.allCases : [.adjusted, .original, .wipe]) { mode in
                    let active = !s.showOutputsGrid && s.comparison == mode
                    Button { s.showOutputsGrid = false; s.comparison = mode } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .white : silver)
                            .frame(height: 39)
                            .overlay(alignment: .bottom) { if active { NavigationRule() } }
                    }
                }
                if s.isNegative {
                    Button { s.showOutputsGrid.toggle(); if s.showOutputsGrid { s.showPinnedComparison = false } } label: {
                        Text("4 Outputs")
                            .font(.system(size: 12, weight: s.showOutputsGrid ? .semibold : .regular))
                            .foregroundStyle(s.showOutputsGrid ? .white : silver)
                            .frame(height: 39)
                            .overlay(alignment: .bottom) { if s.showOutputsGrid { NavigationRule() } }
                    }
                }
                if m.pinnedProof != nil {
                    Button { s.showPinnedComparison.toggle(); if s.showPinnedComparison { s.showOutputsGrid = false } } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(accent)
                            Text("Pinned")
                                .font(.system(size: 12, weight: s.showPinnedComparison ? .semibold : .regular))
                                .foregroundStyle(s.showPinnedComparison ? .white : silver)
                        }
                        .frame(height: 39)
                        .overlay(alignment: .bottom) { if s.showPinnedComparison { NavigationRule() } }
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                Button {
                    if s.secondaryPoint == nil {
                        s.secondaryPoint = CGPoint(x: min(0.82, primaryPoint.x + 0.25),
                                                   y: max(0.18, primaryPoint.y - 0.15))
                    } else {
                        s.secondaryPoint = nil
                    }
                } label: {
                    Label(s.secondaryPoint == nil ? "2nd detail" : "Unpin 2nd", systemImage: "viewfinder")
                        .font(.system(size: 12))
                        .foregroundStyle(s.secondaryPoint == nil ? silver : accent)
                }
                .help("Pin a second detail bracket so all five previews show both details together")

                Button { s.inspecting1to1.toggle() } label: {
                    Text(s.inspecting1to1 ? "Fit" : "1:1")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(s.inspecting1to1 ? accent : silver)
                }.keyboardShortcut("1").help("Toggle 1:1 native inspection (⌘1)")

                Text("Clipping")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(s.clippingHeld ? accent : (s.clippingStats.hasOutputClipping || s.clippingStats.hasInputDiscard ? .white : silver))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(s.clippingHeld ? accent.opacity(0.22) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !s.clippingHeld { s.clippingHeld = true } }
                            .onEnded { _ in s.clippingHeld = false }
                    )
                    .accessibilityLabel("Hold to highlight clipped pixels. Input low \(String(format: "%.1f", s.clippingStats.input_low_pct)) percent, high \(String(format: "%.1f", s.clippingStats.input_high_pct)) percent. Output low \(String(format: "%.1f", s.clippingStats.output_low_pct)) percent, high \(String(format: "%.1f", s.clippingStats.output_high_pct)) percent.")
                    .help("Press and hold to highlight shadow and highlight clipping by channel")

                Text("Bypass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(s.bypassHeld ? accent : silver)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(s.bypassHeld ? accent.opacity(0.18) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in if !s.bypassHeld { s.bypassHeld = true } }
                            .onEnded { _ in s.bypassHeld = false }
                    )
                    .accessibilityLabel("Hold to bypass Scan adjustments")
                    .help("Press and hold to view the unadjusted output")

                Rectangle().fill(hairline).frame(width: 1, height: 18)

                Button { s.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(!s.canUndo).keyboardShortcut("z").accessibilityLabel("Undo scan edit")
                Button { s.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(!s.canRedo).keyboardShortcut("z", modifiers: [.command, .shift]).accessibilityLabel("Redo scan edit")

                Button("Reset") { s.resetAll() }
                    .disabled(s.draft.isIdentity)
                    .foregroundStyle(s.draft.isIdentity ? silver.opacity(0.4) : silver)
                    .help("Reset this output's Scan finish (undoable)")

                Button("Cancel") { cancelAndClose() }
                    .keyboardShortcut(.cancelAction)
                    .foregroundStyle(silver)
                Button("Apply") { applyAndClose() }
                    .keyboardShortcut(.defaultAction)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(accent, in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(.black).font(.system(size: 12, weight: .semibold))
            }
        }
        .padding(.leading, titleInset).padding(.trailing, 20)
        .buttonStyle(.plain).font(.system(size: 12)).frame(height: 54)
    }

    @ViewBuilder
    private func canvasArea(narrow: Bool) -> some View {
        GeometryReader { geo in
            let px = CGSize(width: max(256, min(2048, geo.size.width * 2)),
                            height: max(256, min(2048, geo.size.height * 2)))
            ZStack {
                if s.showOutputsGrid && s.isNegative {
                    negativeOutputsGrid
                } else if s.showPinnedComparison, let pinned = m.pinnedProof, let working = displayedImage {
                    PinnedComparisonStage(m: m, workingImage: working, pinnedRef: pinned)
                } else if s.inspecting1to1, let tile = s.detailImage {
                    Image(nsImage: tile)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .overlay(alignment: .topLeading) {
                            Text(s.bypassHeld ? "1:1 · Unadjusted" : "1:1 · Scan draft")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
                                .padding(10)
                        }
                } else if s.comparison == .wipe, let after = s.mainImage,
                          let before = (s.wipeBaseline == "lightbox" ? s.lightboxImage : s.originalImage) ?? s.originalImage {
                    ScanWipeView(before: before, after: after, split: $s.wipeSplit,
                                 beforeLabel: s.wipeBaseline == "lightbox" ? "Lightbox" : "Original Scan",
                                 afterLabel: "Adjusted Scan")
                        .overlay(alignment: .topTrailing) {
                            if s.isReversal {
                                Picker("", selection: $s.wipeBaseline) {
                                    Text("Original Scan").tag("original")
                                    Text("Lightbox").tag("lightbox")
                                }.pickerStyle(.segmented).frame(width: 210).padding(10)
                            }
                        }
                } else if let image = displayedImage {
                    scanBracketCanvas(image: image, narrow: narrow)
                } else {
                    ProgressView("Preparing Scan…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: px, initial: true) { _, next in canvasPixels = next }
        }
    }

    private func scanBracketCanvas(image: NSImage, narrow: Bool) -> some View {
        let aspect = max(image.size.width, 1) / max(image.size.height, 1)
        return Image(nsImage: image)
            .resizable()
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    let p = primaryPoint
                    let w = g.size.width, h = g.size.height
                    let box = max(44, min(w, h) * 0.22)
                    // Sample Neutral armed overlay (click any area to sample pre-scan neutral)
                    if s.samplingNeutral {
                        Color.black.opacity(0.001).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                                let pt = CGPoint(x: min(max(v.location.x / max(w, 1), 0.02), 0.98),
                                                 y: min(max(v.location.y / max(h, 1), 0.02), 0.98))
                                s.sampleNeutral(studio: m, at: pt)
                            })
                    }
                    if let samp = s.neutralSample, samp.box.width > 0 {
                        Rectangle().stroke(samp.ok ? Color.green : accent, lineWidth: 1.5)
                            .frame(width: samp.box.width * w, height: samp.box.height * h)
                            .position(x: (samp.box.minX + samp.box.width * 0.5) * w,
                                      y: (samp.box.minY + samp.box.height * 0.5) * h)
                    }

                    // Movable Native-Detail Loupe reticle on canvas (position persists across edits)
                    if s.loupeActive {
                        Circle().stroke(Color.cyan, lineWidth: 1.8)
                            .frame(width: 40, height: 40)
                            .overlay(Circle().fill(Color.cyan.opacity(0.12)))
                            .position(x: s.loupePoint.x * w, y: s.loupePoint.y * h)
                            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                                s.loupePoint = CGPoint(
                                    x: min(max(v.location.x / max(w, 1), 0.04), 0.96),
                                    y: min(max(v.location.y / max(h, 1), 0.04), 0.96)
                                )
                            })
                    }

                    // Primary detail bracket (white)
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(.white.opacity(0.92), lineWidth: 1.5)
                        .frame(width: box, height: box * 0.72)
                        .overlay(alignment: .topLeading) {
                            Text("1").font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(.black.opacity(0.7)).foregroundStyle(.white)
                        }
                        .position(x: p.x * w, y: p.y * h)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            m.placeScale(CGPoint(
                                x: min(max(v.location.x / max(w, 1), 0.05), 0.95),
                                y: min(max(v.location.y / max(h, 1), 0.05), 0.95)
                            ))
                        })

                    // Optional pinned secondary detail bracket (coral)
                    if let p2 = s.secondaryPoint {
                        RoundedRectangle(cornerRadius: 2)
                            .stroke(accent, lineWidth: 1.5)
                            .frame(width: box, height: box * 0.72)
                            .overlay(alignment: .topLeading) {
                                Text("2").font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(accent).foregroundStyle(.black)
                            }
                            .position(x: p2.x * w, y: p2.y * h)
                            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                                s.secondaryPoint = CGPoint(
                                    x: min(max(v.location.x / max(w, 1), 0.05), 0.95),
                                    y: min(max(v.location.y / max(h, 1), 0.05), 0.95)
                                )
                            })
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let hovered = s.hoveredStop, s.stripItems.indices.contains(hovered),
                   let val = s.stripItems[hovered].metadata["value"] {
                    Text("Preview · \(s.activeControl.title) \(s.activeControl.format(val))")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
                        .padding(10)
                } else if s.bypassHeld {
                    Text("Bypass · Unadjusted output")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(accent)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
                        .padding(10)
                }
            }
    }

    private func bottomDeck(narrow: Bool) -> some View {
        let current = s.draft.value(for: s.activeControl)
        return VStack(spacing: 8) {
            // Workspace group tabs (Tone | Color | Detail | Inspect) + Profile/Treatment + Readouts bar
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    ForEach(ScanTab.allCases) { tab in
                        let sel = s.tab == tab
                        Button { s.tab = tab } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: sel ? .semibold : .regular))
                                .foregroundStyle(sel ? .white : silver)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(sel ? Color.white.opacity(0.14) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
                Rectangle().fill(hairline).frame(width: 1, height: 16)
                if s.tab == .tone {
                    toneProfileBar
                } else if s.tab == .color {
                    colorTreatmentBar
                } else if s.tab == .detail {
                    detailPresetBar
                } else {
                    inspectOptionsBar
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    if s.tab == .tone {
                        clippingReadoutBar
                    } else if s.tab == .color {
                        colorActionBar
                    } else {
                        Button { s.showScopes.toggle() } label: {
                            Label(s.showScopes ? "Hide scopes" : "Scopes", systemImage: "waveform.path.ecg")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(s.showScopes ? accent : .white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(s.showScopes ? accent.opacity(0.18) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    Button { s.showPresetsSheet = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.below.square.filled.and.square").font(.system(size: 10))
                            Text(s.activePreset != nil ? (s.isActivePresetModified ? "Presets · Mod" : "Presets") : "Presets")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(s.activePreset != nil ? accent : .white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(s.activePreset != nil ? accent.opacity(0.18) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .help("Finish presets (reusable Scan values with strength preview and portable .fcpreset.json import/export)")

                    Button { m.showProofsSheet = true } label: {
                        Image(systemName: m.pinnedProof != nil ? "pin.fill" : "clock.arrow.circlepath")
                            .font(.system(size: 11))
                            .foregroundStyle(m.pinnedProof != nil ? accent : silver)
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .help("Named proofs, persistent edit history, and Pin & Compare")
                }
            }
            .padding(.horizontal, 24).padding(.top, 8)
            if let defName = s.personalDefaultNotice {
                HStack(spacing: 8) {
                    Text("Personal default applied: \(defName) (opt-in, stock defaults unchanged)")
                        .font(.system(size: 10)).foregroundStyle(silver)
                    Spacer()
                    Button("Reset to neutral") { s.clearActivePreset() }
                        .font(.system(size: 10)).foregroundStyle(accent)
                }
                .padding(.horizontal, 24)
            }

            if s.tab == .tone {
                toneControlsBar(current: current)
            } else if s.tab == .color {
                colorControlsBar(current: current)
            } else if s.tab == .detail {
                detailControlsBar(current: current)
            } else if narrow && s.showScopes {
                ScanScopesPanel(scopes: s.scopesData, finish: s.draft, selectedKind: $s.scopeKind)
                    .padding(.horizontal, 24)
            }

            // Five linked previews (dual-detail when secondary point is pinned and not narrow)
            HStack(spacing: 10) {
                let stops = s.activeStops
                ForEach(0..<5, id: \.self) { i in
                    let val = stops[i]
                    let isNearest = abs(val - current) <= s.activeControl.stripStep * 0.25
                    Button { s.adoptStop(i) } label: {
                        VStack(spacing: 4) {
                            Group {
                                if s.stripItems.indices.contains(i) {
                                    let img = s.stripItems[i].image
                                    if let p2 = s.secondaryPoint, !narrow {
                                        VStack(spacing: 2) {
                                            LinkedCrop(image: img, point: primaryPoint)
                                            LinkedCrop(image: img, point: p2)
                                        }
                                    } else {
                                        LinkedCrop(image: img, point: primaryPoint)
                                    }
                                } else {
                                    Rectangle().fill(Color.white.opacity(0.05))
                                }
                            }
                            .frame(height: (s.secondaryPoint != nil && !narrow) ? 92 : 64)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay {
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(isNearest ? accent : hairline, lineWidth: isNearest ? 1.5 : 1)
                            }
                            Text(s.activeControl.format(val, compact: true))
                                .font(.system(size: 10, weight: isNearest ? .semibold : .regular)).monospacedDigit()
                                .foregroundStyle(isNearest ? accent : silver)
                        }
                    }
                    .onHover { inside in s.hoveredStop = inside ? i : (s.hoveredStop == i ? nil : s.hoveredStop) }
                }
            }
            .padding(.horizontal, 24)

            // Fine ruler + chevrons (+ axis end labels when color axis active)
            VStack(spacing: 2) {
                if let ends = s.activeControl.axisEndLabels {
                    HStack {
                        Text(ends.0).font(.system(size: 10)).foregroundStyle(silver)
                        Spacer()
                        Text(ends.1).font(.system(size: 10)).foregroundStyle(silver)
                    }.padding(.horizontal, 28)
                }
                ScanFineRuler(
                    control: s.activeControl,
                    value: current,
                    stops: s.activeStops,
                    onChange: { s.setValue($0, grouped: true) },
                    onEnd: { s.endDrag() },
                    onStep: { delta in s.setValue(current + delta) }
                )
            }
            .padding(.horizontal, 24)

            // Full-range overview rail
            ScanFullRangeRail(
                control: s.activeControl,
                value: current,
                stops: s.activeStops,
                onScrub: { val in
                    s.setValue(val, grouped: true)
                    s.recenterWindow(for: s.activeControl, around: val)
                },
                onEnd: { s.endDrag() }
            )
            .padding(.horizontal, 24).padding(.bottom, 10)
        }
        .buttonStyle(.plain)
    }

    private var toneProfileBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Profile").font(.system(size: 11, weight: .medium)).foregroundStyle(silver)
                ForEach(ScanToneProfile.allCases) { prof in
                    let sel = s.selectedProfile == prof
                    Button { s.selectToneProfile(prof) } label: {
                        Text(prof.title)
                            .font(.system(size: 11, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? .black : silver)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(sel ? accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                if s.selectedProfile != nil {
                    HStack(spacing: 6) {
                        Text("Strength").font(.system(size: 11)).foregroundStyle(silver)
                        Slider(value: Binding(get: { s.profileStrength * 100 },
                                              set: { s.setProfileStrength($0 / 100.0, grouped: true) }),
                               in: 0...100,
                               onEditingChanged: { editing in if !editing { s.endDrag() } })
                        .frame(width: 82)
                        Text("\(Int((s.profileStrength * 100).rounded()))%")
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(accent)
                        Button("Reset") { s.resetToneProfile() }
                            .font(.system(size: 10)).foregroundStyle(silver)
                    }.padding(.leading, 4)
                }
            }
        }
    }

    private var colorTreatmentBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Treatment").font(.system(size: 11, weight: .medium)).foregroundStyle(silver)
                ForEach(ScanColorTreatment.allCases) { treat in
                    let sel = s.selectedColorTreatment == treat
                    Button { s.selectColorTreatment(treat) } label: {
                        Text(treat.title)
                            .font(.system(size: 11, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? .black : silver)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(sel ? accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                if s.selectedColorTreatment != nil {
                    HStack(spacing: 6) {
                        Text("Strength").font(.system(size: 11)).foregroundStyle(silver)
                        Slider(value: Binding(get: { s.colorStrength * 100 },
                                              set: { s.setColorStrength($0 / 100.0, grouped: true) }),
                               in: 0...100,
                               onEditingChanged: { editing in if !editing { s.endDrag() } })
                        .frame(width: 82)
                        Text("\(Int((s.colorStrength * 100).rounded()))%")
                            .font(.system(size: 11)).monospacedDigit().foregroundStyle(accent)
                        Button("Reset") { s.resetColorTreatment() }
                            .font(.system(size: 10)).foregroundStyle(silver)
                    }.padding(.leading, 4)
                }
            }
        }
    }

    private var clippingReadoutBar: some View {
        HStack(spacing: 10) {
            if s.draft.black_clip > 0 || s.draft.white_clip < 100 {
                Text("Input clip: \(String(format: "%.1f", s.clippingStats.input_low_pct))% / \(String(format: "%.1f", s.clippingStats.input_high_pct))%")
                    .font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(s.clippingStats.hasInputDiscard ? accent : silver)
                    .help("Pixels discarded by Black clip / White clip input thresholds (lowering output Whites cannot recover discarded detail)")
            }
            Text("Out R/G/B hi: \(String(format: "%.1f", s.clippingStats.r_high_pct))/\(String(format: "%.1f", s.clippingStats.g_high_pct))/\(String(format: "%.1f", s.clippingStats.b_high_pct))%")
                .font(.system(size: 10)).monospacedDigit()
                .foregroundStyle(s.clippingStats.hasOutputClipping ? accent : silver)
            Text("lo: \(String(format: "%.1f", s.clippingStats.output_low_pct))%")
                .font(.system(size: 10)).monospacedDigit().foregroundStyle(silver)
        }
    }

    private var colorActionBar: some View {
        HStack(spacing: 8) {
            Button {
                s.samplingNeutral.toggle()
                if !s.samplingNeutral { s.neutralSample = nil }
            } label: {
                Label(s.samplingNeutral ? "Click gray patch…" : "Sample neutral", systemImage: "eyedropper")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(s.samplingNeutral ? accent : .white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(s.samplingNeutral ? accent.opacity(0.18) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            }
            Button { s.requestSuggestedBalance(studio: m) } label: {
                Label("Suggested", systemImage: "wand.and.stars")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            }
            Button {
                s.maskPreviewZone = (s.maskPreviewZone == nil) ? s.activeColorZone.rawValue : nil
            } label: {
                Text(s.maskPreviewZone == nil ? "Mask" : "Hide mask")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(s.maskPreviewZone != nil ? accent : silver)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(s.maskPreviewZone != nil ? accent.opacity(0.18) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    @ViewBuilder
    private func toneControlsBar(current: Double) -> some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ScanControl.tonePrimaryControls) { ctrl in controlPill(ctrl) }
                    Divider().frame(height: 18).padding(.horizontal, 2)
                    Button { s.showAdvancedTone.toggle() } label: {
                        HStack(spacing: 4) {
                            Text("Advanced").font(.system(size: 11, weight: .medium))
                            Image(systemName: s.showAdvancedTone ? "chevron.up" : "chevron.down").font(.system(size: 9))
                        }
                        .foregroundStyle(s.showAdvancedTone ? accent : silver)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            Spacer(minLength: 6)
            if abs(current - s.activeControl.resetValue) > 1e-6 {
                Button("Reset \(s.activeControl.shortTitle)") { s.resetControl(s.activeControl) }
                    .font(.system(size: 11)).foregroundStyle(silver)
            }
        }
        .padding(.horizontal, 24)

        if s.showAdvancedTone {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ScanControl.toneAdvancedControls) { ctrl in controlPill(ctrl) }
                        Divider().frame(height: 18).padding(.horizontal, 4)
                        HStack(spacing: 6) {
                            Text("Fade").font(.system(size: 11)).foregroundStyle(silver)
                            Slider(value: Binding(get: { s.fadeMacro }, set: { s.setFadeGlow(fade: $0, grouped: true) }),
                                   in: -100...100, onEditingChanged: { if !$0 { s.endDrag() } })
                            .frame(width: 72)
                            Text("Glow").font(.system(size: 11)).foregroundStyle(silver)
                            Slider(value: Binding(get: { s.glowMacro }, set: { s.setFadeGlow(glow: $0, grouped: true) }),
                                   in: -100...100, onEditingChanged: { if !$0 { s.endDrag() } })
                            .frame(width: 72)
                        }
                        .help("Linked adjustments to Blacks/Shadow roll-off (Fade) and Whites/Highlight roll-off/Highlights (Glow). Optical halation remains in Develop.")
                    }
                }
            }
            .padding(.horizontal, 24)
        }
    }

    @ViewBuilder
    private func colorControlsBar(current: Double) -> some View {
        // Sample Neutral result banner (Current / Half / Full or rejection reason)
        if let samp = s.neutralSample {
            HStack(spacing: 10) {
                if samp.ok {
                    Text(samp.limited ? "Neutral sample (clamped to limit):" : "Neutral sample:")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(samp.limited ? accent : .white)
                    Button("Current") { s.neutralSample = nil }
                        .font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    Button("Half (\(String(format: "%+.2f / %+.2f", samp.halfWarmth, samp.halfTint)))") {
                        s.applyBalance(warmth: samp.halfWarmth, tint: samp.halfTint)
                        s.neutralSample = nil
                    }
                    .font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    Button("Full (\(String(format: "%+.2f / %+.2f", samp.fullWarmth, samp.fullTint)))") {
                        s.applyBalance(warmth: samp.fullWarmth, tint: samp.fullTint)
                        s.neutralSample = nil
                    }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(accent, in: RoundedRectangle(cornerRadius: 4))
                } else {
                    Text(samp.reason).font(.system(size: 11)).foregroundStyle(accent)
                    Button("Dismiss") { s.neutralSample = nil }.font(.system(size: 11)).foregroundStyle(silver)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
        }

        // Row 1: Global Warmth, Tint, Saturation + Linked R-C / G-M / B-Y readout
        let activeW: Double = {
            switch s.activeControl {
            case .shadowsWarmth, .shadowsTint: return s.draft.shadows_warmth
            case .midtonesWarmth, .midtonesTint: return s.draft.midtones_warmth
            case .highlightsWarmth, .highlightsTint: return s.draft.highlights_warmth
            default: return s.draft.warmth
            }
        }()
        let activeT: Double = {
            switch s.activeControl {
            case .shadowsWarmth, .shadowsTint: return s.draft.shadows_tint
            case .midtonesWarmth, .midtonesTint: return s.draft.midtones_tint
            case .highlightsWarmth, .highlightsTint: return s.draft.highlights_tint
            default: return s.draft.tint
            }
        }()
        let linked = ScanMath.linkedColorReadouts(warmth: activeW, tint: activeT)

        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ScanControl.colorGlobalControls) { ctrl in controlPill(ctrl) }
                    Divider().frame(height: 18).padding(.horizontal, 4)
                    // 3-way Tonal Color zone picker + zone warmth/tint pills
                    ForEach(ScanColorZone.allCases) { zone in
                        let sel = s.activeColorZone == zone
                        Button {
                            s.activeColorZone = zone
                            s.activeControl = zone.warmthControl
                            if s.maskPreviewZone != nil { s.maskPreviewZone = zone.rawValue }
                        } label: {
                            Text(zone.title)
                                .font(.system(size: 11, weight: sel ? .semibold : .regular))
                                .foregroundStyle(sel ? .black : silver)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(sel ? Color.white : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    controlPill(s.activeColorZone.warmthControl)
                    controlPill(s.activeColorZone.tintControl)
                }
            }
            Spacer(minLength: 6)
            Text(String(format: "R–C %+.2f · G–M %+.2f · B–Y %+.2f", linked.redCyan, linked.greenMagenta, linked.blueYellow))
                .font(.system(size: 10)).monospacedDigit().foregroundStyle(silver)
            if abs(current - s.activeControl.resetValue) > 1e-6 {
                Button("Reset \(s.activeControl.shortTitle)") { s.resetControl(s.activeControl) }
                    .font(.system(size: 11)).foregroundStyle(silver)
            }
        }
        .padding(.horizontal, 24)

        // Row 2: Tonal range boundary controls (Shadow end, Highlight start, Feather)
        HStack(spacing: 12) {
            Text("Zones").font(.system(size: 10, weight: .medium)).foregroundStyle(silver)
            ForEach(ScanControl.colorRangeControls) { ctrl in controlPill(ctrl) }
            Spacer()
            if s.draft.hasColorChanges {
                Button("Reset Color") { s.resetGroup(.color) }
                    .font(.system(size: 11)).foregroundStyle(silver)
            }
        }
        .padding(.horizontal, 24)
    }

    private var detailPresetBar: some View {
        HStack(spacing: 6) {
            Text("Detail preset").font(.system(size: 11, weight: .medium)).foregroundStyle(silver)
            ForEach(ScanDetailPreset.allCases) { preset in
                Button { s.applyDetailPreset(preset) } label: {
                    Text(preset.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(silver)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            Text(s.inspecting1to1 ? "Native 1:1" : "Reduced preview — check at 1:1 for native detail")
                .font(.system(size: 10)).foregroundStyle(s.inspecting1to1 ? accent : silver)
                .padding(.leading, 6)
        }
    }

    private var inspectOptionsBar: some View {
        HStack(spacing: 10) {
            Text("Surround").font(.system(size: 11, weight: .medium)).foregroundStyle(silver)
            ForEach(ScanSurround.allCases) { sur in
                let sel = s.surround == sur
                Button { s.surround = sur } label: {
                    Text(sur.rawValue)
                        .font(.system(size: 11, weight: sel ? .semibold : .regular))
                        .foregroundStyle(sel ? .black : silver)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(sel ? accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            Divider().frame(height: 16)
            Button { s.loupeActive.toggle() } label: {
                Label(s.loupeActive ? "Hide Loupe" : "Native Loupe", systemImage: "magnifyingglass.circle")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(s.loupeActive ? accent : .white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(s.loupeActive ? accent.opacity(0.18) : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
            }
            Text("Surround, Loupe & Scopes never appear in saved photos.")
                .font(.system(size: 10)).foregroundStyle(silver)
        }
    }

    private func detailControlsBar(current: Double) -> some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ScanControl.detailControls) { ctrl in controlPill(ctrl) }
                }
            }
            Spacer(minLength: 6)
            if s.draft.hasDetailChanges {
                Button("Reset Detail") { s.resetGroup(.detail) }
                    .font(.system(size: 11)).foregroundStyle(silver)
            }
        }
        .padding(.horizontal, 24)
    }

    private var loupeSideCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Native Detail Loupe").font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(s.loupeLoading ? "Preview" : "1:1 Native")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(s.loupeLoading ? accent : Color.white.opacity(0.65))
            }
            Group {
                if let img = s.loupeImage {
                    Image(nsImage: img).interpolation(.none).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.cyan.opacity(0.65), lineWidth: 1))
        }
        .padding(10)
        .background(Color(red: 0.08, green: 0.08, blue: 0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    private var suggestedBalanceSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Suggested Balance").font(.headline)
                Spacer()
                Button("Close") { s.showSuggestSheet = false }
            }
            if let sug = s.balanceSuggestion {
                if sug.withheld {
                    Text(sug.reason).font(.system(size: 12)).foregroundStyle(accent)
                } else {
                    Text("Select a starting balance proof (confidence \(Int((sug.confidence * 100).rounded()))%).")
                        .font(.system(size: 12)).foregroundStyle(silver)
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
                                    .foregroundStyle(cand.available ? .white : silver.opacity(0.45))
                                Text(cand.available ? String(format: "W %+.2f · T %+.2f", cand.warmth, cand.tint) : "Withheld")
                                    .font(.system(size: 10)).monospacedDigit()
                                    .foregroundStyle(cand.available ? silver : accent)
                            }
                            .padding(8)
                            .background(Color.white.opacity(cand.available ? 0.06 : 0.02), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(!cand.available)
                    }
                }
            }
        }
        .padding(18).frame(width: 720).background(graphite).foregroundStyle(.white)
    }

    private func controlPill(_ ctrl: ScanControl) -> some View {
        let selected = s.activeControl == ctrl
        let val = s.draft.value(for: ctrl)
        let modified = abs(val - ctrl.resetValue) > 1e-6
        return Button {
            if selected {
                numericText = ctrl.format(val, compact: true)
                showNumeric = true
            } else {
                s.activeControl = ctrl
            }
        } label: {
            HStack(spacing: 5) {
                Text(ctrl.shortTitle).font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .white : silver)
                Text(ctrl.format(val, compact: true))
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(modified ? accent : silver)
            }
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(selected ? Color.white.opacity(0.11) : Color.white.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.white.opacity(0.30) : hairline, lineWidth: 1))
        }
        .accessibilityLabel(ctrl.accessibilityText(for: val))
        .popover(isPresented: Binding(get: { showNumeric && selected }, set: { showNumeric = $0 })) {
            numericPopover(ctrl)
        }
    }

    private func numericPopover(_ ctrl: ScanControl) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ctrl.title).font(.headline)
            HStack {
                TextField("Value", text: $numericText)
                    .textFieldStyle(.roundedBorder).frame(width: 100)
                    .onSubmit {
                        if let v = Double(numericText.trimmingCharacters(in: .whitespaces)) {
                            s.setValue(v, for: ctrl)
                        }
                        showNumeric = false
                    }
                if !ctrl.unit.isEmpty { Text(ctrl.unit).foregroundStyle(silver) }
            }
            HStack {
                Button("Reset (\(ctrl.format(ctrl.resetValue)))") {
                    s.resetControl(ctrl)
                    showNumeric = false
                }
                Spacer()
                Button("Set") {
                    if let v = Double(numericText.trimmingCharacters(in: .whitespaces)) {
                        s.setValue(v, for: ctrl)
                    }
                    showNumeric = false
                }
            }
        }.padding(14).frame(width: 220)
    }

    private var negativeOutputsGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Picker("Compare", selection: $s.outputCompareMode) {
                    ForEach(ScanOutputCompareMode.allCases) { cm in Text(cm.title).tag(cm) }
                }.pickerStyle(.segmented).frame(width: 240)
                Toggle("Linked detail", isOn: $s.outputLinkedDetail)
                    .toggleStyle(.button).font(.system(size: 11))
                Spacer()
                Text("Development, grain seed, crop & Lab Tech totals held fixed across all four outputs.")
                    .font(.system(size: 11)).foregroundStyle(silver)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(Array(NegativeOutputCode.allCases.enumerated()), id: \.element.id) { idx, out in
                    let isSelected = s.draftOutputCode == out.rawValue
                    let isNative = s.nativeOutputCode == out.rawValue
                    let hasSaved = s.draftPerOutput[out.rawValue].map { !$0.isIdentity } ?? false
                    let printEV = (s.outputMeta.indices.contains(idx) ? s.outputMeta[idx]["print_ev"] as? Double : nil) ?? 0
                    Button {
                        s.selectNegativeOutput(out.rawValue, studio: m)
                    } label: {
                        VStack(spacing: 6) {
                            Group {
                                if s.outputImages.indices.contains(idx) {
                                    if s.outputLinkedDetail {
                                        LinkedCrop(image: s.outputImages[idx], point: primaryPoint)
                                    } else {
                                        Image(nsImage: s.outputImages[idx])
                                            .resizable().aspectRatio(contentMode: .fit)
                                    }
                                } else {
                                    Rectangle().fill(Color.white.opacity(0.05))
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSelected ? accent : hairline, lineWidth: isSelected ? 2 : 1))
                            HStack(spacing: 6) {
                                Text(out.title).font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .white : silver)
                                if isNative {
                                    Text("Native").font(.system(size: 9, weight: .semibold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                                }
                                if isSelected {
                                    Text("Active").font(.system(size: 9, weight: .semibold)).foregroundStyle(.black)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(accent, in: RoundedRectangle(cornerRadius: 3))
                                }
                                if hasSaved {
                                    Text("Finished").font(.system(size: 9)).foregroundStyle(accent)
                                }
                                Spacer()
                                Text(String(format: "Paper %+.2f EV", printEV))
                                    .font(.system(size: 10)).monospacedDigit().foregroundStyle(silver)
                            }
                        }
                        .padding(8)
                        .background(Color.white.opacity(isSelected ? 0.06 : 0.02), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func applyAndClose() {
        s.cancelTasks()
        m.applyScanDraft(s.draft, outputPaper: s.isNegative ? s.draftOutputCode : nil)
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
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        // Relative to image width handled in outer GeometryReader via below overlay
                    })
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

    var body: some View {
        let lo = stops.first ?? control.low
        let hi = stops.last ?? control.high
        let span = max(hi - lo, 1e-6)
        let frac = min(max((value - lo) / span, 0), 1)
        HStack(spacing: 8) {
            Button { onStep(-control.fineStep) } label: {
                Image(systemName: "chevron.left").frame(width: 20, height: 22)
            }.foregroundStyle(silver).accessibilityLabel("Decrease \(control.title)")
            GeometryReader { g in
                Canvas { ctx, size in
                    let ticks = 32
                    for i in 0...ticks {
                        let x = CGFloat(i) / CGFloat(ticks) * size.width
                        let major = i % 8 == 0
                        let h: CGFloat = major ? 12 : 6
                        let y = (size.height - h) * 0.5
                        ctx.fill(Path(CGRect(x: x - 0.5, y: y, width: 1, height: h)),
                                 with: .color(major ? .white.opacity(0.55) : .white.opacity(0.22)))
                    }
                    let px = CGFloat(frac) * size.width
                    FilmIdentity.drawIndex(in: &ctx, x: px)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let f = min(max(v.location.x / max(g.size.width, 1), 0), 1)
                        onChange(control.clamp(lo + f * span))
                    }
                    .onEnded { _ in onEnd() })
            }.frame(height: 24)
            Button { onStep(control.fineStep) } label: {
                Image(systemName: "chevron.right").frame(width: 20, height: 22)
            }.foregroundStyle(silver).accessibilityLabel("Increase \(control.title)")
        }
    }
}

private struct ScanFullRangeRail: View {
    let control: ScanControl
    let value: Double
    let stops: [Double]
    let onScrub: (Double) -> Void
    let onEnd: () -> Void

    var body: some View {
        let domain = max(control.high - control.low, 1e-6)
        let vFrac = min(max((value - control.low) / domain, 0), 1)
        let rFrac = min(max((control.resetValue - control.low) / domain, 0), 1)
        let winLo = min(max(((stops.first ?? control.low) - control.low) / domain, 0), 1)
        let winHi = min(max(((stops.last ?? control.high) - control.low) / domain, 0), 1)
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.10)).frame(height: 4)
                // Active 5-stop window aperture
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.white.opacity(0.18))
                    .frame(width: max(8, CGFloat(winHi - winLo) * w), height: 10)
                    .offset(x: CGFloat(winLo) * w)
                // Reset mark
                Rectangle().fill(Color.white.opacity(0.45)).frame(width: 1, height: 10)
                    .offset(x: CGFloat(rFrac) * w)
                // Active coral handle
                RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: 3, height: 14)
                    .offset(x: CGFloat(vFrac) * w - 1.5)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let f = min(max(v.location.x / max(w, 1), 0), 1)
                    onScrub(control.clamp(control.low + f * domain))
                }
                .onEnded { _ in onEnd() })
        }.frame(height: 18)
    }
}
