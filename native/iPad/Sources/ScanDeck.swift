import SwiftUI

private extension CGRect {
    func scanRelative(to rect: CGRect) -> CGRect {
        CGRect(x: (minX - rect.minX) / max(1e-6, rect.width),
               y: (minY - rect.minY) / max(1e-6, rect.height),
               width: width / max(1e-6, rect.width),
               height: height / max(1e-6, rect.height))
    }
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
    @State private var draftHistory: [ScanFinish] = []
    @State private var draftFuture: [ScanFinish] = []
    @State private var activeControl: ScanControl = .exposure
    @State private var stripCenters: [ScanControl: Double]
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
        for c in ScanControl.milestone1Controls {
            centers[c] = c.alignCenter(c.resetValue, for: start.value(for: c))
        }
        _stripCenters = State(initialValue: centers)
        _primaryPoint = State(initialValue: session.point)
    }

    private var bypassing: Bool { holdingBypass || accessibleBypass }
    private var isDirty: Bool { draft != initialDraft }
    private var canDraftUndo: Bool { !draftHistory.isEmpty }
    private var canDraftRedo: Bool { !draftFuture.isEmpty }
    private var liveDraft: ScanFinish {
        guard let audition else { return draft }
        return draft.with(audition, for: activeControl)
    }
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

    private func alignCenters(for value: ScanFinish, recenterActive: Bool = false) {
        for c in ScanControl.milestone1Controls {
            let v = value.value(for: c)
            if recenterActive && c == activeControl {
                let half = 2.0 * c.stripStep
                stripCenters[c] = max(c.low + half, min(c.high - half, v))
            } else {
                stripCenters[c] = c.alignCenter(stripCenters[c] ?? c.resetValue, for: v)
            }
        }
    }

    private func commit(_ next: ScanFinish, recenter: Bool = false) {
        audition = nil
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
        commit(draft.with(value, for: activeControl), recenter: recenter)
    }

    private func draftUndo() {
        guard let prev = draftHistory.popLast() else { return }
        audition = nil
        draftFuture.append(draft)
        draft = prev
        alignCenters(for: prev)
    }

    private func draftRedo() {
        guard let next = draftFuture.popLast() else { return }
        audition = nil
        draftHistory.append(draft)
        draft = next
        alignCenters(for: next)
    }

    private func resetControl(_ control: ScanControl) {
        commit(draft.with(control.resetValue, for: control), recenter: control == activeControl)
    }

    private func resetAllScan() {
        commit(.identity, recenter: true)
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
            let inspectorWidth = min(404, max(332, geo.size.width * 0.345))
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
                        portraitDeck(width: geo.size.width, compact: compact)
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
                onPreview: { audition = $0 },
                onCommit: { val in
                    commit(draft.with(val, for: control), recenter: true)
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

    private func topBar(sideInspector: Bool, compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 12) {
            Button { requestCancel() } label: {
                Text("Cancel")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.silver)
                    .frame(minWidth: 58, minHeight: 44)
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

            Spacer(minLength: 8)

            if sideInspector {
                comparisonBar(compact: false)
                Spacer(minLength: 8)
            }

            HStack(spacing: 2) {
                Button { draftUndo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 18))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-undo")
                .accessibilityLabel("Undo Scan change")
                .disabled(!canDraftUndo).opacity(canDraftUndo ? 1 : 0.42)
                .keyboardShortcut("z")

                Button { draftRedo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 18))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-redo")
                .accessibilityLabel("Redo Scan change")
                .disabled(!canDraftRedo).opacity(canDraftRedo ? 1 : 0.42)
                .keyboardShortcut("z", modifiers: [.command, .shift])

                bypassButton(compact: compact)

                Button { applyAndDismiss() } label: {
                    Text("Apply")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("scan-apply")
                .padding(.leading, 6)
            }
        }
        .padding(.horizontal, compact ? 14 : 22)
        .frame(height: 60)
    }

    private func bypassButton(compact: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: bypassing ? "eye.slash.fill" : "eye")
                .font(.system(size: 14, weight: .medium))
            if !compact {
                Text("Bypass").font(.system(size: 14, weight: .medium))
            }
        }
        .foregroundStyle(bypassing ? Color.marker : .white)
        .padding(.horizontal, compact ? 10 : 12)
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
                        .padding(.horizontal, compact ? 8 : 12)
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
            adjusting: audition != nil,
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

    private func inspectorPanel(width: CGFloat) -> some View {
        let stripWidth = width - 36
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        SectionCaption("Tone · Milestone 1")
                        Text("Post-development finish")
                            .font(.system(size: 14)).foregroundStyle(Color.silver)
                    }
                    Spacer()
                    Button("Reset Scan") { resetAllScan() }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(draft.isIdentity ? Color.silver.opacity(0.4) : Color.marker)
                        .frame(minHeight: 38)
                        .disabled(draft.isIdentity)
                        .accessibilityIdentifier("scan-reset")
                }

                Rectangle().fill(Color.rule).frame(height: 0.5)

                scaleSection(stripWidth: stripWidth, compact: false)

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

    private func portraitDeck(width: CGFloat, compact: Bool) -> some View {
        let margin: CGFloat = compact ? 14 : 24
        let stripWidth = max(240, width - 2 * margin)
        let activeVal = liveDraft.value(for: activeControl)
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
                VStack(spacing: 6) {
                    scaleSection(stripWidth: stripWidth, compact: compact)
                    zoomAndPinControls(compact: compact)
                }
                .padding(.horizontal, margin)
                .padding(.bottom, 16)
            } else {
                Spacer().frame(height: 10)
            }
        }
    }

    private func scaleSection(stripWidth: CGFloat, compact: Bool) -> some View {
        ScanVisualScale(
            frame: session.frame,
            aspect: aspect,
            controls: ScanControl.milestone1Controls,
            activeControl: $activeControl,
            draft: draft,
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
}

private struct ScanVisualScale: View {
    let frame: Frame
    let aspect: CGFloat
    let controls: [ScanControl]
    @Binding var activeControl: ScanControl
    let draft: ScanFinish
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
    private var activeValue: Double { audition ?? currentValue }
    private var tileWidth: CGFloat { max(44, (stripWidth - 12) / 5) }
    private var tileHeight: CGFloat {
        min(86, max(54, tileWidth * (secondaryPoint != nil ? 0.72 : 0.62)))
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
        VStack(spacing: 4) {
            controlHeader
            previewStrip
            fineRuler
            fullRangeRail
        }
        .frame(width: stripWidth)
        .onChange(of: sweeping || adjustingRuler || scrubbingRange) { _, active in
            if !active { audition = nil }
        }
    }

    private var controlHeader: some View {
        HStack(spacing: 6) {
            ForEach(controls) { c in
                let selected = c == activeControl
                let val = selected ? activeValue : draft.value(for: c)
                let changed = abs(draft.value(for: c) - c.resetValue) > 1e-6
                HStack(spacing: 4) {
                    Button {
                        if selected {
                            onOpenPrecision(c)
                        } else {
                            audition = nil
                            activeControl = c
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(compact ? c.shortTitle : c.title)
                                .foregroundStyle(selected ? Color.white : .silver)
                            Text(c.format(val, compact: compact))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Color.marker : (changed ? .white : .silver))
                        }
                        .font(.system(size: compact ? 13 : 15, weight: selected ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.78)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("scan-control-\(c.rawValue)")
                    .accessibilityLabel(c.accessibilityText(for: val))
                    .accessibilityHint(selected ? "Tap to enter a numeric value" : "Select \(c.title)")
                    .accessibilityAddTraits(selected ? .isSelected : [])

                    if changed && selected {
                        Button { onResetControl(c) } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.silver)
                                .frame(width: 30, height: 34)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("scan-reset-\(c.rawValue)")
                        .accessibilityLabel("Reset \(c.title)")
                    }
                }
                .padding(.horizontal, 8)
                .background(selected ? Color.white.opacity(0.08) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(selected ? Color.marker : Color.rule)
                        .frame(height: selected ? 2 : 0.5)
                }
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
                    ForEach(quickStops, id: \.self) { stop in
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

private struct ScanCanvas: View {
    let frame: Frame
    let aspect: CGFloat
    let printWidth: CGFloat
    let adjustedEdit: Edit
    let unadjustedEdit: Edit
    let lightboxEdit: Edit
    let comparison: ScanComparisonMode
    let bypassing: Bool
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
                                  resolution: activeResolution, pane: .main, moving: moving)
                    case .original:
                        PrintView(frame: frame, edit: unadjustedEdit, crop: region, destRect: rect,
                                  resolution: activeResolution, pane: .main, moving: moving)
                    case .lightbox:
                        PrintView(frame: frame, edit: lightboxEdit, crop: region, destRect: rect,
                                  resolution: activeResolution, pane: .main, moving: moving)
                    case .wipe:
                        ZStack(alignment: .leading) {
                            PrintView(frame: frame, edit: adjustedEdit, crop: region, destRect: rect,
                                      resolution: activeResolution, pane: .main, moving: moving)
                            PrintView(frame: frame, edit: unadjustedEdit, crop: region, destRect: rect,
                                      resolution: activeResolution, pane: .detail, moving: moving)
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
                statusBadge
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
