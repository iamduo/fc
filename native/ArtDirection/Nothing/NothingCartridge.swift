import SwiftUI

// MARK: - Transparent "X-Ray" Film Stock Cartridge (Nothing Aesthetic)
// Smoked polycarbonate shell revealing 3-layer emulsion traces, 9-band spectral dot
// signature, binary DX contacts, and bold Ndot speed index.

struct NothingXRayCartridge: View {
    let stock: ArtStock
    let theme: NothingTheme
    var selected: Bool = false
    var compact: Bool = false

    var body: some View {
        let w: CGFloat = compact ? 64 : 84
        let h: CGFloat = compact ? 78 : 96

        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.isDark ? Color(red: 0.085, green: 0.088, blue: 0.098)
                                   : Color(red: 0.935, green: 0.935, blue: 0.922))

            // Exposed internal optical layers & DX geometry
            Canvas { ctx, size in
                // Subtle internal schematic diagonal hairlines
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height * 0.56))
                p.addLine(to: CGPoint(x: size.width, y: size.height * 0.56))
                ctx.stroke(p, with: .color(theme.border), lineWidth: 0.75)

                // 3-layer micro spectral band cue (ultra-restrained 1.5 pt edge bars, keeping Nothing's monochrome discipline)
                let barY = size.height * 0.56 + 5
                let barW = size.width - 14
                ctx.fill(Path(CGRect(x: 7, y: barY, width: barW, height: 1.5)),
                         with: .color(stock.shell.opacity(theme.isDark ? 0.72 : 0.82)))
                ctx.fill(Path(CGRect(x: 7, y: barY + 3, width: barW * 0.72, height: 1.5)),
                         with: .color(stock.stripe.opacity(theme.isDark ? 0.65 : 0.78)))

                // 9-band spectral sensitivity dot-waveform
                let cols = stock.spectral.count
                let waveBottom = size.height - 16
                let waveH: CGFloat = compact ? 13 : 16
                let stepX = (size.width - 16) / CGFloat(max(1, cols - 1))
                for (i, amp) in stock.spectral.enumerated() {
                    let x = 8 + CGFloat(i) * stepX
                    let dots = max(1, Int((amp * 4.0).rounded()))
                    for d in 0..<dots {
                        let y = waveBottom - CGFloat(d) * (waveH / 4.0)
                        let isPeak = d == dots - 1 && amp > 0.88
                        let col: Color = isPeak ? theme.red : theme.ink.opacity(0.62)
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 1.0, y: y - 1.0, width: 2.0, height: 2.0)),
                                 with: .color(col))
                    }
                }

                // Bottom DX code contact pads
                let dxW = (size.width - 16) / CGFloat(stock.dxBits.count)
                for (i, bit) in stock.dxBits.enumerated() {
                    let rx = 8 + CGFloat(i) * dxW
                    let rect = CGRect(x: rx + 0.8, y: size.height - 9.5, width: max(2, dxW - 1.6), height: 4.5)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1),
                             with: .color(bit ? theme.ink.opacity(0.76) : theme.dim))
                }
            }

            // Top section: Chemistry tag + Bold Ndot ISO Index + Red selection pip
            VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                HStack(spacing: 4) {
                    Text(stock.chemistry)
                        .font(.system(size: compact ? 7.5 : 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.muted)
                    Spacer(minLength: 0)
                    Circle()
                        .fill(selected ? theme.red : theme.dim)
                        .frame(width: 5, height: 5)
                }
                NdotText(
                    text: stock.index,
                    pitch: compact ? (stock.index.count > 3 ? 1.8 : 2.2) : (stock.index.count > 3 ? 2.1 : 2.6),
                    color: theme.ink
                )
                Spacer(minLength: 0)
            }
            .padding(compact ? 7 : 9)
        }
        .frame(width: w, height: h)
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? theme.red : theme.border, lineWidth: selected ? 1.5 : 1)
        }
    }
}

// MARK: - Full 39-Stock X-Ray & Film Settings Drawer

struct NothingStockDrawer: View {
    @ObservedObject var m: Studio
    let theme: NothingTheme
    let onClose: () -> Void

    @SwiftUI.State private var showUnderReview = false
    @SwiftUI.State private var selectedTab = 0 // 0 = Emulsions, 1 = Optics & Texture

    private var activeStock: ArtStock { .active(m.edit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Drawer Header
            HStack(spacing: 12) {
                NothingDotMark(pitch: 2.2, ink: theme.ink)
                VStack(alignment: .leading, spacing: 3) {
                    NdotText(text: "EMULSION // OPTICS", pitch: 2.0, color: theme.ink)
                    Text("\(activeStock.name)  ·  \(activeStock.chemistry)  ·  \(activeStock.balance)")
                        .font(NothingPalette.mono10)
                        .foregroundStyle(theme.muted)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Spacer()
                // Drawer sub-tabs
                HStack(spacing: 4) {
                    drawerTab("STOCKS (39)", index: 0)
                    drawerTab("OPTICS & TEXTURE", index: 1)
                }
                .padding(3)
                .background(theme.elevated, in: Capsule())

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(theme.ink)
                        .frame(width: 28, height: 28)
                        .background(theme.elevated, in: Circle())
                }
                .buttonStyle(.plain)
            }

            Rectangle().fill(theme.border).frame(height: 1)

            if selectedTab == 0 {
                emulsionsTab
            } else {
                opticsTab
            }
        }
        .padding(18)
        .frame(width: 650, height: 500)
        .background(theme.module)
        .foregroundStyle(theme.ink)
        .onAppear {
            if activeStock.underReview { showUnderReview = true }
        }
    }

    private func drawerTab(_ title: String, index: Int) -> some View {
        let sel = selectedTab == index
        return Button { selectedTab = index } label: {
            Text(title)
                .font(NothingPalette.mono9)
                .tracking(0.8)
                .foregroundStyle(sel ? theme.invertedInk : theme.muted)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(sel ? theme.invertedBg : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var emulsionsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Version picker if available
            if m.edit.virtual == nil && (!m.edit.versions.releases.isEmpty || !m.edit.versions.experiments.isEmpty) {
                HStack(spacing: 8) {
                    NothingMicroTag(text: "REVISION", theme: theme)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(m.edit.versions.releases) { ver in
                                let active = m.edit.versions.current == ver
                                Button {
                                    m.edit.selectVersion(ver)
                                    m.changed()
                                } label: {
                                    Text(ver.name.uppercased())
                                        .font(NothingPalette.mono9)
                                        .foregroundStyle(active ? theme.invertedInk : theme.ink)
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(active ? theme.invertedBg : theme.elevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NothingMicroTag(text: "RELEASED EMULSIONS (13)", theme: theme)
                    stockGrid(ArtStock.released)

                    Rectangle().fill(theme.border).frame(height: 1).padding(.vertical, 2)

                    Button { showUnderReview.toggle() } label: {
                        HStack {
                            Circle().fill(showUnderReview ? theme.red : theme.muted).frame(width: 5, height: 5)
                            NothingMicroTag(text: "UNDER REVIEW ARCHIVE (\(ArtStock.underReviewList.count))", theme: theme)
                            Spacer()
                            Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(theme.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showUnderReview {
                        ForEach(ArtStock.underReviewSubgroups, id: \.0) { cat, items in
                            VStack(alignment: .leading, spacing: 8) {
                                NothingMicroTag(text: "\(cat.title) (\(items.count))", theme: theme)
                                stockGrid(items)
                            }
                        }
                    }
                }
                .padding(.trailing, 6)
            }
        }
    }

    private func stockGrid(_ items: [ArtStock]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
            ForEach(items) { item in
                let isSel = activeStock == item
                Button {
                    m.edit.setStock(item.id)
                    m.changed()
                } label: {
                    VStack(spacing: 6) {
                        NothingXRayCartridge(stock: item, theme: theme, selected: isSel)
                        Text(item.name)
                            .font(.system(size: 10.5, weight: isSel ? .semibold : .medium))
                            .foregroundStyle(isSel ? theme.ink : theme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var opticsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    // Left column: Format, Balance, Output, RAW Exposure
                    VStack(alignment: .leading, spacing: 14) {
                        if m.edit.material != "neutral" {
                            VStack(alignment: .leading, spacing: 7) {
                                NothingMicroTag(text: "FILM FORMAT (GATE)", theme: theme)
                                HStack(spacing: 6) {
                                    ForEach([16, 36, 56, 90], id: \.self) { mm in
                                        let sel = Int(m.edit.finish.gate_mm) == mm
                                        Button {
                                            m.edit.finish.gate_mm = Double(mm)
                                            m.changed()
                                        } label: {
                                            Text("\(mm) MM")
                                                .font(NothingPalette.mono10)
                                                .foregroundStyle(sel ? theme.invertedInk : theme.ink)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 7)
                                                .background(sel ? theme.invertedBg : theme.elevated, in: RoundedRectangle(cornerRadius: 10))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    NothingMicroTag(text: "LAB BALANCE", theme: theme)
                                    Spacer()
                                    if !m.isRaw {
                                        Text("REQUIRES RAW").font(NothingPalette.mono9).foregroundStyle(theme.muted)
                                    }
                                }
                                HStack(spacing: 6) {
                                    pillOption("BALANCED", active: m.edit.one_light != true, disabled: !m.isRaw) {
                                        m.edit.one_light = nil; m.changed()
                                    }
                                    pillOption("ONE-LIGHT", active: m.edit.one_light == true, disabled: !m.isRaw) {
                                        m.edit.one_light = true; m.changed()
                                    }
                                }
                            }

                            if m.edit.material == "negative" {
                                VStack(alignment: .leading, spacing: 7) {
                                    NothingMicroTag(text: "PRINT / SCAN OUTPUT", theme: theme)
                                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                        ForEach(NegativeOutputCode.allCases) { code in
                                            pillOption(code.title.uppercased(), active: m.edit.scanOutputID == code.rawValue) {
                                                m.selectPrintOutput(code.rawValue)
                                            }
                                        }
                                    }
                                }
                            } else if m.edit.material == "reversal" {
                                VStack(alignment: .leading, spacing: 7) {
                                    NothingMicroTag(text: "SLIDE VIEWING", theme: theme)
                                    HStack(spacing: 6) {
                                        pillOption("LIGHTBOX D50", active: m.edit.effectiveSlideView == "lightbox") {
                                            m.applySlideView("lightbox")
                                        }
                                        pillOption("LAB SCAN", active: m.edit.effectiveSlideView == "lab_scan") {
                                            m.applySlideView("lab_scan")
                                        }
                                    }
                                }
                            }
                        }

                        // Emulsion Texture Dot Sliders
                        if m.edit.material != "neutral" {
                            VStack(alignment: .leading, spacing: 10) {
                                NothingMicroTag(text: "PHYSICAL EMULSION TEXTURE", theme: theme)
                                NothingDotSlider(
                                    title: "Grain",
                                    value: m.edit.finish.grain,
                                    range: 0...2, defaultValue: 1.0, step: 0.05,
                                    valueText: ArtFormat.unsigned(m.edit.finish.grain, unit: "×"),
                                    theme: theme
                                ) { m.edit.finish.grain = $0; m.changed(slow: true) }

                                NothingDotSlider(
                                    title: "Halation",
                                    value: m.edit.finish.halation,
                                    range: 0...2, defaultValue: 1.0, step: 0.05,
                                    valueText: ArtFormat.unsigned(m.edit.finish.halation, unit: "×"),
                                    theme: theme
                                ) { m.edit.finish.halation = $0; m.changed(slow: true) }

                                NothingDotSlider(
                                    title: "Diffusion",
                                    value: m.edit.finish.diffusion,
                                    range: 0...2, defaultValue: 1.0, step: 0.05,
                                    valueText: ArtFormat.unsigned(m.edit.finish.diffusion, unit: "×"),
                                    theme: theme
                                ) { m.edit.finish.diffusion = $0; m.changed(slow: true) }
                            }
                            .padding(12)
                            .background(theme.elevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Right column: Spectral Wratten Lens Filters + RAW Exposure
                    VStack(alignment: .leading, spacing: 12) {
                        if m.edit.material != "neutral" {
                            NothingMicroTag(text: "SPECTRAL WRATTEN FILTERS", theme: theme)
                            SpectralFilters(
                                mounted: Binding(get: { m.edit.lens }, set: {
                                    m.edit.lens = $0
                                    m.changed()
                                }),
                                stockID: m.edit.stockID
                            ) {
                                if let photo = m.filterProof {
                                    Image(nsImage: photo).resizable().scaledToFill()
                                }
                            }
                            .padding(12)
                            .background(theme.oledWell, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.border, lineWidth: 1))
                            .foregroundStyle(.white)
                            .environment(\.colorScheme, .dark)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            NothingMicroTag(text: "EXPOSURE ANCHOR", theme: theme)
                            AutoExposureControl(m: m)
                                .padding(10)
                                .background(theme.elevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .frame(width: 280)
                }
            }
        }
    }

    private func pillOption(_ title: String, active: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if active { Circle().fill(theme.red).frame(width: 5, height: 5) }
                Text(title)
                    .font(NothingPalette.mono9)
                    .tracking(0.6)
                    .lineLimit(1)
            }
            .foregroundStyle(active ? theme.invertedInk : theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .background(active ? theme.invertedBg : theme.elevated, in: RoundedRectangle(cornerRadius: 10))
            .opacity(disabled ? 0.38 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
