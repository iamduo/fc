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
    @Published var secondaryPoint: CGPoint? = nil
    @Published var inspecting1to1 = false
    @Published var detailImage: NSImage? = nil
    @Published var mainImage: NSImage? = nil
    @Published var originalImage: NSImage? = nil
    @Published var lightboxImage: NSImage? = nil
    @Published var stripItems: [ProofItem] = []
    @Published var hoveredStop: Int? = nil
    @Published var windowCenters: [ScanControl: Double] = [:]
    @Published var busy = false
    @Published var error = ""
    @Published var confirmLeave = false

    let entryFinish: ScanFinish
    let isReversal: Bool
    let outputLabel: String
    private var past: [ScanFinish] = []
    private var future: [ScanFinish] = []
    private var dragRecorded = false
    private var mainTask: Task<Void, Never>?
    private var stripTask: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?

    init(studio: Studio) {
        let existing = studio.edit.scanForScanWorkspace()
        self.entryFinish = existing
        self.draft = existing
        self.isReversal = studio.edit.material == "reversal"
        if isReversal {
            self.outputLabel = "\(studio.edit.stockName) · Lab Scan"
        } else {
            self.outputLabel = "\(studio.edit.stockName) · \(studio.edit.outputCaption)"
        }
        for c in ScanControl.allCases {
            windowCenters[c] = c.alignCenter(c.resetValue, for: existing.value(for: c))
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

    func cancelTasks() {
        mainTask?.cancel()
        stripTask?.cancel()
        detailTask?.cancel()
    }

    func loadInitial(studio: Studio) {
        mainTask?.cancel()
        let currentDraft = draft
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        mainTask = Task {
            busy = true
            defer { if !Task.isCancelled { busy = false } }
            do {
                let img = try await studio.renderScanPreview(
                    scan: currentDraft.isIdentity ? nil : currentDraft,
                    slideViewOverride: viewOverride,
                    bypass: false, edge: 1160
                )
                if !Task.isCancelled { self.mainImage = img; self.error = "" }
                let orig = try await studio.renderScanPreview(
                    scan: nil, slideViewOverride: viewOverride, bypass: true, edge: 1160
                )
                if !Task.isCancelled { self.originalImage = orig }
                if isReversal {
                    let box = try await studio.renderScanPreview(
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
        let viewOverride: String? = isReversal ? "lab_scan" : nil
        mainTask = Task {
            busy = true
            defer { if !Task.isCancelled { busy = false } }
            do {
                let img = try await studio.renderScanPreview(
                    scan: bypass ? nil : currentDraft,
                    slideViewOverride: viewOverride,
                    bypass: bypass,
                    edge: edge
                )
                if !Task.isCancelled {
                    self.mainImage = img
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
                    slideViewOverride: isReversal ? "lab_scan" : nil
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

    init(m: Studio, titleInset: CGFloat) {
        self.m = m
        self.titleInset = titleInset
        self._s = StateObject(wrappedValue: ScanSession(studio: m))
    }

    private var primaryPoint: CGPoint { m.scalePoint ?? CGPoint(x: 0.5, y: 0.5) }

    private var displayedImage: NSImage? {
        if let hovered = s.hoveredStop, s.stripItems.indices.contains(hovered) {
            return s.stripItems[hovered].image
        }
        if s.bypassHeld { return s.originalImage ?? s.mainImage }
        switch s.comparison {
        case .adjusted: return s.mainImage ?? s.originalImage
        case .original: return s.originalImage ?? s.mainImage
        case .lightbox: return s.lightboxImage ?? s.originalImage ?? s.mainImage
        case .wipe: return s.mainImage ?? s.originalImage
        }
    }

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 1120
            VStack(spacing: 0) {
                topBar
                Rectangle().fill(hairline).frame(height: 1)
                if !s.error.isEmpty {
                    HStack {
                        Text(s.error).lineLimit(2)
                        Spacer()
                        Button("Dismiss") { s.error = "" }
                    }.padding(10).background(accent.opacity(0.15))
                }
                canvasArea(narrow: narrow)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 24).padding(.vertical, 16)
                Rectangle().fill(hairline).frame(height: 1).padding(.horizontal, 24)
                bottomDeck(narrow: narrow)
            }
        }
        .frame(minWidth: 1000, minHeight: 680)
        .background(graphite).foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
        .ignoresSafeArea()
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
        ZStack {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text("Scan").font(.system(size: 14, weight: .semibold))
                    Text("·").foregroundStyle(silver)
                    Text(s.outputLabel).font(.system(size: 13)).foregroundStyle(silver)
                }
                Spacer()
                Button {
                    if s.secondaryPoint == nil {
                        s.secondaryPoint = CGPoint(x: min(0.82, primaryPoint.x + 0.25),
                                                   y: max(0.18, primaryPoint.y - 0.15))
                    } else {
                        s.secondaryPoint = nil
                    }
                } label: {
                    Label(s.secondaryPoint == nil ? "Pin 2nd detail" : "Unpin 2nd", systemImage: "viewfinder")
                        .foregroundStyle(s.secondaryPoint == nil ? silver : accent)
                }
                .help("Pin a second detail bracket so all five previews show both details together")

                Button { s.inspecting1to1.toggle() } label: {
                    Text(s.inspecting1to1 ? "Fit" : "1:1")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(s.inspecting1to1 ? accent : silver)
                }.keyboardShortcut("1").help("Toggle 1:1 native inspection (⌘1)")

                Text("Hold Bypass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(s.bypassHeld ? accent : silver)
                    .padding(.horizontal, 10).padding(.vertical, 5)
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
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(accent, in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(.black).font(.system(size: 13, weight: .semibold))
            }
            .padding(.leading, titleInset).padding(.trailing, 24)

            HStack(spacing: 14) {
                ForEach(s.isReversal ? ScanComparisonMode.allCases : [.adjusted, .original, .wipe]) { mode in
                    let active = s.comparison == mode
                    Button { s.comparison = mode } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .white : silver)
                            .frame(height: 39)
                            .overlay(alignment: .bottom) { if active { NavigationRule() } }
                    }
                }
            }
        }
        .buttonStyle(.plain).font(.system(size: 13)).frame(height: 54)
    }

    @ViewBuilder
    private func canvasArea(narrow: Bool) -> some View {
        GeometryReader { geo in
            let px = CGSize(width: max(256, min(2048, geo.size.width * 2)),
                            height: max(256, min(2048, geo.size.height * 2)))
            ZStack {
                if s.inspecting1to1, let tile = s.detailImage {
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
        let controls = ScanControl.milestone1Controls
        let current = s.draft.value(for: s.activeControl)
        return VStack(spacing: 10) {
            HStack(spacing: 16) {
                // Active control selector pills
                HStack(spacing: 8) {
                    ForEach(controls) { ctrl in
                        let selected = s.activeControl == ctrl
                        let val = s.draft.value(for: ctrl)
                        let modified = abs(val - ctrl.resetValue) > 1e-6
                        Button {
                            if selected {
                                numericText = ctrl.format(val, compact: true)
                                showNumeric = true
                            } else {
                                s.activeControl = ctrl
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(ctrl.title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .white : silver)
                                Text(ctrl.format(val))
                                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(modified ? accent : silver)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(selected ? Color.white.opacity(0.10) : Color.white.opacity(0.03),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.white.opacity(0.28) : hairline, lineWidth: 1))
                        }
                        .accessibilityLabel(ctrl.accessibilityText(for: val))
                        .popover(isPresented: Binding(get: { showNumeric && selected }, set: { showNumeric = $0 })) {
                            numericPopover(ctrl)
                        }
                    }
                }
                Spacer()
                if abs(current - s.activeControl.resetValue) > 1e-6 {
                    Button("Reset \(s.activeControl.shortTitle)") { s.resetControl(s.activeControl) }
                        .font(.system(size: 11)).foregroundStyle(silver)
                }
            }
            .padding(.horizontal, 24).padding(.top, 10)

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
                            .frame(height: (s.secondaryPoint != nil && !narrow) ? 104 : 74)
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

            // Fine ruler + chevrons
            ScanFineRuler(
                control: s.activeControl,
                value: current,
                stops: s.activeStops,
                onChange: { s.setValue($0, grouped: true) },
                onEnd: { s.endDrag() },
                onStep: { delta in s.setValue(current + delta) }
            )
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
            .padding(.horizontal, 24).padding(.bottom, 12)
        }
        .buttonStyle(.plain)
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

    private func applyAndClose() {
        s.cancelTasks()
        m.applyScanDraft(s.draft)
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
