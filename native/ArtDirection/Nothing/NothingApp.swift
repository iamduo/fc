import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Film Computer (1) — Nothing Art Direction Prototype
// Full Metal/LibRaw/39-stock native darkroom reimagined in Nothing's London industrial
// language: Ndot dot-matrix typography, exposed polycarbonate modularity, segmented Glyph
// telemetry, circular OS quick-widgets, and surgical Nothing Red (#D71921) accents.

struct NothingWorkspace: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    @ObservedObject var finishCtrl: LiveFinishController
    @Environment(\.displayScale) private var backing
    @Environment(\.openWindow) private var openWindow

    @SwiftUI.State var surfaceMode: NothingSurfaceMode
    @SwiftUI.State var showStockDrawer: Bool
    @SwiftUI.State var activeStage: EditingStage
    @SwiftUI.State private var showLabPopover = false
    @SwiftUI.State private var showCropSheet = false
    @SwiftUI.State private var immersive = false
    @SwiftUI.State private var slidePreviews: [String: NSImage] = [:]

    var titleInset: CGFloat = 82

    init(
        m: Studio,
        scale: VisualScale,
        finishCtrl: LiveFinishController,
        initialMode: NothingSurfaceMode = .obsidian,
        initialStage: EditingStage = .develop,
        initialShowStockDrawer: Bool = false,
        titleInset: CGFloat = 82
    ) {
        self.m = m
        self.scale = scale
        self.finishCtrl = finishCtrl
        self._surfaceMode = State(initialValue: initialMode)
        self._activeStage = State(initialValue: initialStage)
        self._showStockDrawer = State(initialValue: initialShowStockDrawer)
        self.titleInset = titleInset
    }

    private var theme: NothingTheme { NothingTheme(mode: surfaceMode) }
    private var activeStock: ArtStock { .active(m.edit) }
    private var currentViewMode: String { m.mode == "detail" ? m.detailOrigin : m.mode }
    private var inFinishStage: Bool { currentViewMode == "current" && activeStage == .finish }

    // MARK: - Top Architectural Bar

    private var headerBar: some View {
        ZStack {
            HStack(spacing: 10) {
                // Brand Mark + File Menu
                HStack(spacing: 10) {
                    NothingDotMark(pitch: 2.35, ink: theme.ink)
                    NdotText(text: "FC (1)", pitch: 2.35, color: theme.ink)
                }
                .padding(.trailing, 4)

                Menu {
                    Button("Open photograph…") { m.open() }
                    if let sample = ArtSample.defaultPhotoURL() {
                        Button("Open Coast sample") { m.load(sample, credit: "Film Computer · Coast Study") }
                    }
                    Button("Load recipe…") { m.loadRecipe() }.disabled(!m.hasImage || m.waiting)
                    Divider()
                    Button("Without assist") { m.setMode("unassisted") }.disabled(!m.hasImage)
                    Button("Final proof") { m.setMode("proof") }.disabled(!m.hasImage)
                    Divider()
                    Button("Reset edit") {
                        m.edit = Edit(material: m.edit.material, slide_stock: m.edit.slide_stock,
                                      negative_stock: m.edit.negative_stock, instant_stock: m.edit.instant_stock,
                                      raw: m.isRaw)
                        m.picking = false
                        m.changed()
                    }.disabled(!m.hasImage)
                    if m.hasImage {
                        Divider()
                        Text("\(m.name) · \(m.meta)")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 11, weight: .medium))
                        Text(m.hasImage ? m.name.uppercased() : "OPEN")
                            .font(NothingPalette.mono9)
                            .tracking(0.8)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 160)
                    .background(theme.module, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                // Surface Switcher (Obsidian OLED / Chalk Matte)
                Button {
                    surfaceMode = (surfaceMode == .obsidian) ? .chalk : .obsidian
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(surfaceMode == .obsidian ? Color.white : Color.black)
                            .frame(width: 7, height: 7)
                        Text(surfaceMode.rawValue)
                            .font(NothingPalette.mono9)
                            .tracking(0.8)
                    }
                    .foregroundStyle(theme.muted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(theme.module, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Toggle Obsidian OLED / Chalk Matte surface")

                Spacer()

                // Right Circular OS Action Discs
                HStack(spacing: 7) {
                    NothingCircularDisc(icon: "rectangle.split.2x2", label: "4-View Compare",
                                        active: currentViewMode == "compare", theme: theme, diameter: 32, disabled: !m.hasImage) {
                        m.setMode(currentViewMode == "compare" ? "current" : "compare")
                    }
                    NothingCircularDisc(icon: "rectangle.split.3x1", label: "Test Strips",
                                        active: currentViewMode == "strips", theme: theme, diameter: 32, disabled: !m.hasImage) {
                        m.setMode(currentViewMode == "strips" ? "current" : "strips")
                    }
                    NothingCircularDisc(icon: "arrow.uturn.backward", label: "Undo (⌘Z)",
                                        active: false, theme: theme, diameter: 32, disabled: !m.canUndo) {
                        m.undo()
                    }
                    NothingCircularDisc(icon: "arrow.uturn.forward", label: "Redo (⇧⌘Z)",
                                        active: false, theme: theme, diameter: 32, disabled: !m.canRedo) {
                        m.undo(true)
                    }
                    NothingCircularDisc(icon: "arrow.up.left.and.arrow.down.right", label: "Hide Tools (⇧⌘F)",
                                        active: false, theme: theme, diameter: 32, disabled: !m.hasImage) {
                        immersive = true
                    }
                    .keyboardShortcut("f", modifiers: [.command, .shift])

                    Button { openWindow(id: "nothing-spec") } label: {
                        Text("SPEC")
                            .font(NothingPalette.mono9)
                            .tracking(1.0)
                            .foregroundStyle(theme.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(theme.module, in: Capsule())
                            .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("/")
                    .help("Open FC (1) Design System Spec (⌘/)")

                    // Signature Nothing Red-Dot Export Capsule
                    Menu {
                        Button("Export JPEG + recipe…") { m.save(accelerated: true, jpeg: true) }
                        Button("Export 16-bit PNG + recipe…") { m.save(accelerated: true) }
                        Button("Export 16-bit TIFF + recipe…") { m.save(tiff: true, accelerated: true) }
                    } label: {
                        HStack(spacing: 7) {
                            Circle().fill(theme.red).frame(width: 7, height: 7)
                            Text("EXPORT")
                                .font(NothingPalette.mono10)
                                .tracking(1.0)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(theme.invertedInk)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(theme.invertedBg, in: Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(!m.hasImage || m.waiting || !m.error.isEmpty)
                    .opacity(!m.hasImage || m.waiting || !m.error.isEmpty ? 0.38 : 1)
                }
            }
            .padding(.leading, titleInset)
            .padding(.trailing, 18)

            // Centered Stage Capsule Switcher (DEVELOP · OUTPUT · FINISH)
            HStack(spacing: 4) {
                stagePill(.develop)
                stagePill(.output)
                stagePill(.finish)
            }
            .padding(4)
            .background(theme.module, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
        }
        .frame(height: 56)
    }

    private func stagePill(_ stage: EditingStage) -> some View {
        let active = currentViewMode == "current" && activeStage == stage
        let enabled = m.hasImage && (stage == .develop || m.supportsOutput)
        let hasFinishEdits = stage == .finish && (m.edit.activeScan != nil || !finishCtrl.draft.isIdentity)

        return Button {
            activeStage = stage
            if stage == .finish {
                m.setMode("current")
                finishCtrl.sync(from: m, force: true)
            } else {
                m.selectStage(stage)
            }
        } label: {
            HStack(spacing: 6) {
                if active {
                    Circle().fill(theme.red).frame(width: 5, height: 5)
                }
                Text(stage.rawValue.uppercased())
                    .font(NothingPalette.mono10)
                    .tracking(1.1)
                    .foregroundStyle(active ? theme.invertedInk : (enabled ? theme.muted : theme.dim))
                if hasFinishEdits && !active {
                    Circle().fill(theme.red).frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(active ? theme.invertedBg : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Neutral Optical Viewfinder Well

    private var viewfinder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: immersive ? 0 : 20, style: .continuous)
                .fill(theme.viewfinder)

            VStack(spacing: 0) {
                ZStack {
                    photoSurface
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .padding(.horizontal, immersive ? 0 : 18)
                .padding(.top, immersive ? 0 : 14)
                .padding(.bottom, immersive ? 0 : 8)
                .background(GeometryReader { box in
                    let px = CGSize(width: box.size.width * backing, height: box.size.height * backing)
                    Color.clear.onChange(of: px, initial: true) { _, sz in m.resizeInspection(sz) }
                })

                if !immersive {
                    viewfinderTicker
                }
            }
        }
        .overlay {
            if !immersive {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(theme.border, lineWidth: 1)
            }
        }
        .overlay(alignment: .topTrailing) {
            if immersive {
                NothingCircularDisc(icon: "arrow.down.right.and.arrow.up.left", label: "Show Tools (Esc)",
                                    active: true, theme: theme, diameter: 36) {
                    immersive = false
                }
                .keyboardShortcut(.cancelAction)
                .padding(20)
            }
        }
        .overlay {
            if showStockDrawer {
                ZStack {
                    Color.black.opacity(0.62)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .onTapGesture { showStockDrawer = false }
                    NothingStockDrawer(m: m, theme: theme) { showStockDrawer = false }
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(theme.borderStrong, lineWidth: 1))
                        .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
                }
            }
        }
    }

    @ViewBuilder
    private var photoSurface: some View {
        let sheet = m.presentation
        if m.mode == "detail" && m.hasImage {
            GeometryReader { geo in
                let area = m.inspection.bounds
                InspectionSurface(studio: m, scale: backing)
                    .frame(width: area.width / backing, height: area.height / backing)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        } else if sheet.items.count == 4 {
            ContactSheet(items: sheet.items, assisted: m.edit.assist, filmName: m.edit.versionedName)
                .foregroundStyle(.white)
        } else if sheet.items.count == 3 {
            TestStrips(items: sheet.items, m: m)
                .foregroundStyle(.white)
        } else if inFinishStage, let scanImg = finishCtrl.preview {
            Image(nsImage: scanImg)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if finishCtrl.bypass {
                        HStack(spacing: 6) {
                            Circle().fill(theme.red).frame(width: 6, height: 6)
                            Text("ORIGINAL BYPASS").font(NothingPalette.mono9).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .padding(12)
                    }
                }
        } else if let tile = sheet.items.first {
            let main = sheet.region == nil ? tile.image : m.overview ?? tile.image
            let image = scale.audition(m)?.image ?? main
            HStack(spacing: 14) {
                Picture(m: m, image: image, linkAspect: (m.mode == "current" && !immersive && !m.stageControls.isEmpty && !inFinishStage) ? 1.5 : nil)
                if m.splitDetail && m.mode == "current" && !immersive {
                    SplitDetail(m: m, image: image, audition: scale.audition(m) != nil)
                }
            }
        } else if m.waiting {
            VStack(spacing: 12) {
                NdotText(text: "DEVELOPING", pitch: 2.4, color: .white)
                ProgressView().controlSize(.small)
            }
        } else {
            VStack(spacing: 16) {
                NothingDotMark(pitch: 4.0, ink: .white)
                NdotText(text: "DROP PHOTOGRAPH", pitch: 2.5, color: .white)
                Button("OPEN FILE…") { m.open() }
                    .font(NothingPalette.mono10)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.white, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
    }

    private var viewfinderTicker: some View {
        let isBusy = m.waiting || m.refining || finishCtrl.busy
        let statusLabel: String = {
            if m.exporting { return "EXPORTING" }
            if m.picking { return "MARK SUBJECT" }
            if isBusy { return "DEVELOPING" }
            if !m.error.isEmpty { return "CHECK EDIT" }
            if m.mode == "detail" { return "DETAIL 1:1" }
            if m.mode == "compare" { return "4-VIEW MATRIX" }
            if m.mode == "strips" { return "EXPOSURE STRIPS" }
            if m.mode == "unassisted" { return "MANUAL ONLY" }
            if m.mode == "proof" { return "FINAL PROOF" }
            return inFinishStage ? "FINISH PIPELINE" : "SETTLED"
        }()

        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isBusy || !m.error.isEmpty ? theme.red : Color.white.opacity(0.85))
                    .frame(width: 6, height: 6)
                Text(statusLabel)
                    .font(NothingPalette.mono9)
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(0.85))
            }

            if m.picking {
                Button("CANCEL") { m.picking = false }
                    .font(NothingPalette.mono9)
                    .foregroundStyle(theme.red)
                    .buttonStyle(.plain)
            } else if let aud = scale.audition(m), let val = aud.metadata["value"] {
                let ax = scale.key(m).axis
                Text("PREVIEW // \(ax.title(for: m.edit).uppercased()) \(ax.number(val, units: true))")
                    .font(NothingPalette.mono9)
                    .foregroundStyle(theme.red)
            }

            Spacer()

            Text("\(activeStock.shortName)  ·  \(activeStock.chemistry)  ·  \(Int(m.edit.finish.gate_mm))MM")
                .font(NothingPalette.mono9)
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.55))

            if !m.meta.isEmpty {
                Text("//  \(m.meta)")
                    .font(NothingPalette.mono9)
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 30)
    }

    // MARK: - Modular 3-Card Bento Darkroom Console

    private var consoleDeck: some View {
        HStack(spacing: 10) {
            // Card 1: Transparent X-Ray Emulsion & Inspection Bento Card
            emulsionBentoCard
                .frame(width: 248)

            // Card 2: Primary Darkroom Control Deck (Develop / Output / Finish)
            centerBentoCard
                .frame(maxWidth: .infinity)

            // Card 3: Glyph Telemetry & Lab Tech Bento Card
            glyphLabBentoCard
                .frame(width: 248)
        }
        .frame(height: 204)
        .disabled(!m.hasImage)
    }

    private var emulsionBentoCard: some View {
        NothingBentoCard(theme: theme, cornerRadius: 20, showScrews: true) {
            VStack(alignment: .leading, spacing: 10) {
                Button { showStockDrawer.toggle() } label: {
                    HStack(spacing: 11) {
                        NothingXRayCartridge(stock: activeStock, theme: theme, selected: true, compact: true)
                        VStack(alignment: .leading, spacing: 5) {
                            NothingMicroTag(
                                text: (activeStage == .output && m.edit.material == "negative") ? "OUTPUT // PRINT" : "EMULSION",
                                theme: theme,
                                active: showStockDrawer
                            )
                            Text(activeStage == .output && m.edit.material == "negative"
                                 ? (NegativeOutputCode(rawValue: m.edit.scanOutputID)?.title ?? "Endura")
                                 : activeStock.name)
                                .font(.system(size: 16, weight: .semibold))
                                .tracking(-0.3)
                                .foregroundStyle(theme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Text(stockSubtitle)
                                .font(NothingPalette.mono9)
                                .foregroundStyle(theme.muted)
                                .lineLimit(2)

                            HStack(spacing: 4) {
                                Text("CHANGE")
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .tracking(0.8)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(theme.ink)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(theme.elevated, in: Capsule())
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle().fill(theme.border).frame(height: 1)

                // Compact Optical Inspection Strip (FIT · 1:1 · SPLIT · CROP)
                HStack(spacing: 6) {
                    let isDetail = m.mode == "detail"
                    inspectPill("FIT", active: !isDetail && m.mode == "current") { m.fitPhoto() }
                    inspectPill("1:1", active: isDetail && abs(m.zoom - 1) < 0.02) { m.magnify(1) }
                    inspectPill("SPLIT", active: m.splitDetail) { m.splitDetail.toggle() }
                    inspectPill("CROP", active: m.edit.crop != nil || m.edit.geometry != nil) { showCropSheet = true }
                }
            }
            .padding(14)
        }
        .sheet(isPresented: $showCropSheet) {
            CropEditor(size: m.originalSize, current: m.edit.crop, currentGeometry: m.edit.geometry,
                       load: m.cropProof, apply: m.setCrop)
                .frame(width: 760, height: 630)
        }
    }

    private var stockSubtitle: String {
        if activeStage == .output && m.edit.material == "negative" {
            return "\(activeStock.name) · \(Int(m.edit.finish.gate_mm))mm"
        }
        var parts = ["\(activeStock.chemistry)", "\(Int(m.edit.finish.gate_mm))mm"]
        if let lens = m.edit.lens { parts.append(lens.rawValue) }
        if m.edit.one_light == true { parts.append("1-LIGHT") }
        if let badge = m.edit.outputBadge { parts.append(badge) }
        return parts.joined(separator: " · ")
    }

    private func inspectPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(NothingPalette.mono9)
                .tracking(0.6)
                .foregroundStyle(active ? theme.invertedInk : theme.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(active ? theme.invertedBg : theme.elevated, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!m.canInspect && title != "CROP")
    }

    // MARK: - Center Bento Card (Adapts cleanly across Develop, Output, Finish)

    @ViewBuilder
    private var centerBentoCard: some View {
        NothingBentoCard(theme: theme, cornerRadius: 20, showTraces: true) {
            if inFinishStage {
                finishCenterDeck
            } else if activeStage == .output && m.edit.material == "reversal" {
                slideOutputCenterDeck
            } else {
                developAndOutputCenterDeck
            }
        }
    }

    private var developAndOutputCenterDeck: some View {
        let req = scale.key(m)
        let axis = req.axis
        let currentVal = axis.read(m.edit)
        let domain = axis.domain(at: currentVal)
        let locked = m.edit.locks.contains(axis.rawValue)

        return VStack(spacing: 8) {
            // Top Parameter Bar + Live Ndot Numeric Readout
            HStack(spacing: 10) {
                if activeStage == .output && m.edit.material == "negative" {
                    // Quick 4-output capsule bar
                    HStack(spacing: 4) {
                        ForEach(NegativeOutputCode.allCases) { code in
                            let sel = m.edit.scanOutputID == code.rawValue
                            Button { m.selectPrintOutput(code.rawValue) } label: {
                                Text(shortOutputLabel(code))
                                    .font(NothingPalette.mono9)
                                    .foregroundStyle(sel ? theme.invertedInk : theme.muted)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(sel ? theme.invertedBg : theme.elevated, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Rectangle().fill(theme.border).frame(width: 1, height: 16)
                }

                // Stage Axes Selector
                if m.filmCalibrationOpen {
                    Button { m.selectStage(.develop) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                            Text("FILM EV").font(NothingPalette.mono9)
                        }
                        .foregroundStyle(theme.muted)
                    }
                    .buttonStyle(.plain)
                }

                ForEach(m.stageControls, id: \.self) { ctrl in
                    let sel = ctrl == axis
                    let val = ctrl.read(m.edit)
                    Button { scale.select(ctrl, on: m) } label: {
                        HStack(spacing: 6) {
                            if sel { Circle().fill(theme.red).frame(width: 5, height: 5) }
                            Text(ctrl.title(for: m.edit).uppercased())
                                .font(NothingPalette.mono10)
                                .tracking(0.8)
                                .foregroundStyle(sel ? theme.ink : theme.muted)
                            if !sel && abs(val) > 0.005 {
                                Text(ctrl.number(val))
                                    .font(NothingPalette.mono9)
                                    .foregroundStyle(theme.red)
                            }
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(sel ? theme.elevated : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                // Live Ndot Active Value Pill + Lock Disc
                HStack(spacing: 8) {
                    Button { axis.set(0, on: m) } label: {
                        NdotText(
                            text: axis.number(currentVal, units: true),
                            pitch: 2.25,
                            dotRatio: 0.86,
                            color: abs(currentVal) > 0.005 ? NothingPalette.redLED : Color(white: 0.95),
                            ghostColor: Color.white.opacity(0.06),
                            glow: abs(currentVal) > 0.005
                        )
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(theme.oledWell, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.borderStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("Click to zero \(axis.title(for: m.edit))")

                    Button { m.lock(axis.rawValue) } label: {
                        Image(systemName: locked ? "lock.fill" : "lock.open")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(locked ? .white : theme.muted)
                            .frame(width: 26, height: 26)
                            .background(locked ? theme.red : theme.elevated, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(locked ? "Unlock setting" : "Lock total across stock changes")
                }
            }

            // 5-Frame Live Linked Proof Strip (Nothing technical hairline framing)
            nothingFiveFrameStrip(axis: axis)

            // Continuous Nothing Dot-Matrix Vernier Tape + Range Rail
            NothingDotVernier(
                value: currentVal,
                domain: domain,
                step: axis.step,
                theme: theme,
                label: { axis.shortNumber($0) },
                onChange: { axis.set($0, on: m) },
                onStep: { dir in
                    let next = currentVal + Double(dir) * axis.step
                    axis.set(next, on: m)
                }
            )

            NothingDotRangeBar(
                value: currentVal,
                domain: domain,
                leftLabel: axis.shortNumber(domain.lowerBound),
                rightLabel: axis.shortNumber(domain.upperBound, units: true),
                theme: theme
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .task(id: m.hasImage ? req : nil) {
            guard m.hasImage else { return }
            await scale.refresh(m, request: req)
        }
    }

    private func nothingFiveFrameStrip(axis: Adjustment) -> some View {
        let req = scale.key(m)
        let ready = scale.rendered == req && scale.items.count == 5
        let activeVal = axis.read(m.edit)

        return HStack(spacing: 4) {
            if ready {
                ForEach(scale.items) { item in
                    let stopVal = item.metadata["value"] ?? 0
                    let isCurrent = abs(stopVal - activeVal) < 0.005
                    let isHover = scale.hover == item.id
                    Button { scale.adopt(item.id, on: m) } label: {
                        ZStack(alignment: .topLeading) {
                            LinkedCrop(image: item.image, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                                .frame(maxWidth: .infinity)
                                .frame(height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(
                                            isCurrent ? theme.red : (isHover ? .white : theme.border),
                                            lineWidth: isCurrent ? 2 : 1
                                        )
                                }

                            // Crisp micro stop tag
                            HStack(spacing: 3) {
                                if isCurrent { Circle().fill(theme.red).frame(width: 4, height: 4) }
                                Text(axis.shortNumber(stopVal))
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.black.opacity(0.68), in: Capsule())
                            .padding(4)
                        }
                    }
                    .buttonStyle(.plain)
                    .onHover { on in scale.hover = on ? item.id : (scale.hover == item.id ? nil : scale.hover) }
                }
            } else {
                ForEach(0..<5, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.oledWell)
                        .frame(maxWidth: .infinity)
                        .frame(height: 68)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.border, lineWidth: 1))
                }
            }
        }
    }

    private var slideOutputCenterDeck: some View {
        HStack(spacing: 12) {
            slideOutputTile("lightbox", title: "LIGHTBOX D50", subtitle: "Direct transparency illumination")
            slideOutputTile("lab_scan", title: "LAB SCAN", subtitle: "Clear base white + digital finish")
        }
        .padding(14)
        .task(id: "\(m.document)-\(m.edit.stockID)-\(m.edit.manual["film_ev"] ?? 0)") {
            for viewID in ["lightbox", "lab_scan"] {
                let fin = viewID == "lab_scan" ? m.edit.scanForScanWorkspace() : nil
                if let (img, _, _) = try? await m.renderScanPreview(scan: fin, slideViewOverride: viewID, edge: 480) {
                    slidePreviews[viewID] = img
                }
            }
        }
    }

    private func slideOutputTile(_ id: String, title: String, subtitle: String) -> some View {
        let sel = m.edit.effectiveSlideView == id
        return Button { m.applySlideView(id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if sel { Circle().fill(theme.red).frame(width: 6, height: 6) }
                    NdotText(text: title, pitch: 1.9, color: sel ? theme.ink : theme.muted)
                    Spacer()
                    Text(subtitle).font(NothingPalette.mono9).foregroundStyle(theme.muted)
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(theme.oledWell)
                    if let img = slidePreviews[id] {
                        LinkedCrop(image: img, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(sel ? theme.red : theme.border, lineWidth: sel ? 2 : 1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var finishCenterDeck: some View {
        HStack(spacing: 16) {
            // Left: Tone / Color / Detail Dot Sliders
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    finishTabPill("TONE", page: 0)
                    finishTabPill("COLOR", page: 1)
                    finishTabPill("DETAIL", page: 2)
                    Spacer()
                    Button { finishCtrl.toggleBypass(on: m) } label: {
                        Text(finishCtrl.bypass ? "BYPASSED" : "BYPASS")
                            .font(NothingPalette.mono9)
                            .foregroundStyle(finishCtrl.bypass ? .white : theme.muted)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(finishCtrl.bypass ? theme.red : theme.elevated, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button { finishCtrl.reset(on: m) } label: {
                        Text("RESET")
                            .font(NothingPalette.mono9)
                            .foregroundStyle(theme.muted)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(theme.elevated, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        finishCtrl.apply(to: m)
                        activeStage = .develop
                        m.selectStage(.develop)
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(.white).frame(width: 4, height: 4)
                            Text("APPLY")
                                .font(NothingPalette.mono9)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(theme.red, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if finishCtrl.activePage == 0 {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 8) {
                        NothingDotSlider(title: "Digital EV", value: finishCtrl.draft.exposure, range: -2...2, defaultValue: 0, step: 0.05,
                                         valueText: ArtFormat.signed(finishCtrl.draft.exposure, unit: " EV"), theme: theme) {
                            finishCtrl.set($0, for: .exposure, on: m)
                        }
                        NothingDotSlider(title: "Contrast", value: finishCtrl.draft.contrast, range: -100...100, defaultValue: 0, step: 1,
                                         valueText: ArtFormat.signed(finishCtrl.draft.contrast, places: 0), theme: theme) {
                            finishCtrl.set($0, for: .contrast, on: m)
                        }
                        NothingDotSlider(title: "Shadows", value: finishCtrl.draft.shadows, range: -100...100, defaultValue: 0, step: 1,
                                         valueText: ArtFormat.signed(finishCtrl.draft.shadows, places: 0), theme: theme) {
                            finishCtrl.set($0, for: .shadows, on: m)
                        }
                        NothingDotSlider(title: "Highlights", value: finishCtrl.draft.highlights, range: -100...100, defaultValue: 0, step: 1,
                                         valueText: ArtFormat.signed(finishCtrl.draft.highlights, places: 0), theme: theme) {
                            finishCtrl.set($0, for: .highlights, on: m)
                        }
                    }
                } else if finishCtrl.activePage == 1 {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 8) {
                        NothingDotSlider(title: "Warmth", value: finishCtrl.draft.warmth, range: -100...100, defaultValue: 0, step: 1,
                                         valueText: ArtFormat.signed(finishCtrl.draft.warmth, places: 0), theme: theme) {
                            finishCtrl.set($0, for: .warmth, on: m)
                        }
                        NothingDotSlider(title: "Tint", value: finishCtrl.draft.tint, range: -100...100, defaultValue: 0, step: 1,
                                         valueText: ArtFormat.signed(finishCtrl.draft.tint, places: 0), theme: theme) {
                            finishCtrl.set($0, for: .tint, on: m)
                        }
                        NothingDotSlider(title: "Saturation", value: finishCtrl.draft.saturation, range: 0...200, defaultValue: 100, step: 1,
                                         valueText: "\(Int(finishCtrl.draft.saturation))%", theme: theme) {
                            finishCtrl.set($0, for: .saturation, on: m)
                        }
                        NothingDotSlider(title: "Midtones", value: finishCtrl.draft.midtones, range: -100...100, defaultValue: 0, step: 1,
                                         valueText: ArtFormat.signed(finishCtrl.draft.midtones, places: 0), theme: theme) {
                            finishCtrl.set($0, for: .midtones, on: m)
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 8) {
                        NothingDotSlider(title: "Sharpen", value: finishCtrl.draft.sharpen_amount, range: 0...100, defaultValue: 0, step: 1,
                                         valueText: "\(Int(finishCtrl.draft.sharpen_amount))", theme: theme) {
                            finishCtrl.set($0, for: .sharpenAmount, on: m)
                        }
                        NothingDotSlider(title: "Radius", value: finishCtrl.draft.sharpen_radius, range: 0.4...3.0, defaultValue: 1.2, step: 0.1,
                                         valueText: ArtFormat.unsigned(finishCtrl.draft.sharpen_radius, places: 1, unit: "px"), theme: theme) {
                            finishCtrl.set($0, for: .sharpenRadius, on: m)
                        }
                        NothingDotSlider(title: "Grain Smooth", value: finishCtrl.draft.grain_smooth, range: 0...100, defaultValue: 0, step: 1,
                                         valueText: "\(Int(finishCtrl.draft.grain_smooth))", theme: theme) {
                            finishCtrl.set($0, for: .grainSmooth, on: m)
                        }
                        NothingDotSlider(title: "Chroma Smooth", value: finishCtrl.draft.chroma_smooth, range: 0...100, defaultValue: 0, step: 1,
                                         valueText: "\(Int(finishCtrl.draft.chroma_smooth))", theme: theme) {
                            finishCtrl.set($0, for: .chromaSmooth, on: m)
                        }
                    }
                }
                    if finishCtrl.activePage == 0 {
                        HStack(spacing: 6) {
                            NothingMicroTag(text: "PROFILE", theme: theme)
                            ForEach([("FLAT", 0.0, 0.0, 0.0), ("SOFT", -10.0, 12.0, -10.0), ("PUNCH", 22.0, 10.0, -14.0), ("DEEP", 26.0, -16.0, -18.0), ("AIRY", -8.0, 22.0, 8.0)], id: \.0) { name, con, shd, hlt in
                                let sel = abs(finishCtrl.draft.contrast - con) < 5 && abs(finishCtrl.draft.shadows - shd) < 5
                                Button {
                                    finishCtrl.draft.contrast = con
                                    finishCtrl.draft.shadows = shd
                                    finishCtrl.draft.highlights = hlt
                                    finishCtrl.scheduleRender(on: m, immediate: true)
                                } label: {
                                    Text(name)
                                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                        .tracking(0.7)
                                        .foregroundStyle(sel ? theme.invertedInk : theme.muted)
                                        .padding(.horizontal, 8).padding(.vertical, 4)
                                        .background(sel ? theme.invertedBg : theme.elevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        .padding(.top, 4)
                    }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)

            Rectangle().fill(theme.border).frame(width: 1)

            // Right: Live Dot-Matrix RGB Scope
            NothingDotScope(
                scopes: finishCtrl.scopes,
                finish: finishCtrl.draft,
                clipping: finishCtrl.clipping,
                kind: $finishCtrl.scopeKind,
                theme: theme
            )
            .frame(width: 264)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func finishTabPill(_ title: String, page: Int) -> some View {
        let sel = finishCtrl.activePage == page
        return Button { finishCtrl.activePage = page } label: {
            Text(title)
                .font(NothingPalette.mono9)
                .tracking(0.8)
                .foregroundStyle(sel ? theme.invertedInk : theme.muted)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(sel ? theme.invertedBg : theme.elevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Bento Card: Glyph Telemetry + Lab Tech

    private var glyphLabBentoCard: some View {
        let axis = scale.key(m).axis
        let manualVal = axis.read(m.edit)
        let totalVal = m.values[axis.rawValue] ?? manualVal
        let labDelta = totalVal - manualVal
        let normVal = inFinishStage ? (finishCtrl.draft.exposure / 2.0) : (manualVal / max(0.01, axis.bound))

        return NothingBentoCard(theme: theme, cornerRadius: 20, showScrews: true) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    // Live Glyph Exposure Arc
                    NothingGlyphArc(
                        normalizedValue: normVal,
                        isDeveloping: m.waiting || finishCtrl.busy,
                        isLabActive: m.edit.assist,
                        theme: theme,
                        compact: true
                    )
                    .frame(width: 92, height: 52)
                    .padding(6)
                    .background(theme.oledWell, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.border, lineWidth: 1))

                    // Iconic Nothing OS Circular Lab Tech Disc
                    VStack(alignment: .leading, spacing: 5) {
                        Button { showLabPopover.toggle() } label: {
                            HStack(spacing: 5) {
                                Text("LAB TECH")
                                    .font(NothingPalette.mono10)
                                    .tracking(0.9)
                                    .foregroundStyle(theme.ink)
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(theme.muted)
                            }
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showLabPopover, arrowEdge: .top) { labPopover }

                        Text(ArtFormat.labStatusText(edit: m.edit, status: m.status, tradeoff: m.shadowTradeoff))
                            .font(NothingPalette.mono9)
                            .foregroundStyle(m.edit.assist ? theme.red : theme.muted)

                        Button {
                            m.edit.assist.toggle()
                            if !m.edit.assist { m.picking = false }
                            m.changed()
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(m.edit.assist ? theme.red : theme.dim)
                                    .frame(width: 7, height: 7)
                                Text(m.edit.assist ? "ACTIVE" : "OFF")
                                    .font(NothingPalette.mono9)
                                    .tracking(0.8)
                                    .foregroundStyle(m.edit.assist ? theme.invertedInk : theme.muted)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(m.edit.assist ? theme.invertedBg : theme.elevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }

                Rectangle().fill(theme.border).frame(height: 1)

                // Crisp Monospace Manual / Lab / Total Ledger
                HStack(spacing: 0) {
                    ledgerCell("MANUAL", axis.number(manualVal))
                    Spacer()
                    ledgerCell("LAB", axis.number(labDelta), highlight: abs(labDelta) > 0.005)
                    Spacer()
                    ledgerCell("TOTAL", axis.number(totalVal, units: true), strong: true)
                }
            }
            .padding(14)
        }
    }

    private func ledgerCell(_ label: String, _ value: String, highlight: Bool = false, strong: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 8.5, weight: .semibold, design: .monospaced)).tracking(0.8).foregroundStyle(theme.muted)
            Text(value)
                .font(.system(size: 12.5, weight: strong ? .bold : .medium, design: .monospaced))
                .foregroundStyle(highlight ? theme.red : theme.ink)
                .lineLimit(1)
        }
    }

    private var labPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                NdotText(text: "LAB TECH", pitch: 2.0, color: theme.ink)
                Spacer()
                Toggle("", isOn: Binding(get: { m.edit.assist }, set: {
                    m.edit.assist = $0
                    if !$0 { m.picking = false }
                    m.changed()
                })).labelsHidden().toggleStyle(.switch)
            }
            if m.edit.assist {
                Picker("Intent", selection: Binding(get: { m.edit.intent }, set: {
                    m.edit.intent = $0; m.changed()
                })) {
                    ForEach(intents, id: \.0) { item in Text(item.1).tag(item.0) }
                }
                HStack {
                    Button(m.edit.subject == nil ? "Mark subject" : "Move subject") {
                        showLabPopover = false
                        m.setMode("current")
                        m.picking = true
                    }
                    if m.edit.subject != nil {
                        Button("Clear") { m.edit.subject = nil; m.changed() }
                    }
                    Spacer()
                    Text(m.subjectText).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text(m.decision.isEmpty ? "Evaluating scene latitude and emulsion response…" : m.decision)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Manual control only. Lab Tech metering contributes 0.00 EV.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    private func shortOutputLabel(_ code: NegativeOutputCode) -> String {
        switch code {
        case .endura: return "ENDURA"
        case .crystalArchive: return "CA II"
        case .kodak2383: return "2383"
        case .labScanM: return "SCAN M"
        }
    }

    var body: some View {
        ZStack {
            theme.canvas.ignoresSafeArea()
            NothingExposedSubstrate(theme: theme, showTraces: false)

            VStack(spacing: immersive ? 0 : 10) {
                if !immersive { headerBar }
                if !m.error.isEmpty {
                    HStack {
                        Circle().fill(theme.red).frame(width: 6, height: 6)
                        Text(m.error).font(NothingPalette.mono10).lineLimit(2)
                        Spacer()
                        Button("DISMISS") { m.error = "" }.font(NothingPalette.mono9).buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(theme.red.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 14)
                }
                viewfinder
                    .padding(.horizontal, immersive ? 0 : 14)
                if !immersive {
                    consoleDeck
                        .padding(.horizontal, 14)
                        .padding(.bottom, 14)
                }
            }
        }
        .frame(minWidth: 1080, minHeight: 700)
        .foregroundStyle(theme.ink)
        .tint(theme.red)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .ignoresSafeArea()
        .overlay { if m.over { Rectangle().stroke(theme.red, lineWidth: 3) } }
        .onDrop(of: [UTType.fileURL], isTargeted: $m.over) { items in
            guard !m.exporting, let item = items.first else { return false }
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { immersive = false; m.load(url) }
            }
            return true
        }
        .onChange(of: m.edit) { _, _ in
            if inFinishStage { finishCtrl.sync(from: m) }
        }
    }
}

#if !ART_TEST
@main struct NothingFilmApp: App {
    @StateObject private var studio = Studio()
    @StateObject private var scale = VisualScale()
    @StateObject private var finishCtrl = LiveFinishController()

    var body: some Scene {
        Window("Film Computer (1)", id: "nothing-main") {
            NothingWorkspace(m: studio, scale: scale, finishCtrl: finishCtrl)
                .onAppear {
                    if studio.source == nil, let url = ArtSample.defaultPhotoURL() {
                        studio.load(url, credit: "Film Computer · Coast Study")
                    }
                }
        }
        .defaultSize(width: 1400, height: 940)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open photograph…") { studio.open() }.keyboardShortcut("o")
                Button("Export 16-bit PNG + recipe…") { studio.save(accelerated: true) }.keyboardShortcut("e")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { studio.undo() }.keyboardShortcut("z").disabled(!studio.canUndo)
                Button("Redo") { studio.undo(true) }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!studio.canRedo)
            }
        }

        Window("FC (1) // Design Spec", id: "nothing-spec") {
            NothingSpecSheet()
        }
        .windowResizability(.contentSize)
    }
}
#endif
