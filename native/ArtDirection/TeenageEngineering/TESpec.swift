import SwiftUI

// MARK: - Live Interactive Industrial Design Poster: OP-FC // INDUSTRIAL SPEC

struct TESpecSheet: View {
    @SwiftUI.State var chassis: TEChassisFinish
    @SwiftUI.State private var filmEV: Double = 0.45
    @SwiftUI.State private var grain: Double = 1.15
    @SwiftUI.State private var halation: Double = 1.35
    @SwiftUI.State private var diffusion: Double = 0.85
    @SwiftUI.State private var demoStage: Int = 0

    init(initialFinish: TEChassisFinish = .field) {
        _chassis = State(initialValue: initialFinish)
    }

    private var theme: TETheme { TETheme(finish: chassis) }
    private let demoStock = ArtStock.all[0] // Portra 400
    private let trayStocks = ["negative", "cinestill800t", "ektar100", "ektachrome100", "provia100f", "velvia50", "kodachrome64"]

    private var swatches: [(String, String, Color)] {
        [
            ("alloy", "E4E3DF", Color(red: 0.894, green: 0.890, blue: 0.875)),
            ("stealth", "1E1F22", Color(red: 0.118, green: 0.122, blue: 0.133)),
            ("oled", "08090B", TEColors.oledVoid),
            ("orange", "F25422", TEColors.orange),
            ("blue", "3E9AD6", TEColors.blue),
            ("green", "6AB76B", TEColors.green),
            ("bone", "EBE9E3", TEColors.bone)
        ]
    }

    var body: some View {
        ZStack {
            TEChassisFace(theme: theme).ignoresSafeArea()

            // Corner CNC Torx Screws
            VStack {
                HStack { TEHexScrew(theme: theme, size: 9); Spacer(); TEHexScrew(theme: theme, size: 9) }
                Spacer()
                HStack { TEHexScrew(theme: theme, size: 9); Spacer(); TEHexScrew(theme: theme, size: 9) }
            }
            .padding(10)

            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack(spacing: 12) {
                    // Iconic 4-color encoder dot mark
                    HStack(spacing: 4) {
                        ForEach([TEColors.blue, TEColors.green, TEColors.bone, TEColors.orange], id: \.self) { c in
                            Circle().fill(c).overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.6))
                                .frame(width: 9, height: 9)
                        }
                    }
                    Text("op–fc")
                        .font(TEType.silk(20, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(theme.ink)
                    Text("film computer  /  industrial specification")
                        .font(TEType.data(10.5))
                        .foregroundStyle(theme.secondary)
                    Spacer()

                    HStack(spacing: 6) {
                        TEKeycap(icon: nil, label: "field", active: chassis == .field, theme: theme, width: 62, height: 28, showLED: true) {
                            chassis = .field
                        }
                        TEKeycap(icon: nil, label: "stealth", active: chassis == .stealth, theme: theme, width: 66, height: 28, showLED: true) {
                            chassis = .stealth
                        }
                    }
                }

                TEMilledSeam(theme: theme, vertical: false)

                // Section 01: Interactive OLED Vector Display + 4 Color-Coded Physical Encoders
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("01 / four-axis instrument")
                            .font(TEType.data(9.5, weight: .bold))
                            .foregroundStyle(TEColors.orange)
                        Text("turn any color-coded encoder to drive the live black oled vector schematic.")
                            .font(TEType.silk(12.5))
                            .foregroundStyle(theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        HStack(spacing: 6) {
                            TEKeycap(icon: nil, label: "develop", active: demoStage == 0, theme: theme, width: 68, height: 28) { demoStage = 0 }
                            TEKeycap(icon: nil, label: "output", active: demoStage == 1, theme: theme, width: 64, height: 28) { demoStage = 1 }
                        }
                    }
                    .frame(width: 190, alignment: .leading)

                    TEOLEDDisplay(
                        mode: demoStage == 0
                            ? .develop(filmEV: filmEV, grain: grain, halation: halation, diffusion: diffusion, stock: demoStock, gateMM: 36)
                            : .outputNegative(printEV: filmEV * 0.5, warmth: (grain - 1.0) * 0.4, tint: (halation - 1.0) * 0.3, output: .endura, stock: demoStock),
                        theme: theme
                    )
                    .frame(width: 390, height: 152)

                    HStack(spacing: 8) {
                        TEColorEncoder(
                            title: demoStage == 0 ? "film ev" : "print ev",
                            valueText: ArtFormat.signed(filmEV),
                            capColor: TEColors.orange,
                            fraction: (filmEV + 3) / 6,
                            isModified: abs(filmEV) > 0.01, isLocked: false, theme: theme, diameter: 56,
                            onDelta: { filmEV = min(3, max(-3, ((filmEV + $0 * 6) * 100).rounded() / 100)) },
                            onReset: { filmEV = 0 }
                        )
                        TEColorEncoder(
                            title: demoStage == 0 ? "grain" : "warmth",
                            valueText: ArtFormat.unsigned(grain, unit: "×"),
                            capColor: TEColors.blue,
                            fraction: grain / 2,
                            isModified: abs(grain - 1) > 0.01, isLocked: false, theme: theme, diameter: 56,
                            onDelta: { grain = min(2, max(0, ((grain + $0 * 2) * 100).rounded() / 100)) },
                            onReset: { grain = 1 }
                        )
                        TEColorEncoder(
                            title: demoStage == 0 ? "halation" : "tint",
                            valueText: ArtFormat.unsigned(halation, unit: "×"),
                            capColor: TEColors.green,
                            fraction: halation / 2,
                            isModified: abs(halation - 1) > 0.01, isLocked: false, theme: theme, diameter: 56,
                            onDelta: { halation = min(2, max(0, ((halation + $0 * 2) * 100).rounded() / 100)) },
                            onReset: { halation = 1 }
                        )
                        TEColorEncoder(
                            title: demoStage == 0 ? "diffusion" : "paper",
                            valueText: ArtFormat.unsigned(diffusion, unit: "×"),
                            capColor: TEColors.bone,
                            fraction: diffusion / 2,
                            isModified: abs(diffusion - 1) > 0.01, isLocked: false, theme: theme, diameter: 56,
                            onDelta: { diffusion = min(2, max(0, ((diffusion + $0 * 2) * 100).rounded() / 100)) },
                            onReset: { diffusion = 1 }
                        )
                    }
                }
                .frame(height: 158)

                TEMilledSeam(theme: theme, vertical: false)

                // Section 02: Film Cassette Identity & Exploded 81λ Photochemical Flow
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("02 / emulsion cartridges & spectral pipeline")
                            .font(TEType.data(9.5, weight: .bold))
                            .foregroundStyle(theme.secondary)
                        Spacer()
                        Text("raw  →  81λ spectral  →  emulsion  →  enlarger  →  print")
                            .font(TEType.data(9.5, weight: .medium))
                            .foregroundStyle(theme.ink)
                    }
                    HStack(spacing: 8) {
                        ForEach(trayStocks, id: \.self) { sid in
                            if let item = ArtStock.all.first(where: { $0.id == sid }) {
                                TECassetteCard(stock: item, selected: sid == "negative", theme: theme)
                            }
                        }
                    }
                    .padding(10)
                    .background(theme.well.opacity(0.42), in: RoundedRectangle(cornerRadius: 12))
                }

                TEMilledSeam(theme: theme, vertical: false)

                // Section 03: Anodized Material Swatches + Keycap Matrix + Silkscreen Type
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("03 / anodized palette")
                            .font(TEType.data(9.5, weight: .bold))
                            .foregroundStyle(theme.secondary)
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(swatches, id: \.0) { name, hex, col in
                                VStack(alignment: .leading, spacing: 4) {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(col)
                                        .frame(width: 60, height: 40)
                                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.24), lineWidth: 0.8))
                                    Text(name).font(TEType.silk(10.5, weight: .semibold)).foregroundStyle(theme.ink).lineLimit(1)
                                    Text(hex).font(TEType.data(8.5)).foregroundStyle(theme.secondary).lineLimit(1)
                                }
                                .frame(width: 60, alignment: .leading)
                            }
                        }
                        .fixedSize()
                    }

                    TEMilledSeam(theme: theme, vertical: true).frame(height: 112)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("04 / tactile keys & pinholes")
                            .font(TEType.data(9.5, weight: .bold))
                            .foregroundStyle(theme.secondary)
                        HStack(spacing: 8) {
                            TEKeycap(icon: "rectangle.split.2x2", label: "", active: true, theme: theme, width: 38, height: 34) {}
                            TEKeycap(icon: "rectangle.split.3x1", label: "", active: false, theme: theme, width: 38, height: 34) {}
                            TEKeycap(icon: "crop", label: "", active: false, theme: theme, width: 38, height: 34) {}
                            TEKeycap(icon: "arrow.up.right", label: "export", active: false, theme: theme,
                                     width: 78, height: 34, showLED: false, accentFill: TEColors.orange) {}
                        }
                        Text("circular caps nested in cnc square pockets · drilled 1.5mm led pinholes")
                            .font(TEType.data(9))
                            .foregroundStyle(theme.secondary)
                    }

                    Spacer(minLength: 0)
                }
            }
            .padding(26)
        }
        .frame(width: 1080, height: 640)
        .preferredColorScheme(theme.isStealth ? .dark : .light)
    }
}
