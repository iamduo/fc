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

struct ScanDeck: View {
    let session: Session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let entryEdit: Edit
    private let baseEdit: Edit
    private let initialDraft: ScanFinish

    @State private var draft: ScanFinish
    @State private var audition: Double?
    @State private var macroAudition: ScanFinish?
    @State private var draftHistory: [ScanFinish] = []
    @State private var draftFuture: [ScanFinish] = []
    @State private var activeControl: ScanControl = .exposure
    @State private var stripCenters: [ScanControl: Double]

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

    init(session: Session) {
        self.session = session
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
        self.entryEdit = entry
        self.baseEdit = base
        self.initialDraft = start
        _draft = State(initialValue: start)
        var centers: [ScanControl: Double] = [:]
        for c in ScanControl.toneFields {
            centers[c] = c.alignCenter(c.resetValue, for: start.value(for: c))
        }
        _stripCenters = State(initialValue: centers)
        _primaryPoint = State(initialValue: session.point)
    }

    private var bypassing: Bool { holdingBypass || accessibleBypass }
    private var showingClipping: Bool { holdingClipping || accessibleClipping }
    private var isDirty: Bool { draft != initialDraft }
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
        switch session.stock.effectivePaper(entryEdit.paper) {
        case "crystal_archive": return "Crystal Archive"
        case "kodak_2383": return "Kodak 2383"
        case "lab_scan_m": return "Lab Scan M"
        default: return "Endura"
        }
    }
    private var comparisonModes: [ScanComparisonMode] {
        session.stock.slide ? [.adjusted, .original, .wipe, .lightbox] : [.adjusted, .original, .wipe]
    }
    private var aspect: CGFloat { session.aspect }

    private func editFor(scan: ScanFinish?, lightbox: Bool = false) -> Edit {
        var copy = baseEdit
        if lightbox && session.stock.slide {
            copy.slideView = "lightbox"
            copy.scan = nil
        } else {
            copy.scan = scan.flatMap { $0.isIdentity ? nil : $0 }
        }
        return copy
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

    private func alignCenters(for value: ScanFinish, recenterActive: Bool = false) {
        for c in ScanControl.toneFields {
            let v = value.value(for: c)
            if recenterActive && c == activeControl {
                let half = 2.0 * c.stripStep
                stripCenters[c] = max(c.low + half, min(c.high - half, v))
            } else {
                stripCenters[c] = c.alignCenter(stripCenters[c] ?? c.resetValue, for: v)
            }
        }
    }

    private enum CommitSource {
        case manual(ScanControl?)
        case profile
        case fadeGlow
        case reset
    }

    private func commit(_ next: ScanFinish, recenter: Bool = false, source: CommitSource = .manual(nil)) {
        audition = nil
        macroAudition = nil
        switch source {
        case .manual(let control):
            // Keep Fade/Glow macros non-cumulative after manual tweaks; their resolved values stay in draft.
            if fadeGlowEntry != nil || fadeValue != 0 || glowValue != 0 {
                fadeGlowEntry = nil
                fadeValue = 0
                glowValue = 0
            }
            if selectedProfile != nil, var entry = profileEntry {
                if let control, control == .exposure || !ScanControl.toneFields.contains(control) {
                    // Sync non-shaped controls into profileEntry so Strength never reverts Exposure or Color.
                    entry.set(next.value(for: control), for: control)
                    profileEntry = entry
                } else {
                    profileRefined = true
                }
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
        case .reset:
            selectedProfile = nil
            profileEntry = nil
            profileStrength = 1.0
            profileRefined = false
            fadeGlowEntry = nil
            fadeValue = 0
            glowValue = 0
        }
        if next == draft {
            if recenter { alignCenters(for: draft, recenterActive: true) }
            return
        }
        draftHistory.append(draft)
        if draftHistory.count > 80 { draftHistory.removeFirst() }
        draftFuture.removeAll()
        draft = next
        alignCenters(for: next, recenterActive: recenter)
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
        draftFuture.append(draft)
        draft = prev
        alignCenters(for: prev)
    }

    private func draftRedo() {
        guard let next = draftFuture.popLast() else { return }
        audition = nil
        macroAudition = nil
        fadeGlowEntry = nil
        fadeValue = 0
        glowValue = 0
        if selectedProfile != nil { profileRefined = true }
        draftHistory.append(draft)
        draft = next
        alignCenters(for: next)
    }

    private func resetControl(_ control: ScanControl) {
        commit(draft.with(control.resetValue, for: control),
               recenter: control == activeControl,
               source: .manual(control))
    }

    private func resetToneGroup() {
        var next = draft
        next.resetTone()
        commit(next, recenter: true, source: .reset)
    }

    private func resetAllScan() {
        commit(.identity, recenter: true, source: .reset)
    }

    // MARK: - Tone Profile actions (always non-cumulative relative to profileEntry)

    private func selectToneProfile(_ profile: ScanToneProfile) {
        let base = profileEntry ?? draft
        if profileEntry == nil {
            profileEntry = base
        }
        selectedProfile = profile
        if profileStrength <= 0.001 { profileStrength = 1.0 }
        let resolved = profile.apply(to: base, strength: profileStrength)
        commit(resolved, recenter: false, source: .profile)
    }

    private func previewProfileStrength(_ strength: Double) {
        let clamped = (max(0.0, min(1.0, strength)) * 100.0).rounded() / 100.0
        profileStrength = clamped
        guard let profile = selectedProfile, let entry = profileEntry else { return }
        macroAudition = profile.apply(to: entry, strength: clamped)
    }

    private func commitProfileStrength() {
        guard let profile = selectedProfile, let entry = profileEntry else {
            macroAudition = nil
            return
        }
        let resolved = profile.apply(to: entry, strength: profileStrength)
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
        commit(restored, recenter: false, source: .reset)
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

    private func applyAndDismiss() {
        session.point = primaryPoint
        session.update { edit in
            if edit.parentStock.slide {
                edit.slideView = "lab_scan"
            }
            edit.storeScan(draft.isIdentity ? nil : draft)
        }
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
        GeometryReader { geo in
            let sideInspector = geo.size.width > geo.size.height && geo.size.width >= 900
            let inspectorWidth = min(416, max(340, geo.size.width * 0.355))
            let compact = geo.size.width < 655
            VStack(spacing: 0) {
                topBar(sideInspector: sideInspector, compact: compact)
                Rectangle().fill(Color.rule).frame(height: 0.5)
                if sideInspector {
                    HStack(spacing: 0) {
                        canvasSection(tileAspect: tileAspect(for: inspectorWidth - 36))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 18).padding(.vertical, 14)
                        Rectangle().fill(Color.rule).frame(width: 0.5)
                        inspectorPanel(width: inspectorWidth)
                            .frame(width: inspectorWidth)
                    }
                } else {
                    VStack(spacing: 0) {
                        canvasSection(tileAspect: tileAspect(for: geo.size.width - (compact ? 28 : 48)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, compact ? 14 : 24)
                            .padding(.vertical, 10)
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        portraitDeck(width: geo.size.width, height: geo.size.height, compact: compact)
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
        .confirmationDialog("Unfinished Scan changes", isPresented: $showNavigationGuard, titleVisibility: .visible) {
            Button("Apply") { applyAndDismiss() }
            Button("Discard", role: .destructive) { dismiss() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text("Apply these post-development Scan adjustments to \(outputTitle), or discard your draft?")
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
                Text(outputTitle + (draft.isIdentity ? "  ·  Unadjusted" : "  ·  Modified"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(draft.isIdentity ? Color.silver : Color.marker)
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

    private func comparisonBar(compact: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(comparisonModes) { item in
                let selected = comparison == item
                Button { comparison = item } label: {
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
        }
    }

    // MARK: - Canvas

    private func canvasSection(tileAspect: CGFloat) -> some View {
        ScanCanvas(
            frame: session.frame,
            aspect: aspect,
            printWidth: session.printSize.width,
            adjustedEdit: adjustedEdit,
            unadjustedEdit: unadjustedEdit,
            lightboxEdit: lightboxEdit,
            comparison: bypassing ? .original : comparison,
            bypassing: bypassing,
            showingClipping: showingClipping,
            adjusting: isAdjusting,
            tileAspect: tileAspect,
            zoom: $zoom,
            primaryPoint: $primaryPoint,
            secondaryPoint: $secondaryPoint,
            placingSecondary: $placingSecondary,
            wipeSplit: $wipeSplit,
            canvasSize: $canvasSize
        )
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

    // MARK: - Landscape Side Inspector

    private func inspectorPanel(width: CGFloat) -> some View {
        let stripWidth = width - 36
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        SectionCaption("Tone")
                        Text("Post-development finish")
                            .font(.system(size: 13)).foregroundStyle(Color.silver)
                    }
                    Spacer()
                    if draft.hasToneChanges {
                        Button("Reset Tone") { resetToneGroup() }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.silver)
                            .frame(minHeight: 34)
                            .accessibilityIdentifier("scan-reset-tone")
                    }
                    Button("Reset Scan") { resetAllScan() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(draft.isIdentity ? Color.silver.opacity(0.4) : Color.marker)
                        .frame(minHeight: 34)
                        .disabled(draft.isIdentity)
                        .accessibilityIdentifier("scan-reset")
                }

                Rectangle().fill(Color.rule).frame(height: 0.5)

                scaleSection(stripWidth: stripWidth, compact: false)

                Rectangle().fill(Color.rule).frame(height: 0.5)

                toneCurveAndClippingSection(compact: false)

                Rectangle().fill(Color.rule).frame(height: 0.5)

                toneProfileSection(compact: false)

                Rectangle().fill(Color.rule).frame(height: 0.5)

                fadeGlowSection(compact: false)

                Rectangle().fill(Color.rule).frame(height: 0.5)

                advancedToneSection(compact: false)

                Rectangle().fill(Color.rule).frame(height: 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    SectionCaption("Inspection")
                    zoomAndPinControls(compact: false)
                    if placingSecondary {
                        Text("Tap the photograph to place Detail 2, or drag either bracket.")
                            .font(.caption).foregroundStyle(Color.marker)
                    } else if secondaryPoint != nil {
                        Text("Drag bracket 1 (white) or bracket 2 (coral) to compare two regions across all five stops.")
                            .font(.caption).foregroundStyle(Color.silver)
                    } else {
                        Text("Developed emulsion and film exposure stay locked while adjusting Scan tone.")
                            .font(.caption).foregroundStyle(Color.silver)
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
                        Text(deckCollapsed ? "\(activeControl.title)  \(activeControl.format(activeVal))" : "Tone")
                            .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .frame(minHeight: 38).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-deck-toggle")
                .accessibilityLabel(deckCollapsed ? "Expand Scan controls" : "Collapse Scan controls")

                Spacer(minLength: 4)

                comparisonBar(compact: compact)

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

            if !deckCollapsed {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        scaleSection(stripWidth: stripWidth, compact: compact)
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        toneCurveAndClippingSection(compact: compact)
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        toneProfileSection(compact: compact)
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        fadeGlowSection(compact: compact)
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        advancedToneSection(compact: compact)
                        Rectangle().fill(Color.rule).frame(height: 0.5)
                        zoomAndPinControls(compact: compact)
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

    // MARK: - Primary 5-Control Visual Scale

    private func scaleSection(stripWidth: CGFloat, compact: Bool) -> some View {
        ScanVisualScale(
            frame: session.frame,
            aspect: aspect,
            primaryControls: ScanControl.tonePrimaryControls,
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
        return HStack(spacing: 8) {
            Button { onOpenPrecision(activeControl) } label: {
                HStack(spacing: 6) {
                    if isAdvanced {
                        Text("ADV")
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
        return String(format: "%.2f", val)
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

// MARK: - Scan Preview Canvas (with non-destructive Hold Clipping Overlay)

private struct ScanCanvas: View {
    let frame: Frame
    let aspect: CGFloat
    let printWidth: CGFloat
    let adjustedEdit: Edit
    let unadjustedEdit: Edit
    let lightboxEdit: Edit
    let comparison: ScanComparisonMode
    let bypassing: Bool
    let showingClipping: Bool
    let adjusting: Bool
    let tileAspect: CGFloat
    @Binding var zoom: Zoom
    @Binding var primaryPoint: CGPoint
    @Binding var secondaryPoint: CGPoint?
    @Binding var placingSecondary: Bool
    @Binding var wipeSplit: CGFloat
    @Binding var canvasSize: CGSize

    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var pan: CGSize = .zero
    @State private var draggingSecondary = false
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeResolution: Resolution {
        if adjusting { return .interactive }
        return (zoom.showingPixels || zoom.factor > 1) ? .native : .proof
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
                                  clippingOverlay: showingClipping)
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
                                      clippingOverlay: showingClipping)
                            PrintView(frame: frame, edit: unadjustedEdit, crop: region, destRect: rect,
                                      resolution: activeResolution, pane: .detail, moving: moving,
                                      clippingOverlay: showingClipping)
                                .mask(alignment: .leading) {
                                    Rectangle().frame(width: visible.minX + visible.width * wipeSplit)
                                }
                        }
                    }

                    // Primary & optional secondary detail brackets
                    ZStack(alignment: .topLeading) {
                        Brackets(crop: primaryCrop.scanRelative(to: region))
                        if let secondaryCrop {
                            SecondaryBrackets(crop: secondaryCrop.scanRelative(to: region))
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
                    if showingClipping {
                        clippingLegendPill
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
                    guard pinch == nil, zoom.factor <= 1, rect.contains(value.startLocation) else { return }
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
                guard rect.contains(tap.location) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    zoom.center(normalized(tap.location, rect), in: port, factor: zoom.factor != 1 ? 1 : 2)
                }
            })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard rect.contains(tap.location) else { return }
                let p = normalized(tap.location, rect)
                if placingSecondary {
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
                    zoom.actual(primaryPoint, port: nextPort, pixels: printWidth, scale: displayScale)
                } else {
                    zoom.settle(in: Viewport(size: next, aspect: aspect))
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
