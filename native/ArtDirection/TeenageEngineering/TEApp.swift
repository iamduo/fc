import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Film Computer OP-FC — Teenage Engineering Art Direction Prototype
// Real Metal/LibRaw/39-stock photochemical darkroom reimagined as a Stockholm CNC-milled
// field instrument: bead-blasted anodized chassis (Field Aluminum / OP-XY Stealth),
// 4 iconic color-coded rotary encoders (Orange · Blue · Green · Bone), live Black OLED
// modernist vector schematic screen, circular-in-square OP-1 keycaps with drilled LED
// pinholes, and a TP-7 motorized 35mm film reel bay.

struct TEWorkspace: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    @ObservedObject var finishCtrl: LiveFinishController
    @Environment(\.displayScale) private var backing
    @Environment(\.openWindow) private var openWindow

    @SwiftUI.State var chassis: TEChassisFinish
    @SwiftUI.State var activeStage: EditingStage
    @SwiftUI.State var showStockTray: Bool
    @SwiftUI.State var showContactStrip: Bool
    @SwiftUI.State private var showLabPopover = false
    @SwiftUI.State private var showCropSheet = false
    @SwiftUI.State private var immersive = false
    @SwiftUI.State private var outputIndexFloat: Double = 0

    var titleInset: CGFloat = 82

    init(
        m: Studio,
        scale: VisualScale,
        finishCtrl: LiveFinishController,
        initialFinish: TEChassisFinish = .field,
        initialStage: EditingStage = .develop,
        initialShowStockTray: Bool = false,
        initialShowContactStrip: Bool = false,
        titleInset: CGFloat = 82
    ) {
        self.m = m
        self.scale = scale
        self.finishCtrl = finishCtrl
        self._chassis = State(initialValue: initialFinish)
        self._activeStage = State(initialValue: initialStage)
        self._showStockTray = State(initialValue: initialShowStockTray)
        self._showContactStrip = State(initialValue: initialShowContactStrip)
        self.titleInset = titleInset
    }

    private var theme: TETheme { TETheme(finish: chassis) }
    private var activeStock: ArtStock { .active(m.edit) }
    private var currentViewMode: String { m.mode == "detail" ? m.detailOrigin : m.mode }
    private var inFinishStage: Bool { currentViewMode == "current" && activeStage == .finish }

    // MARK: - Top CNC Machined Header Bar

    private var headerBar: some View {
        ZStack {
            HStack(spacing: 10) {
                // Brand Silkscreen Emblem (4 TE color dots + lowercase op-fc)
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        ForEach([TEColors.blue, TEColors.green, TEColors.bone, TEColors.orange], id: \.self) { c in
                            Circle().fill(c)
                                .overlay(Circle().strokeBorder(.black.opacity(0.28), lineWidth: 0.6))
                                .frame(width: 7, height: 7)
                        }
                    }
                    Text("op–fc")
                        .font(TEType.silk(17, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(theme.ink)
                }

                // File / Sample Menu Key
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
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder").font(.system(size: 11, weight: .medium))
                        Text(m.hasImage ? m.name.lowercased() : "open photo")
                            .font(TEType.silk(11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(theme.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .frame(maxWidth: 148)
                    .background(theme.well.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.grooveDark, lineWidth: 0.7))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                // Anodized Chassis Finish Toggle (Field Aluminum vs OP-XY Stealth)
                TEKeycap(
                    icon: nil,
                    label: chassis == .field ? "field" : "stealth",
                    active: chassis == .stealth,
                    theme: theme,
                    width: 60, height: 28, showLED: false
                ) {
                    chassis = (chassis == .field) ? .stealth : .field
                }
                .help("Switch between Field Aluminum and OP–XY Stealth finish")

                Spacer()

                // Right OP-1 Transport & Utility Keycap Cluster
                HStack(spacing: 6) {
                    TEKeycap(icon: "rectangle.split.2x2", label: "", active: currentViewMode == "compare",
                             theme: theme, width: 34, height: 30, disabled: !m.hasImage) {
                        m.setMode(currentViewMode == "compare" ? "current" : "compare")
                    }
                    .help("4-View Compare")

                    TEKeycap(icon: "rectangle.split.3x1", label: "", active: currentViewMode == "strips",
                             theme: theme, width: 34, height: 30, disabled: !m.hasImage) {
                        m.setMode(currentViewMode == "strips" ? "current" : "strips")
                    }
                    .help("Exposure Test Strips")

                    TEKeycap(icon: "crop", label: "", active: m.edit.crop != nil || m.edit.geometry != nil,
                             theme: theme, width: 34, height: 30, disabled: !m.hasImage) {
                        showCropSheet = true
                    }
                    .help("Crop & Straighten")

                    TEKeycap(icon: "arrow.uturn.backward", label: "", active: false,
                             theme: theme, width: 32, height: 30, showLED: false, disabled: !m.canUndo) {
                        m.undo()
                    }
                    .help("Undo (⌘Z)")

                    TEKeycap(icon: "arrow.uturn.forward", label: "", active: false,
                             theme: theme, width: 32, height: 30, showLED: false, disabled: !m.canRedo) {
                        m.undo(true)
                    }
                    .help("Redo (⇧⌘Z)")

                    TEKeycap(icon: "arrow.up.left.and.arrow.down.right", label: "", active: false,
                             theme: theme, width: 32, height: 30, showLED: false, disabled: !m.hasImage) {
                        immersive = true
                    }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .help("Hide controls (⇧⌘F)")

                    TEKeycap(icon: nil, label: "spec", active: false,
                             theme: theme, width: 48, height: 30, showLED: false) {
                        openWindow(id: "te-spec")
                    }
                    .keyboardShortcut("/")
                    .help("Open OP-FC Industrial Spec (⌘/)")

                    // Iconic Signal Orange Hardware Export Keycap
                    Menu {
                        Button("Export JPEG + recipe…") { m.save(accelerated: true, jpeg: true) }
                        Button("Export 16-bit PNG + recipe…") { m.save(accelerated: true) }
                        Button("Export 16-bit TIFF + recipe…") { m.save(tiff: true, accelerated: true) }
                    } label: {
                        HStack(spacing: 6) {
                            Text("export")
                                .font(TEType.silk(12, weight: .semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.40, blue: 0.17), TEColors.orange],
                                                     startPoint: .top, endPoint: .bottom))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.38), lineWidth: 0.8))
                                .shadow(color: .black.opacity(0.32), radius: 2, y: 1.5)
                        )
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
            .padding(.trailing, 20)

            // Center: Iconic OP-1 Mode Keycap Trio with Drilled LED Pinholes
            HStack(spacing: 8) {
                stageKey(.develop)
                stageKey(.output)
                stageKey(.finish)
            }
        }
        .frame(height: 60)
    }

    private func stageKey(_ stage: EditingStage) -> some View {
        let active = currentViewMode == "current" && activeStage == stage
        let enabled = m.hasImage && (stage == .develop || m.supportsOutput)
        let ledCol: Color = stage == .finish ? TEColors.blue : TEColors.orange

        return TEKeycap(
            icon: nil,
            label: stage.rawValue.lowercased(),
            active: active,
            theme: theme,
            width: 72,
            height: 30,
            showLED: true,
            ledColor: ledCol,
            disabled: !enabled
        ) {
            activeStage = stage
            if stage == .finish {
                m.setMode("current")
                finishCtrl.sync(from: m, force: true)
            } else {
                m.selectStage(stage)
            }
        }
    }

    // MARK: - Recessed Optical Glass Viewfinder Well

    private var viewfinder: some View {
        TEOLEDFrame(theme: theme, cornerRadius: immersive ? 0 : 14) {
            VStack(spacing: 0) {
                ZStack {
                    photoSurface
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .padding(.horizontal, immersive ? 0 : 20)
                .padding(.top, immersive ? 0 : 14)
                .padding(.bottom, immersive ? 0 : 6)
                .background(GeometryReader { box in
                    let px = CGSize(width: box.size.width * backing, height: box.size.height * backing)
                    Color.clear.onChange(of: px, initial: true) { _, sz in m.resizeInspection(sz) }
                })

                // Optional collapsible live 5-frame exposure strip right inside the glass well
                if !immersive && showContactStrip && !inFinishStage && m.mode == "current" && !m.stageControls.isEmpty {
                    teContactStripBar
                        .padding(.horizontal, 20)
                        .padding(.bottom, 6)
                }

                if !immersive {
                    viewfinderStatusBar
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if immersive {
                TEKeycap(icon: "arrow.down.right.and.arrow.up.left", label: "", active: false,
                         theme: theme, width: 34, height: 34, showLED: false) {
                    immersive = false
                }
                .keyboardShortcut(.cancelAction)
                .padding(20)
            }
        }
        .overlay {
            if showStockTray {
                ZStack {
                    Color.black.opacity(0.62)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onTapGesture { showStockTray = false }
                    TEStockTray(m: m, theme: theme) { showStockTray = false }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.black.opacity(0.45), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.5), radius: 26, y: 12)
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
                        Text("BYPASS · ORIGINAL")
                            .font(TEType.data(9.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(TEColors.orange, in: RoundedRectangle(cornerRadius: 5))
                            .padding(10)
                    }
                }
        } else if let tile = sheet.items.first {
            let main = sheet.region == nil ? tile.image : m.overview ?? tile.image
            let image = scale.audition(m)?.image ?? main
            HStack(spacing: 14) {
                Picture(m: m, image: image, linkAspect: (showContactStrip && m.mode == "current" && !immersive && !inFinishStage) ? 1.5 : nil)
                if m.splitDetail && m.mode == "current" && !immersive {
                    SplitDetail(m: m, image: image, audition: scale.audition(m) != nil)
                }
            }
        } else if m.waiting {
            ProgressView().controlSize(.small)
        } else {
            VStack(spacing: 14) {
                Text("drop a photograph into the optical well")
                    .font(TEType.silk(15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Button("open file…") { m.open() }
                    .font(TEType.silk(12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(TEColors.orange, in: RoundedRectangle(cornerRadius: 7))
                    .buttonStyle(.plain)
            }
        }
    }

    private var teContactStripBar: some View {
        let req = scale.key(m)
        let axis = req.axis
        let ready = scale.rendered == req && scale.items.count == 5
        let currentVal = axis.read(m.edit)

        return HStack(spacing: 4) {
            if ready {
                ForEach(scale.items) { item in
                    let stopVal = item.metadata["value"] ?? 0
                    let isCur = abs(stopVal - currentVal) < 0.005
                    Button { scale.adopt(item.id, on: m) } label: {
                        ZStack(alignment: .bottomLeading) {
                            LinkedCrop(image: item.image, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                                .frame(maxWidth: .infinity)
                                .frame(height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(isCur ? TEColors.orange : Color.white.opacity(0.20), lineWidth: isCur ? 1.8 : 0.8))
                            Text(axis.shortNumber(stopVal, units: true))
                                .font(TEType.data(8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(isCur ? TEColors.orange : Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 3))
                                .padding(4)
                        }
                    }
                    .buttonStyle(.plain)
                    .onHover { on in scale.hover = on ? item.id : (scale.hover == item.id ? nil : scale.hover) }
                }
            }
        }
        .task(id: m.hasImage && showContactStrip ? req : nil) {
            guard m.hasImage, showContactStrip else { return }
            await scale.refresh(m, request: req)
        }
    }

    private var viewfinderStatusBar: some View {
        let busy = m.waiting || m.refining || finishCtrl.busy
        let isDetail = m.mode == "detail"

        return HStack(spacing: 14) {
            HStack(spacing: 6) {
                Circle()
                    .fill(busy ? TEColors.orange : TEColors.green)
                    .shadow(color: (busy ? TEColors.orange : TEColors.green).opacity(0.6), radius: 3)
                    .frame(width: 6, height: 6)
                Text((busy ? "DEVELOPING" : activeStage.rawValue.uppercased()) + "  //  " + activeStock.shortName)
                    .font(TEType.data(9.5, weight: .semibold))
                    .foregroundStyle(TEColors.oledInk)
            }

            if m.picking {
                Text("CLICK SUBJECT")
                    .font(TEType.data(9.5, weight: .bold))
                    .foregroundStyle(TEColors.orange)
                Button("CANCEL") { m.picking = false }
                    .font(TEType.data(9)).foregroundStyle(TEColors.oledDim).buttonStyle(.plain)
            }

            Spacer()

            // Compact Optical Inspection Controls right in the glass status lip
            HStack(spacing: 10) {
                if !inFinishStage && m.mode == "current" {
                    Button { showContactStrip.toggle() } label: {
                        Text(showContactStrip ? "STRIP ON" : "STRIP")
                            .font(TEType.data(9, weight: .semibold))
                            .foregroundStyle(showContactStrip ? TEColors.orange : TEColors.oledDim)
                    }
                    .buttonStyle(.plain)
                }

                Button { m.splitDetail.toggle() } label: {
                    Text("SPLIT")
                        .font(TEType.data(9, weight: .semibold))
                        .foregroundStyle(m.splitDetail ? TEColors.orange : TEColors.oledDim)
                }
                .buttonStyle(.plain)
                .disabled(m.mode != "current")

                Button { m.fitPhoto() } label: {
                    Text("FIT")
                        .font(TEType.data(9, weight: .semibold))
                        .foregroundStyle(!isDetail ? .white : TEColors.oledDim)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("0")

                Button { m.magnify(1) } label: {
                    Text("1:1")
                        .font(TEType.data(9, weight: .semibold))
                        .foregroundStyle(isDetail && abs(m.zoom - 1) < 0.02 ? TEColors.orange : TEColors.oledDim)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("1")

                if !m.meta.isEmpty {
                    Text(m.meta)
                        .font(TEType.data(9))
                        .foregroundStyle(TEColors.oledDim)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 30)
        .background(Color.white.opacity(0.025))
    }

    // MARK: - Lower Hardware Instrument Console (TP-7 Bay + Live OLED + 4 Color Encoders + Lab Switch)

    private var hardwareConsole: some View {
        HStack(spacing: 16) {
            // 1. TP-7 Motorized Film Spool & Emulsion Bay
            stockSpoolModule
                .frame(width: 212)

            TEMilledSeam(theme: theme, vertical: true).frame(height: 152)

            // 2. Iconic OP-1 / OP-XY Live Black OLED Vector Display
            VStack(spacing: 6) {
                TEOLEDDisplay(mode: currentOLEDMode, theme: theme, isBusy: m.waiting || finishCtrl.busy)
                    .frame(maxWidth: .infinity)
                    .frame(height: inFinishStage ? 132 : 164)

                if inFinishStage {
                    // Tactile OP-1 Finish action strip directly below the OLED
                    HStack(spacing: 6) {
                        TEKeycap(icon: nil, label: "tone", active: finishCtrl.activePage == 0,
                                 theme: theme, width: 58, height: 26, showLED: false) {
                            finishCtrl.activePage = 0
                        }
                        TEKeycap(icon: nil, label: "color", active: finishCtrl.activePage == 1,
                                 theme: theme, width: 58, height: 26, showLED: false) {
                            finishCtrl.activePage = 1
                        }
                        Spacer()
                        TEKeycap(icon: nil, label: "bypass", active: finishCtrl.bypass,
                                 theme: theme, width: 62, height: 26, showLED: false,
                                 accentFill: finishCtrl.bypass ? TEColors.blue : nil) {
                            finishCtrl.toggleBypass(on: m)
                        }
                        TEKeycap(icon: nil, label: "reset", active: false,
                                 theme: theme, width: 54, height: 26, showLED: false) {
                            finishCtrl.reset(on: m)
                        }
                        TEKeycap(icon: nil, label: "apply", active: false,
                                 theme: theme, width: 62, height: 26, showLED: false,
                                 accentFill: TEColors.orange) {
                            finishCtrl.apply(to: m)
                            activeStage = .develop
                            m.selectStage(.develop)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // 3. The Iconic 4 Color-Coded Rotary Encoders (Orange · Blue · Green · Bone)
            fourEncoderCluster

            TEMilledSeam(theme: theme, vertical: true).frame(height: 152)

            // 4. Lab Tech Hardware Switch Module
            labSwitchModule
                .frame(width: 156)
        }
        .padding(.horizontal, 22)
        .frame(height: 196)
        .disabled(!m.hasImage)
    }

    private var currentOLEDMode: TEOLEDMode {
        if inFinishStage {
            return .finish(draft: finishCtrl.draft, scopes: finishCtrl.scopes,
                           clipping: finishCtrl.clipping, page: finishCtrl.activePage, bypass: finishCtrl.bypass)
        }
        if activeStage == .output {
            if m.edit.material == "reversal" {
                return .outputSlide(
                    slideView: m.edit.effectiveSlideView,
                    filmEV: m.edit.manual["film_ev"] ?? 0,
                    warmth: m.edit.manual["warmth"] ?? 0,
                    tint: m.edit.manual["tint"] ?? 0,
                    stock: activeStock
                )
            }
            return .outputNegative(
                printEV: m.edit.manual["print_ev"] ?? 0,
                warmth: m.edit.manual["warmth"] ?? 0,
                tint: m.edit.manual["tint"] ?? 0,
                output: NegativeOutputCode(rawValue: m.edit.scanOutputID) ?? .endura,
                stock: activeStock
            )
        }
        return .develop(
            filmEV: m.edit.manual["film_ev"] ?? 0,
            grain: m.edit.finish.grain,
            halation: m.edit.finish.halation,
            diffusion: m.edit.finish.diffusion,
            stock: activeStock,
            gateMM: m.edit.finish.gate_mm
        )
    }

    private var stockSpoolModule: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { showStockTray.toggle() } label: {
                HStack(spacing: 12) {
                    TEReelBadge(stock: activeStock, isSpinning: m.waiting, theme: theme, size: 68)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activeStage == .output && m.edit.material == "negative" ? "print output" : "film stock")
                            .font(TEType.data(9, weight: .bold))
                            .foregroundStyle(theme.secondary)
                        HStack(spacing: 4) {
                            Text(activeStage == .output && m.edit.material == "negative"
                                 ? (NegativeOutputCode(rawValue: m.edit.scanOutputID)?.title ?? "Endura")
                                 : activeStock.name)
                                .font(TEType.silk(15, weight: .semibold))
                                .foregroundStyle(theme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(theme.secondary)
                        }
                        Text("\(activeStock.chemistry.lowercased()) · \(Int(m.edit.finish.gate_mm))mm" + (m.edit.lens.map { " · \($0.rawValue.lowercased())" } ?? ""))
                            .font(TEType.data(9.5))
                            .foregroundStyle(theme.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Quick tactile format / output selector row right under the reel
            if activeStage == .output && m.edit.material == "negative" {
                HStack(spacing: 4) {
                    ForEach(NegativeOutputCode.allCases) { code in
                        let sel = m.edit.scanOutputID == code.rawValue
                        let short: String = {
                            switch code {
                            case .endura: return "endr"
                            case .crystalArchive: return "ca ii"
                            case .kodak2383: return "2383"
                            case .labScanM: return "scan"
                            }
                        }()
                        Button { m.selectPrintOutput(code.rawValue) } label: {
                            Text(short)
                                .font(TEType.data(9, weight: sel ? .bold : .medium))
                                .foregroundStyle(sel ? Color.white : theme.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(sel ? TEColors.orange : theme.well.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? Color.clear : theme.grooveDark, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if m.edit.material != "neutral" {
                HStack(spacing: 4) {
                    ForEach([16, 36, 56, 90], id: \.self) { mm in
                        let sel = Int(m.edit.finish.gate_mm) == mm
                        Button {
                            m.edit.finish.gate_mm = Double(mm)
                            m.changed()
                        } label: {
                            Text("\(mm)mm")
                                .font(TEType.data(9, weight: sel ? .bold : .medium))
                                .foregroundStyle(sel ? Color.white : theme.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(sel ? TEColors.orange : theme.well.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? Color.clear : theme.grooveDark, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var fourEncoderCluster: some View {
        if inFinishStage {
            finishEncoders
        } else if activeStage == .output {
            outputEncoders
        } else {
            developEncoders
        }
    }

    private var developEncoders: some View {
        let filmEV = m.edit.manual["film_ev"] ?? 0
        let g = m.edit.finish.grain
        let h = m.edit.finish.halation
        let d = m.edit.finish.diffusion
        let neutral = m.edit.material == "neutral"

        return HStack(spacing: 8) {
            TEColorEncoder(
                title: neutral ? "exposure" : "film ev",
                valueText: ArtFormat.signed(filmEV, unit: " ev"),
                capColor: TEColors.orange,
                fraction: (filmEV + 3.0) / 6.0,
                isModified: abs(filmEV) > 0.005,
                isLocked: m.edit.locks.contains("film_ev"),
                theme: theme,
                onDelta: { delta in
                    let next = min(3, max(-3, ((filmEV + delta * 6.0) * 100).rounded() / 100))
                    m.edit.manual["film_ev"] = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.manual["film_ev"] = 0; m.changed() },
                onToggleLock: { m.lock("film_ev") }
            )

            TEColorEncoder(
                title: "grain",
                valueText: ArtFormat.unsigned(g, unit: "×"),
                capColor: TEColors.blue,
                fraction: g / 2.0,
                isModified: abs(g - 1.0) > 0.01,
                isLocked: false,
                theme: theme,
                onDelta: { delta in
                    let next = min(2, max(0, ((g + delta * 2.0) * 100).rounded() / 100))
                    m.edit.finish.grain = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.finish.grain = 1.0; m.changed() }
            )
            .opacity(neutral ? 0.35 : 1)
            .disabled(neutral)

            TEColorEncoder(
                title: "halation",
                valueText: ArtFormat.unsigned(h, unit: "×"),
                capColor: TEColors.green,
                fraction: h / 2.0,
                isModified: abs(h - 1.0) > 0.01,
                isLocked: false,
                theme: theme,
                onDelta: { delta in
                    let next = min(2, max(0, ((h + delta * 2.0) * 100).rounded() / 100))
                    m.edit.finish.halation = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.finish.halation = 1.0; m.changed() }
            )
            .opacity(neutral ? 0.35 : 1)
            .disabled(neutral)

            TEColorEncoder(
                title: "diffusion",
                valueText: ArtFormat.unsigned(d, unit: "×"),
                capColor: TEColors.bone,
                fraction: d / 2.0,
                isModified: abs(d - 1.0) > 0.01,
                isLocked: false,
                theme: theme,
                onDelta: { delta in
                    let next = min(2, max(0, ((d + delta * 2.0) * 100).rounded() / 100))
                    m.edit.finish.diffusion = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.finish.diffusion = 1.0; m.changed() }
            )
            .opacity(neutral ? 0.35 : 1)
            .disabled(neutral)
        }
    }

    private var outputEncoders: some View {
        let isSlide = m.edit.material == "reversal"
        let primaryKey = isSlide ? "film_ev" : "print_ev"
        let primaryBound: Double = isSlide ? 3.0 : 2.0
        let primaryVal = m.edit.manual[primaryKey] ?? 0
        let warmth = m.edit.manual["warmth"] ?? 0
        let tint = m.edit.manual["tint"] ?? 0
        let allOut = NegativeOutputCode.allCases
        let curOutIdx = allOut.firstIndex(where: { $0.rawValue == m.edit.scanOutputID }) ?? 0

        return HStack(spacing: 8) {
            TEColorEncoder(
                title: isSlide ? "film ev" : (m.edit.scanOutputID == "lab_scan_m" ? "scan bal" : "print ev"),
                valueText: ArtFormat.signed(primaryVal, unit: " ev"),
                capColor: TEColors.orange,
                fraction: (primaryVal + primaryBound) / (2 * primaryBound),
                isModified: abs(primaryVal) > 0.005,
                isLocked: m.edit.locks.contains(primaryKey),
                theme: theme,
                onDelta: { delta in
                    let next = min(primaryBound, max(-primaryBound, ((primaryVal + delta * 2 * primaryBound) * 100).rounded() / 100))
                    m.edit.manual[primaryKey] = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.manual[primaryKey] = 0; m.changed() },
                onToggleLock: { m.lock(primaryKey) }
            )

            TEColorEncoder(
                title: "warmth",
                valueText: ArtFormat.signed(warmth),
                capColor: TEColors.blue,
                fraction: (warmth + 0.6) / 1.2,
                isModified: abs(warmth) > 0.005,
                isLocked: m.edit.locks.contains("warmth"),
                theme: theme,
                onDelta: { delta in
                    let next = min(0.6, max(-0.6, ((warmth + delta * 1.2) * 100).rounded() / 100))
                    m.edit.manual["warmth"] = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.manual["warmth"] = 0; m.changed() },
                onToggleLock: { m.lock("warmth") }
            )

            TEColorEncoder(
                title: "tint",
                valueText: ArtFormat.signed(tint),
                capColor: TEColors.green,
                fraction: (tint + 0.45) / 0.9,
                isModified: abs(tint) > 0.005,
                isLocked: m.edit.locks.contains("tint"),
                theme: theme,
                onDelta: { delta in
                    let next = min(0.45, max(-0.45, ((tint + delta * 0.9) * 100).rounded() / 100))
                    m.edit.manual["tint"] = next
                    m.changed(slow: true)
                },
                onReset: { m.edit.manual["tint"] = 0; m.changed() },
                onToggleLock: { m.lock("tint") }
            )

            if isSlide {
                let isLight = m.edit.effectiveSlideView == "lightbox"
                TEColorEncoder(
                    title: "view",
                    valueText: isLight ? "lightbox" : "lab scan",
                    capColor: TEColors.bone,
                    fraction: isLight ? 0.2 : 0.8,
                    isModified: !isLight,
                    isLocked: false,
                    theme: theme,
                    onDelta: { delta in
                        if delta > 0.06 { m.applySlideView("lab_scan") }
                        else if delta < -0.06 { m.applySlideView("lightbox") }
                    },
                    onReset: { m.applySlideView("lightbox") }
                )
            } else {
                TEColorEncoder(
                    title: "paper",
                    valueText: allOut[curOutIdx].title.lowercased(),
                    capColor: TEColors.bone,
                    fraction: Double(curOutIdx) / Double(max(1, allOut.count - 1)),
                    isModified: m.edit.paper != nil,
                    isLocked: false,
                    theme: theme,
                    onDelta: { delta in
                        outputIndexFloat = min(Double(allOut.count - 1), max(0, outputIndexFloat + delta * 4.5))
                        let idx = Int(outputIndexFloat.rounded())
                        if idx != curOutIdx { m.selectPrintOutput(allOut[idx].rawValue) }
                    },
                    onReset: {
                        if let def = m.edit.defaultPaper { m.selectPrintOutput(def) }
                    }
                )
                .onAppear { outputIndexFloat = Double(curOutIdx) }
            }
        }
    }

    private var finishEncoders: some View {
        let d = finishCtrl.draft
        return HStack(spacing: 8) {
            if finishCtrl.activePage == 0 {
                TEColorEncoder(
                    title: "exposure", valueText: ArtFormat.signed(d.exposure, unit: " ev"),
                    capColor: TEColors.orange, fraction: (d.exposure + 2) / 4,
                    isModified: abs(d.exposure) > 0.01, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set(d.exposure + $0 * 4, for: .exposure, on: m) },
                    onReset: { finishCtrl.set(0, for: .exposure, on: m) }
                )
                TEColorEncoder(
                    title: "contrast", valueText: ArtFormat.signed(d.contrast, places: 0),
                    capColor: TEColors.blue, fraction: (d.contrast + 100) / 200,
                    isModified: abs(d.contrast) > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.contrast + $0 * 200).rounded(), for: .contrast, on: m) },
                    onReset: { finishCtrl.set(0, for: .contrast, on: m) }
                )
                TEColorEncoder(
                    title: "shadows", valueText: ArtFormat.signed(d.shadows, places: 0),
                    capColor: TEColors.green, fraction: (d.shadows + 100) / 200,
                    isModified: abs(d.shadows) > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.shadows + $0 * 200).rounded(), for: .shadows, on: m) },
                    onReset: { finishCtrl.set(0, for: .shadows, on: m) }
                )
                TEColorEncoder(
                    title: "highlights", valueText: ArtFormat.signed(d.highlights, places: 0),
                    capColor: TEColors.bone, fraction: (d.highlights + 100) / 200,
                    isModified: abs(d.highlights) > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.highlights + $0 * 200).rounded(), for: .highlights, on: m) },
                    onReset: { finishCtrl.set(0, for: .highlights, on: m) }
                )
            } else {
                TEColorEncoder(
                    title: "warmth", valueText: ArtFormat.signed(d.warmth, places: 0),
                    capColor: TEColors.orange, fraction: (d.warmth + 100) / 200,
                    isModified: abs(d.warmth) > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.warmth + $0 * 200).rounded(), for: .warmth, on: m) },
                    onReset: { finishCtrl.set(0, for: .warmth, on: m) }
                )
                TEColorEncoder(
                    title: "tint", valueText: ArtFormat.signed(d.tint, places: 0),
                    capColor: TEColors.blue, fraction: (d.tint + 100) / 200,
                    isModified: abs(d.tint) > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.tint + $0 * 200).rounded(), for: .tint, on: m) },
                    onReset: { finishCtrl.set(0, for: .tint, on: m) }
                )
                TEColorEncoder(
                    title: "saturation", valueText: "\(Int(d.saturation))%",
                    capColor: TEColors.green, fraction: d.saturation / 200,
                    isModified: abs(d.saturation - 100) > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.saturation + $0 * 200).rounded(), for: .saturation, on: m) },
                    onReset: { finishCtrl.set(100, for: .saturation, on: m) }
                )
                TEColorEncoder(
                    title: "sharpen", valueText: "\(Int(d.sharpen_amount))",
                    capColor: TEColors.bone, fraction: d.sharpen_amount / 100,
                    isModified: d.sharpen_amount > 0.5, isLocked: false, theme: theme,
                    onDelta: { finishCtrl.set((d.sharpen_amount + $0 * 100).rounded(), for: .sharpenAmount, on: m) },
                    onReset: { finishCtrl.set(0, for: .sharpenAmount, on: m) }
                )
            }
        }
    }

    private var labSwitchModule: some View {
        let key = activeStage == .output && m.edit.material == "negative" ? "print_ev" : "film_ev"
        let manual = m.edit.manual[key] ?? 0
        let total = m.values[key] ?? manual
        let lab = total - manual

        return VStack(alignment: .leading, spacing: 10) {
            Button { showLabPopover.toggle() } label: {
                HStack(spacing: 6) {
                    Text("lab tech")
                        .font(TEType.silk(14, weight: .semibold))
                        .foregroundStyle(theme.ink)
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.secondary)
                    Spacer()
                    Circle()
                        .fill(m.edit.assist ? TEColors.orange : theme.well)
                        .shadow(color: m.edit.assist ? TEColors.orange.opacity(0.65) : .clear, radius: 3)
                        .frame(width: 6, height: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showLabPopover, arrowEdge: .top) { labPopover }

            // Physical TE Rocker Toggle
            Button {
                m.edit.assist.toggle()
                if !m.edit.assist { m.picking = false }
                m.changed()
            } label: {
                HStack(spacing: 8) {
                    ZStack(alignment: m.edit.assist ? .trailing : .leading) {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(theme.well)
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(theme.grooveDark, lineWidth: 0.8))
                            .shadow(color: theme.grooveLight, radius: 0.5, y: 1)
                            .frame(width: 44, height: 22)
                        Circle()
                            .fill(m.edit.assist ? TEColors.orange : theme.keyTop)
                            .shadow(color: .black.opacity(0.32), radius: 1.5, y: 1)
                            .frame(width: 17, height: 17)
                            .padding(2.5)
                    }
                    Text(ArtFormat.labStatusText(edit: m.edit, status: m.status, tradeoff: m.shadowTradeoff).lowercased())
                        .font(TEType.data(9.5, weight: .semibold))
                        .foregroundStyle(m.edit.assist ? theme.ink : theme.secondary)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            TEMilledSeam(theme: theme, vertical: false)

            // Silkscreen Manual / Lab / Total Figures
            VStack(spacing: 4) {
                telemetryRow("manual", ArtFormat.signed(manual))
                telemetryRow("lab", ArtFormat.signed(lab), accent: abs(lab) > 0.005)
                telemetryRow("total", ArtFormat.signed(total, unit: " ev"), bold: true)
            }
        }
    }

    private func telemetryRow(_ label: String, _ val: String, accent: Bool = false, bold: Bool = false) -> some View {
        HStack {
            Text(label).font(TEType.data(9)).foregroundStyle(theme.secondary)
            Spacer()
            Text(val)
                .font(TEType.data(10, weight: bold ? .bold : .medium))
                .foregroundStyle(accent ? TEColors.orange : theme.ink)
        }
    }

    private var labPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Lab Tech", isOn: Binding(get: { m.edit.assist }, set: {
                m.edit.assist = $0
                if !$0 { m.picking = false }
                m.changed()
            })).font(TEType.silk(15, weight: .semibold)).toggleStyle(.switch)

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
                Text(m.decision.isEmpty ? "Metering scene latitude…" : m.decision)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Manual settings only. Lab Tech contributes 0.00 EV.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    var body: some View {
        ZStack {
            TEChassisFace(theme: theme).ignoresSafeArea()

            // Authentic CNC corner Torx screws on the anodized aluminum case
            if !immersive {
                VStack {
                    HStack { TEHexScrew(theme: theme, size: 7.5); Spacer(); TEHexScrew(theme: theme, size: 7.5) }
                    Spacer()
                    HStack { TEHexScrew(theme: theme, size: 7.5); Spacer(); TEHexScrew(theme: theme, size: 7.5) }
                }
                .padding(8)
                .allowsHitTesting(false)
            }

            VStack(spacing: 0) {
                if !immersive { headerBar }
                if !m.error.isEmpty {
                    HStack {
                        Text(m.error).font(TEType.data(10.5)).lineLimit(2)
                        Spacer()
                        Button("dismiss") { m.error = "" }.font(TEType.data(10)).buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(TEColors.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 18)
                }
                viewfinder
                    .padding(.horizontal, immersive ? 0 : 18)
                if !immersive {
                    hardwareConsole
                }
            }
        }
        .frame(minWidth: 1120, minHeight: 700)
        .foregroundStyle(theme.ink)
        .tint(TEColors.orange)
        .preferredColorScheme(theme.isStealth ? .dark : .light)
        .ignoresSafeArea()
        .overlay { if m.over { Rectangle().stroke(TEColors.orange, lineWidth: 3) } }
        .sheet(isPresented: $showCropSheet) {
            CropEditor(size: m.originalSize, current: m.edit.crop, currentGeometry: m.edit.geometry,
                       load: m.cropProof, apply: m.setCrop)
                .frame(width: 760, height: 630)
        }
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
@main struct TEFilmApp: App {
    @StateObject private var studio = Studio()
    @StateObject private var scale = VisualScale()
    @StateObject private var finishCtrl = LiveFinishController()

    var body: some Scene {
        Window("Film Computer OP-FC", id: "te-main") {
            TEWorkspace(m: studio, scale: scale, finishCtrl: finishCtrl)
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

        Window("OP-FC // Industrial Spec", id: "te-spec") {
            TESpecSheet()
        }
        .windowResizability(.contentSize)
    }
}
#endif
