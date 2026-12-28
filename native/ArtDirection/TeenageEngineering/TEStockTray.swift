import SwiftUI

// MARK: - Teenage Engineering Geometric Cassette Card & 39-Stock Tray

struct TECassetteCard: View {
    let stock: ArtStock
    let selected: Bool
    let theme: TETheme

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // Molded matte cassette shell
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(white: 0.12))
                VStack(spacing: 0) {
                    // Upper graphic label with bold Helvetica ISO numeral
                    HStack(alignment: .top) {
                        Text(stock.index)
                            .font(TEType.silk(stock.index.count > 3 ? 13 : 16, weight: .bold))
                            .tracking(-0.8)
                            .foregroundStyle(Color(white: 0.08))
                        Spacer(minLength: 0)
                        Text(stock.chemistry)
                            .font(TEType.data(7, weight: .bold))
                            .foregroundStyle(Color(white: 0.08).opacity(0.68))
                    }
                    .padding(.horizontal, 5)
                    .padding(.top, 4)
                    .frame(height: 28)
                    .background(stock.shell)

                    // Iconic diagonal TE geometric accent band
                    Canvas { ctx, size in
                        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(stock.shell))
                        for i in -1..<6 {
                            let x = Double(i) * 14.0
                            var band = Path()
                            band.move(to: CGPoint(x: x, y: size.height))
                            band.addLine(to: CGPoint(x: x + 7, y: 0))
                            band.addLine(to: CGPoint(x: x + 13, y: 0))
                            band.addLine(to: CGPoint(x: x + 6, y: size.height))
                            band.closeSubpath()
                            ctx.fill(band, with: .color(stock.stripe))
                        }
                    }
                    .frame(height: 14)

                    // Bottom sprocket / DX bar strip
                    HStack(spacing: 2) {
                        ForEach(0..<stock.dxBits.count, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(stock.dxBits[i] ? Color(white: 0.86) : Color(white: 0.24))
                                .frame(height: 4.5)
                        }
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 11)
                    .background(Color(white: 0.10))
                }
                .padding(.vertical, 3)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .frame(width: 78, height: 60)
            .shadow(color: .black.opacity(0.26), radius: 2, y: 1.5)
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(selected ? TEColors.orange : Color.black.opacity(0.45), lineWidth: selected ? 2 : 1)
            }

            Text(stock.name)
                .font(TEType.silk(10.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? theme.ink : theme.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.76)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(selected ? TEColors.orange.opacity(theme.isStealth ? 0.16 : 0.12) : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
    }
}

struct TEStockTray: View {
    @ObservedObject var m: Studio
    let theme: TETheme
    let onClose: () -> Void

    @SwiftUI.State private var tab = 0 // 0 = cassettes, 1 = optics & filters
    @SwiftUI.State private var showUnderReview = false

    private var activeStock: ArtStock { .active(m.edit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                TEReelBadge(stock: activeStock, isSpinning: false, theme: theme, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("film cassette tray")
                        .font(TEType.silk(16, weight: .semibold))
                        .foregroundStyle(theme.ink)
                    Text("\(activeStock.name.lowercased())  ·  \(activeStock.chemistry.lowercased())  ·  \(activeStock.balance.lowercased())")
                        .font(TEType.data(10))
                        .foregroundStyle(theme.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    TEKeycap(icon: nil, label: "cassettes", active: tab == 0, theme: theme, width: 78, height: 28, showLED: true) {
                        tab = 0
                    }
                    TEKeycap(icon: nil, label: "optics", active: tab == 1, theme: theme, width: 68, height: 28, showLED: true) {
                        tab = 1
                    }
                    TEKeycap(icon: "xmark", label: "", active: false, theme: theme, width: 32, height: 28, showLED: false) {
                        onClose()
                    }
                }
            }

            TEMilledSeam(theme: theme, vertical: false)

            if tab == 0 {
                cassettesBody
            } else {
                opticsBody
            }
        }
        .padding(18)
        .frame(width: 680, height: 500)
        .background(TEChassisFace(theme: theme))
        .foregroundStyle(theme.ink)
        .onAppear {
            if activeStock.underReview { showUnderReview = true }
        }
    }

    private var cassettesBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if m.edit.virtual == nil && !m.edit.versions.releases.isEmpty {
                HStack(spacing: 8) {
                    Text("rev").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                    ForEach(m.edit.versions.releases) { ver in
                        let sel = m.edit.versions.current == ver
                        Button {
                            m.edit.selectVersion(ver)
                            m.changed()
                        } label: {
                            Text(ver.name.lowercased())
                                .font(TEType.data(9.5, weight: sel ? .bold : .medium))
                                .foregroundStyle(sel ? Color.white : theme.ink)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(sel ? TEColors.orange : theme.well, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("released emulsions (13)")
                        .font(TEType.data(9.5, weight: .bold))
                        .foregroundStyle(theme.secondary)
                    cassetteGrid(ArtStock.released)

                    TEMilledSeam(theme: theme, vertical: false)

                    Button { showUnderReview.toggle() } label: {
                        HStack(spacing: 6) {
                            Circle().fill(showUnderReview ? TEColors.orange : theme.secondary).frame(width: 5, height: 5)
                            Text("under review archive (\(ArtStock.underReviewList.count))")
                                .font(TEType.data(9.5, weight: .bold))
                                .foregroundStyle(theme.ink)
                            Spacer()
                            Image(systemName: showUnderReview ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showUnderReview {
                        ForEach(ArtStock.underReviewSubgroups, id: \.0) { cat, items in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(cat.title.lowercased()) (\(items.count))")
                                    .font(TEType.data(9, weight: .semibold))
                                    .foregroundStyle(theme.secondary)
                                cassetteGrid(items)
                            }
                        }
                    }
                }
                .padding(.trailing, 6)
            }
        }
    }

    private func cassetteGrid(_ items: [ArtStock]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(items) { item in
                Button {
                    m.edit.setStock(item.id)
                    m.changed()
                } label: {
                    TECassetteCard(stock: item, selected: activeStock == item, theme: theme)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var opticsBody: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    if m.edit.material != "neutral" {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("film gate format").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                            HStack(spacing: 6) {
                                ForEach([16, 36, 56, 90], id: \.self) { mm in
                                    TEKeycap(icon: nil, label: "\(mm)mm", active: Int(m.edit.finish.gate_mm) == mm,
                                             theme: theme, width: 64, height: 30, showLED: true) {
                                        m.edit.finish.gate_mm = Double(mm)
                                        m.changed()
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("lab balance").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                                Spacer()
                                if !m.isRaw { Text("raw only").font(TEType.data(9)).foregroundStyle(theme.secondary) }
                            }
                            HStack(spacing: 6) {
                                TEKeycap(icon: nil, label: "balanced", active: m.edit.one_light != true,
                                         theme: theme, width: 120, height: 30, showLED: true, disabled: !m.isRaw) {
                                    m.edit.one_light = nil; m.changed()
                                }
                                TEKeycap(icon: nil, label: "one-light", active: m.edit.one_light == true,
                                         theme: theme, width: 120, height: 30, showLED: true, disabled: !m.isRaw) {
                                    m.edit.one_light = true; m.changed()
                                }
                            }
                        }

                        if m.edit.material == "negative" {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("enlarger / scan output").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                                    ForEach(NegativeOutputCode.allCases) { code in
                                        TEKeycap(icon: nil, label: code.title.lowercased(), active: m.edit.scanOutputID == code.rawValue,
                                                 theme: theme, width: 132, height: 30, showLED: true) {
                                            m.selectPrintOutput(code.rawValue)
                                        }
                                    }
                                }
                            }
                        } else if m.edit.material == "reversal" {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("slide viewing").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                                HStack(spacing: 6) {
                                    TEKeycap(icon: nil, label: "lightbox", active: m.edit.effectiveSlideView == "lightbox",
                                             theme: theme, width: 120, height: 30, showLED: true) {
                                        m.applySlideView("lightbox")
                                    }
                                    TEKeycap(icon: nil, label: "lab scan", active: m.edit.effectiveSlideView == "lab_scan",
                                             theme: theme, width: 120, height: 30, showLED: true) {
                                        m.applySlideView("lab_scan")
                                    }
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("raw anchor").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                        AutoExposureControl(m: m)
                            .padding(10)
                            .background(theme.well.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 8) {
                    Text("wratten spectral filters").font(TEType.data(9.5, weight: .bold)).foregroundStyle(theme.secondary)
                    if m.edit.material != "neutral" {
                        SpectralFilters(
                            mounted: Binding(get: { m.edit.lens }, set: {
                                m.edit.lens = $0; m.changed()
                            }),
                            stockID: m.edit.stockID
                        ) {
                            if let photo = m.filterProof {
                                Image(nsImage: photo).resizable().scaledToFill()
                            }
                        }
                        .padding(12)
                        .background(TEColors.oledVoid, in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.white)
                        .environment(\.colorScheme, .dark)
                    }
                }
                .frame(width: 288)
            }
        }
    }
}
