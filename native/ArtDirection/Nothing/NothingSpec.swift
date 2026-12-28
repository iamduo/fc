import SwiftUI

// MARK: - Live Interactive Design System Spec Sheet: FC (1) // SYSTEM SPEC

struct NothingSpecSheet: View {
    @SwiftUI.State var surfaceMode: NothingSurfaceMode
    @SwiftUI.State private var exposure: Double = 0.50
    @SwiftUI.State private var grain: Double = 1.25
    @SwiftUI.State private var labOn: Bool = true
    @SwiftUI.State private var splitOn: Bool = false
    @SwiftUI.State private var stripsOn: Bool = true

    init(initialMode: NothingSurfaceMode = .obsidian) {
        _surfaceMode = State(initialValue: initialMode)
    }

    private var theme: NothingTheme { NothingTheme(mode: surfaceMode) }

    private let specimenStocks = ["negative", "cinestill800t", "ektar100", "ektachrome100", "provia100f", "velvia50", "kodachrome64"]

    private var swatches: [(String, String, Color)] {
        [
            ("VOID", "#000000", Color.black),
            ("CARBON", "#111214", Color(red: 0.067, green: 0.071, blue: 0.078)),
            ("ELEVATED", "#1B1D20", Color(red: 0.106, green: 0.112, blue: 0.125)),
            ("FOG", "#90949C", Color(red: 0.565, green: 0.580, blue: 0.612)),
            ("CHALK", "#EAEAE5", Color(red: 0.918, green: 0.918, blue: 0.902)),
            ("RED (1)", "#D71921", NothingPalette.red)
        ]
    }

    var body: some View {
        ZStack {
            theme.canvas.ignoresSafeArea()
            NothingExposedSubstrate(theme: theme, showTraces: true)

            VStack(alignment: .leading, spacing: 16) {
                // Header Bar
                HStack(spacing: 14) {
                    NothingDotMark(pitch: 2.8, ink: theme.ink)
                    VStack(alignment: .leading, spacing: 3) {
                        NdotText(text: "FILM COMPUTER (1)", pitch: 2.6, color: theme.ink)
                        NothingMicroTag(text: "DESIGN LANGUAGE SPECIFICATION  //  LONDON INDUSTRIAL TRANSPARENCY", theme: theme)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(NothingSurfaceMode.allCases, id: \.self) { m in
                            let sel = surfaceMode == m
                            Button { surfaceMode = m } label: {
                                Text(m.rawValue)
                                    .font(NothingPalette.mono9)
                                    .tracking(0.9)
                                    .foregroundStyle(sel ? theme.invertedInk : theme.muted)
                                    .padding(.horizontal, 11).padding(.vertical, 5)
                                    .background(sel ? theme.invertedBg : .clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(theme.module, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
                }

                // Section 01: Interactive Glyph Telemetry + Dot-Matrix Vernier
                NothingBentoCard(theme: theme, cornerRadius: 20, showScrews: true, showTraces: true) {
                    HStack(spacing: 22) {
                        VStack(alignment: .leading, spacing: 8) {
                            NothingMicroTag(text: "01 // GLYPH TELEMETRY & VERNIER", theme: theme, active: true)
                            Text("Optical Exposure Feedback")
                                .font(NothingPalette.sans15)
                                .foregroundStyle(theme.ink)
                            Text("Segmented white LED Glyph arcs map exposure displacement around 0 EV. Circular dot-matrix ticks scroll continuously beneath a fixed Nothing Red needle.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: 240, alignment: .leading)

                        // Interactive Glyph Arc Pod
                        VStack(spacing: 6) {
                            NothingGlyphArc(
                                normalizedValue: exposure / 3.0,
                                isDeveloping: false,
                                isLabActive: labOn,
                                theme: theme
                            )
                            .frame(width: 112, height: 62)

                            NdotText(
                                text: ArtFormat.signed(exposure, unit: " EV"),
                                pitch: 2.35,
                                dotRatio: 0.85,
                                color: abs(exposure) > 0.005 ? NothingPalette.redLED : Color(white: 0.95),
                                ghostColor: Color.white.opacity(0.06),
                                glow: abs(exposure) > 0.005
                            )
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(theme.oledWell, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(theme.border, lineWidth: 1))

                        // Interactive Dot-Vernier
                        VStack(spacing: 6) {
                            NothingDotVernier(
                                value: exposure,
                                domain: -3...3,
                                step: 0.5,
                                theme: theme,
                                label: { v in abs(v) < 0.01 ? "0" : String(format: "%+.1f", v).replacingOccurrences(of: ".0", with: "") },
                                onChange: { exposure = $0 },
                                onStep: { exposure = min(3, max(-3, exposure + Double($0) * 0.5)) }
                            )
                            NothingDotRangeBar(
                                value: exposure, domain: -3...3,
                                leftLabel: "-3", rightLabel: "+3 EV",
                                theme: theme
                            )
                        }
                    }
                    .padding(18)
                }
                .frame(height: 140)

                // Section 02: Transparent X-Ray Emulsion Cartridges
                NothingBentoCard(theme: theme, cornerRadius: 20, showScrews: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            NothingMicroTag(text: "02 // TRANSPARENT X-RAY CARTRIDGE SYSTEM", theme: theme)
                            Spacer()
                            NothingMicroTag(text: "3-LAYER EMULSION · 9-BAND SPECTRAL DOT SIGNATURE · DX CODE", theme: theme)
                        }
                        HStack(spacing: 0) {
                            ForEach(specimenStocks, id: \.self) { sid in
                                if let item = ArtStock.all.first(where: { $0.id == sid }) {
                                    VStack(spacing: 6) {
                                        NothingXRayCartridge(stock: item, theme: theme, selected: sid == "negative")
                                        Text(item.shortName)
                                            .font(NothingPalette.mono9)
                                            .foregroundStyle(sid == "negative" ? theme.ink : theme.muted)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .frame(height: 164)

                // Section 03: Tokens, Ndot Typography & Circular OS Widgets
                HStack(spacing: 14) {
                    // Palette Swatches
                    NothingBentoCard(theme: theme, cornerRadius: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            NothingMicroTag(text: "03 // SURFACE & SIGNAL", theme: theme)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                ForEach(swatches, id: \.0) { name, hex, col in
                                    VStack(alignment: .leading, spacing: 5) {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(col)
                                            .frame(height: 36)
                                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(theme.isDark ? 0.28 : 0.18), lineWidth: 1))
                                        Text(name).font(NothingPalette.mono9).foregroundStyle(theme.ink)
                                        Text(hex).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(theme.muted)
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }

                    // Typography Scale
                    NothingBentoCard(theme: theme, cornerRadius: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            NothingMicroTag(text: "04 // NDOT MATRIX & MONO TYPE", theme: theme)
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    NdotText(text: "+0.50 EV", pitch: 3.1, color: theme.ink)
                                    Spacer()
                                    Text("NDOT 5×7  /  3.1 PT").font(NothingPalette.mono9).foregroundStyle(theme.muted)
                                }
                                HStack {
                                    NdotText(text: "PORTRA 400", pitch: 2.3, color: theme.ink)
                                    Spacer()
                                    Text("NDOT 5×7  /  2.3 PT").font(NothingPalette.mono9).foregroundStyle(theme.muted)
                                }
                                HStack {
                                    NdotText(text: "DEVELOP  OUTPUT", pitch: 1.7, color: theme.muted)
                                    Spacer()
                                    Text("NDOT 5×7  /  1.7 PT").font(NothingPalette.mono9).foregroundStyle(theme.muted)
                                }
                                Rectangle().fill(theme.border).frame(height: 1)
                                HStack {
                                    Text("380–780 NM  ·  ISO 400  ·  C-41")
                                        .font(NothingPalette.mono10)
                                        .foregroundStyle(theme.ink)
                                    Spacer()
                                    Text("SF MONO 10.5").font(NothingPalette.mono9).foregroundStyle(theme.muted)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                    }

                    // Interactive OS Widgets
                    NothingBentoCard(theme: theme, cornerRadius: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            NothingMicroTag(text: "05 // HARDWARE WIDGETS", theme: theme)
                            HStack(spacing: 10) {
                                NothingCircularDisc(icon: "sparkles", label: "Lab Tech", active: labOn, theme: theme, diameter: 40, showRedPip: labOn) {
                                    labOn.toggle()
                                }
                                NothingCircularDisc(icon: "rectangle.split.2x1", label: "Split", active: splitOn, theme: theme, diameter: 40) {
                                    splitOn.toggle()
                                }
                                NothingCircularDisc(icon: "rectangle.split.3x1", label: "Strips", active: stripsOn, theme: theme, diameter: 40) {
                                    stripsOn.toggle()
                                }
                                Spacer()
                                HStack(spacing: 6) {
                                    Circle().fill(NothingPalette.redLED).frame(width: 7, height: 7)
                                    Text("REC · ON").font(NothingPalette.mono9).foregroundStyle(theme.ink).lineLimit(1)
                                }
                                .fixedSize()
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(theme.elevated, in: Capsule())
                                .overlay(Capsule().strokeBorder(theme.border, lineWidth: 1))
                            }

                            NothingDotSlider(
                                title: "Grain Density",
                                value: grain, range: 0...2, defaultValue: 1.0, step: 0.05,
                                valueText: ArtFormat.unsigned(grain, unit: "×"),
                                theme: theme
                            ) { grain = $0 }
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                    }
                    .frame(width: 280)
                }
                .frame(height: 196)
            }
            .padding(24)
        }
        .frame(width: 1060, height: 650)
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }
}
