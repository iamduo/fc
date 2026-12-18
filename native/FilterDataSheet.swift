import SwiftUI

// Self-contained darkroom palette so this file compiles cleanly on Mac, Field (-D FIELD), and iPad.
private enum SheetTone {
    static let surface = Color(.sRGB, red: 0.067, green: 0.069, blue: 0.075)
    static let card = Color(.sRGB, red: 0.098, green: 0.102, blue: 0.112)
    static let well = Color(.sRGB, red: 0.050, green: 0.052, blue: 0.058)
    static let line = Color.white.opacity(0.14)
    static let softLine = Color.white.opacity(0.08)
    static let ink = Color(.sRGB, white: 0.95)
    static let muted = Color(.sRGB, white: 0.68)
    static let subtle = Color(.sRGB, white: 0.48)
    static let orange = Color(.sRGB, red: 1.0, green: 0.42, blue: 0.045)
    static let red = Color(.sRGB, red: 1.0, green: 0.39, blue: 0.37)
    static let green = Color(.sRGB, red: 0.33, green: 0.85, blue: 0.56)
    static let blue = Color(.sRGB, red: 0.34, green: 0.63, blue: 1.0)
    static let records = [red, green, blue]
    static let recordNames = ["Red", "Green", "Blue"]

    static let spectrum = Gradient(stops: [
        .init(color: Color(.sRGB, red: 0.42, green: 0.13, blue: 0.66), location: 0.00),
        .init(color: Color(.sRGB, red: 0.26, green: 0.22, blue: 0.79), location: 0.12),
        .init(color: Color(.sRGB, red: 0.15, green: 0.39, blue: 0.92), location: 0.21),
        .init(color: Color(.sRGB, red: 0.02, green: 0.71, blue: 0.83), location: 0.30),
        .init(color: Color(.sRGB, red: 0.13, green: 0.77, blue: 0.37), location: 0.40),
        .init(color: Color(.sRGB, red: 0.92, green: 0.70, blue: 0.03), location: 0.49),
        .init(color: Color(.sRGB, red: 0.98, green: 0.45, blue: 0.09), location: 0.56),
        .init(color: Color(.sRGB, red: 0.94, green: 0.27, blue: 0.27), location: 0.66),
        .init(color: Color(.sRGB, red: 0.63, green: 0.14, blue: 0.14, opacity: 0.55), location: 1.00)
    ])

    static func rgb(_ hex: Int) -> Color {
        Color(.sRGB, red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    static func waveName(_ nm: Int) -> String {
        switch nm {
        case ..<450: return "Violet"
        case ..<490: return "Blue"
        case ..<510: return "Cyan"
        case ..<565: return "Green"
        case ..<590: return "Yellow"
        case ..<625: return "Orange"
        default: return "Red"
        }
    }

    static func waveColor(_ nm: Int) -> Color {
        let stops: [(Double, Double, Double, Double)] = [
            (400, 0.42, 0.13, 0.66), (436, 0.26, 0.22, 0.79), (463, 0.15, 0.39, 0.92),
            (490, 0.02, 0.71, 0.83), (520, 0.13, 0.77, 0.37), (547, 0.92, 0.70, 0.03),
            (568, 0.98, 0.45, 0.09), (598, 0.94, 0.27, 0.27), (700, 0.63, 0.14, 0.14)
        ]
        let x = Double(nm)
        for i in 0..<(stops.count - 1) {
            let a = stops[i], b = stops[i + 1]
            if x <= b.0 {
                let t = max(0, min(1, (x - a.0) / (b.0 - a.0)))
                return Color(.sRGB, red: a.1 + (b.1 - a.1) * t, green: a.2 + (b.2 - a.2) * t, blue: a.3 + (b.3 - a.3) * t)
            }
        }
        return Color(.sRGB, red: 0.63, green: 0.14, blue: 0.14)
    }

    static func kelvinColor(_ k: Double) -> Color {
        let t = max(1500, min(25000, k)) / 100.0
        let r: Double, g: Double, b: Double
        if t <= 66 {
            r = 255
            g = 99.4708025861 * log(t) - 161.1195681661
            b = t <= 19 ? 0 : 138.5177312231 * log(t - 10) - 305.0447927307
        } else {
            r = 329.698727446 * pow(t - 60, -0.1332047592)
            g = 288.1221695283 * pow(t - 60, -0.0755148492)
            b = 255
        }
        return Color(.sRGB, red: min(1, max(0, r / 255)), green: min(1, max(0, g / 255)), blue: min(1, max(0, b / 255)))
    }

    static func kelvinLabel(_ k: Double) -> String {
        switch k {
        case ...3000: return "Warm tungsten"
        case ...3500: return "Tungsten"
        case ...4500: return "Late sun"
        case ...5800: return "Daylight"
        case ...6800: return "Overcast"
        default: return "Open shade"
        }
    }

    static func signed(_ v: Double, decimals: Int = 2) -> String {
        let mag = String(format: "%.\(decimals)f", abs(v))
        return (v >= 0 ? "+" : "−") + mag
    }
}

private enum ReferenceStock: String, CaseIterable, Identifiable {
    case ektachrome100 = "Ektachrome 100"
    case portra400 = "Portra 400"
    case cinestill800t = "CineStill 800T"
    var id: String { rawValue }

    var process: String {
        switch self {
        case .ektachrome100: return "E-6"
        case .portra400: return "C-41"
        case .cinestill800t: return "C-41 · 3200 K"
        }
    }
    var finish: String {
        self == .ektachrome100 ? "D50 lightbox" : "Endura / Crystal Archive"
    }
    var referenceWhite: String {
        self == .cinestill800t ? "3200 K tungsten" : "D55 daylight"
    }

    static func from(stockID: String?) -> ReferenceStock {
        guard let id = stockID?.lowercased() else { return .ektachrome100 }
        if id.contains("800") || id.contains("cinestill") { return .cinestill800t }
        if id.contains("portra") || id == "negative" { return .portra400 }
        return .ektachrome100
    }

    // Normalized 400..700 nm (10 nm step) R, G, B spectral sensitivities from filmcomputer/stocks.py.
    var sensitivity: [[Double]] {
        switch self {
        case .ektachrome100:
            return [
                [0,0,0,0,0,0,0,0,0,0,0,0,0,0.001,0.001,0.002,0.003,0.005,0.019,0.093,0.19,0.256,0.362,0.515,0.763,1,0.28,0.027,0.006,0.002,0],
                [0,0,0,0,0,0.001,0.002,0.004,0.014,0.043,0.097,0.148,0.201,0.295,0.409,0.514,0.492,0.508,0.345,0.039,0.008,0.001,0,0,0,0,0,0,0,0,0],
                [0.151,0.395,0.562,0.663,0.438,0.459,0.504,0.286,0.062,0.027,0.016,0.008,0.004,0.002,0.001,0.001,0.001,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
            ]
        case .portra400:
            return [
                [0.001,0.001,0.001,0.001,0.001,0.002,0.002,0.003,0.004,0.007,0.009,0.013,0.016,0.017,0.016,0.018,0.032,0.07,0.192,0.334,0.454,0.589,0.656,0.664,0.952,1,0.344,0.059,0.01,0.002,0],
                [0.08,0.071,0.059,0.051,0.046,0.046,0.049,0.065,0.122,0.205,0.264,0.323,0.404,0.545,0.723,0.697,0.55,0.416,0.183,0.042,0.008,0.002,0,0,0,0,0,0,0,0,0],
                [0.7,0.649,0.632,0.636,0.584,0.576,0.663,0.489,0.168,0.051,0.021,0.008,0.003,0.001,0.001,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
            ]
        case .cinestill800t:
            return [
                [0,0,0,0.001,0.001,0.001,0.001,0.001,0.001,0.002,0.002,0.003,0.004,0.005,0.004,0.004,0.007,0.011,0.028,0.077,0.117,0.157,0.217,0.204,0.199,0.237,0.217,0.101,0.042,0.019,0.01],
                [0.002,0.002,0.003,0.004,0.006,0.008,0.011,0.014,0.031,0.078,0.139,0.183,0.231,0.3,0.409,0.501,0.416,0.326,0.211,0.046,0.006,0.001,0,0,0,0,0,0,0,0,0],
                [0.983,1,0.957,0.931,0.839,0.762,0.74,0.714,0.477,0.265,0.131,0.05,0.016,0.003,0.001,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
            ]
        }
    }
}

// Optical specification derived directly from filmcomputer/filters.py and spectra.py.
private struct FilterSpec {
    let lens: LensFilter
    let series: String
    let thirds: Int
    let factor: Double
    let lumT: Double
    let lumStops: Double
    let miredD55: Double
    let cct5500: Int
    let slot: Int
    let traceStep: String
    let compHex: Int
    let summary: String
    let typicalUse: String
    let curveNote: String
    let density10nm: [Double] // 400..700 nm, 31 samples
    let shifts: [ReferenceStock: [Double]] // Compensated D55 layer EV shift [R, G, B]

    var compColor: Color { SheetTone.rgb(compHex) }
    var gain: Double { pow(2.0, Double(thirds) / 3.0) }
    var evShort: String { "+\(lens.finish.stops) EV" }

    func rawT(_ i: Int) -> Double { pow(10.0, -density10nm[i]) * 100.0 }
    func compT(_ i: Int) -> Double { rawT(i) * gain }
    func rawD(_ i: Int) -> Double { density10nm[i] }
    func compD(_ i: Int) -> Double { density10nm[i] - (Double(thirds) / 3.0) * log10(2.0) }
    func evShifts(for stock: ReferenceStock) -> [Double] { shifts[stock] ?? [0, 0, 0] }

    static func of(_ lens: LensFilter) -> FilterSpec {
        switch lens {
        case .warmLight:
            return FilterSpec(
                lens: lens, series: "81 Series · Light Balancing",
                thirds: 1, factor: 1.26, lumT: 82.1, lumStops: 0.28, miredD55: 15.3, cct5500: 5045,
                slot: 2, traceStep: "10 nm trace", compHex: 0xFFFFF7,
                summary: "Gently trims short-wave blue light to take the cold edge off overcast daylight, flash, or cool-leaning reversal stocks.",
                typicalUse: "Mild shade, flash warmth, subtle skin softening",
                curveNote: "81A has the shallowest slope of the warming trio. After the fixed +⅓ stop compensation, green stays near unity while red gains slightly (+0.13 EV) and blue dips (−0.14 EV).",
                density10nm: [0.186,0.183,0.171,0.154,0.138,0.126,0.119,0.113,0.109,0.106,0.105,0.102,0.100,0.095,0.089,0.085,0.083,0.082,0.082,0.081,0.077,0.072,0.065,0.060,0.058,0.057,0.057,0.055,0.054,0.053,0.050],
                shifts: [.ektachrome100: [0.129, 0.041, -0.136], .portra400: [0.115, 0.015, -0.147], .cinestill800t: [0.122, 0.033, -0.141]]
            )
        case .warm:
            return FilterSpec(
                lens: lens, series: "81 Series · Light Balancing",
                thirds: 1, factor: 1.26, lumT: 72.1, lumStops: 0.47, miredD55: 31.9, cct5500: 4634,
                slot: 1, traceStep: "5 nm trace", compHex: 0xFFF2DF,
                summary: "A classic field warming filter for slide film in open shade or high-altitude daylight. Pulls back blue records roughly half a stop without turning neutrals orange.",
                typicalUse: "Open shade, overcast skies, Ektachrome balance",
                curveNote: "81C loses 0.47 EV of raw luminous transmittance under D55, while Kodak’s fixed compensation adds +⅓ EV (0.33). That slight extra density remains faithfully in the render.",
                density10nm: [0.336,0.3321,0.3099,0.2801,0.2429,0.2181,0.201,0.192,0.187,0.182,0.178,0.1769,0.174,0.1669,0.149,0.1429,0.14,0.1379,0.1371,0.131,0.121,0.1049,0.093,0.0859,0.0809,0.078,0.0751,0.0719,0.068,0.065,0.061],
                shifts: [.ektachrome100: [0.044, -0.163, -0.491], .portra400: [0.015, -0.209, -0.510], .cinestill800t: [0.030, -0.176, -0.499]]
            )
        case .amber:
            return FilterSpec(
                lens: lens, series: "85 Series · Color Conversion",
                thirds: 2, factor: 1.59, lumT: 55.5, lumStops: 0.85, miredD55: 172.2, cct5500: 2779,
                slot: 3, traceStep: "10 nm trace", compHex: 0xFFDD9A,
                summary: "Strong amber conversion glass traditionally mounted to shoot tungsten-balanced stocks like CineStill 800T (3200 K) in daylight without a heavy blue cast.",
                typicalUse: "Tungsten film (800T) in daylight, strong amber cast",
                curveNote: "85B rises steeply below 450 nm, blocking over 98% of violet light at 400 nm (D = 1.76). Switching to Density (D) makes that short-wave wall easier to read.",
                density10nm: [1.76,1.04,0.82,0.73,0.68,0.65,0.61,0.56,0.51,0.47,0.42,0.39,0.39,0.39,0.38,0.36,0.33,0.27,0.18,0.12,0.08,0.06,0.05,0.045,0.043,0.042,0.042,0.042,0.042,0.042,0.042],
                shifts: [.ektachrome100: [0.499, -0.410, -1.662], .portra400: [0.442, -0.594, -1.794], .cinestill800t: [0.464, -0.475, -1.723]]
            )
        case .coolLight:
            return FilterSpec(
                lens: lens, series: "82 Series · Light Balancing",
                thirds: 1, factor: 1.26, lumT: 72.5, lumStops: 0.46, miredD55: -18.1, cct5500: 6142,
                slot: 4, traceStep: "10 nm trace", compHex: 0xEEF6FF,
                summary: "A subtle pale-blue glass that dials back warm early-morning or late-afternoon light while preserving natural skin warmth.",
                typicalUse: "Restraining warm golden hour or tungsten lamps",
                curveNote: "82A slopes downward toward red, passing ~82% at 450 nm while attenuating 650 nm red to ~65%. With +⅓ stop compensation, blue stays nearly unchanged while red pulls back.",
                density10nm: [0.096,0.092,0.088,0.085,0.084,0.087,0.091,0.096,0.102,0.108,0.115,0.122,0.129,0.135,0.137,0.139,0.143,0.146,0.146,0.144,0.145,0.151,0.161,0.172,0.181,0.187,0.19,0.19,0.191,0.192,0.19],
                shifts: [.ektachrome100: [-0.246, -0.125, 0.035], .portra400: [-0.221, -0.098, 0.031], .cinestill800t: [-0.233, -0.115, 0.026]]
            )
        case .cool:
            return FilterSpec(
                lens: lens, series: "82 Series · Light Balancing",
                thirds: 2, factor: 1.59, lumT: 62.9, lumStops: 0.67, miredD55: -34.1, cct5500: 6859,
                slot: 5, traceStep: "10 nm trace", compHex: 0xEFFFFF,
                summary: "A stronger cooling glass roughly twice the mired shift of 82A. Useful for neutralizing household incandescent lamps on tungsten film or pushing daylight crisp and cool.",
                typicalUse: "Warm tungsten indoors, crisp cool daylight",
                curveNote: "82B’s raw luminous loss (0.67 EV) matches its fixed +⅔ stop compensation almost exactly. Toggle Compensated mode to see the curve pivot cleanly around 540 nm.",
                density10nm: [0.115,0.108,0.102,0.099,0.099,0.104,0.113,0.124,0.136,0.15,0.163,0.175,0.187,0.19,0.193,0.2,0.201,0.199,0.202,0.213,0.23,0.245,0.259,0.267,0.269,0.27,0.272,0.273,0.272,0.27,0.265],
                shifts: [.ektachrome100: [-0.203, 0.022, 0.306], .portra400: [-0.170, 0.064, 0.299], .cinestill800t: [-0.184, 0.035, 0.289]]
            )
        case .blue:
            return FilterSpec(
                lens: lens, series: "80 Series · Color Conversion",
                thirds: 6, factor: 4.00, lumT: 30.4, lumStops: 1.72, miredD55: -154.7, cct5500: 61006,
                slot: 6, traceStep: "10 nm trace", compHex: 0xC7FFFF,
                summary: "Deep blue conversion glass designed to shoot daylight-balanced film (5500 K) under 3200 K tungsten studio lighting. Absorbs over two-thirds of total visible light.",
                typicalUse: "Daylight film under 3200 K tungsten, dramatic cyan-blue",
                curveNote: "80A transmits ~72% at 450 nm but only ~18% at 650 nm—a two-stop spread. Under +2 stops compensation (4×), the blue layer climbs to +1.48 EV relative to unfiltered D55 white.",
                density10nm: [0.19,0.16,0.14,0.13,0.13,0.145,0.17,0.2,0.235,0.27,0.32,0.37,0.415,0.46,0.5,0.54,0.57,0.59,0.61,0.64,0.66,0.68,0.7,0.72,0.735,0.735,0.72,0.715,0.725,0.75,0.745],
                shifts: [.ektachrome100: [-0.372, 0.303, 1.476], .portra400: [-0.288, 0.564, 1.452], .cinestill800t: [-0.307, 0.399, 1.426]]
            )
        }
    }
}

struct FilterDataSheet: View {
    @Binding var mounted: LensFilter?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewState private var selected: LensFilter
    @ViewState private var tab = 0
    @ViewState private var showDensity = false
    @ViewState private var compensated = false
    @ViewState private var compareAll = false
    @ViewState private var overlayStock: ReferenceStock?
    @ViewState private var activeStock: ReferenceStock
    @ViewState private var probeIndex = 5 // 450 nm
    @ViewState private var kelvin = 5500.0
    @ViewState private var exploded = true
    @ViewState private var activeStage = 0
    @ViewState private var tableStep = 2

    init(initial: LensFilter, mounted: Binding<LensFilter?>, stockID: String? = nil) {
        self._mounted = mounted
        let ref = ReferenceStock.from(stockID: stockID)
        self._selected = ViewState(initialValue: initial)
        self._activeStock = ViewState(initialValue: ref)
        self._overlayStock = ViewState(initialValue: ref)
    }

    private var spec: FilterSpec { FilterSpec.of(selected) }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(SheetTone.orange).frame(height: 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    masthead
                    specStrip
                    tabBar
                    Group {
                        switch tab {
                        case 0: curveTab
                        case 1: explodedTab
                        default: tableTab
                        }
                    }
                    .padding(18)
                    footer
                }
            }
        }
        .background(SheetTone.surface)
        .foregroundStyle(SheetTone.ink)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 660, minHeight: 540, idealHeight: 680)
        #else
        .presentationDragIndicator(.visible)
        .presentationBackground(SheetTone.surface)
        #endif
    }

    // MARK: - Masthead

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                FilmComputerMark()
                    .frame(width: 24, height: 24)
                HStack(spacing: 6) {
                    Text("FILM COMPUTER")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .tracking(1.5)
                    Text("/").foregroundStyle(SheetTone.subtle)
                    Text("TECHNICAL DATA")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(SheetTone.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text("FC-OPT-\(selected.rawValue)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.75))
                Button("Done") { dismiss() }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(SheetTone.ink)
                    .padding(.horizontal, 10).padding(.vertical, 4.5)
                    .background(SheetTone.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.75))
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(spec.series.uppercased())
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .tracking(1.3)
                        .foregroundStyle(SheetTone.orange)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(selected.rawValue)
                            .font(.system(size: 32, weight: .bold, design: .monospaced))
                        Text(selected.finish.name)
                            .font(.system(size: 20, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Text(spec.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(SheetTone.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(2)
                }
                Spacer(minLength: 8)
                specimenBox
            }

            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(LensFilter.allCases, id: \.self) { lens in
                            let on = lens == selected
                            Button { selected = lens } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(lens.glass)
                                        .frame(width: 9, height: 9)
                                        .overlay(Circle().strokeBorder(.black.opacity(0.45), lineWidth: 0.6))
                                    Text(lens.rawValue)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                }
                                .foregroundStyle(on ? .white : SheetTone.muted)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Capsule().fill(on ? SheetTone.orange : SheetTone.well))
                                .overlay(Capsule().strokeBorder(on ? SheetTone.orange : SheetTone.line, lineWidth: 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                mountActionButton
            }
        }
        .padding(18)
        .background(SheetTone.card)
    }

    private var specimenBox: some View {
        HStack(spacing: 8) {
            VStack(spacing: 4) {
                FilterRing(lens: selected, seated: false)
                    .frame(width: 40, height: 40)
                Text("Raw").font(.system(size: 10, design: .monospaced)).foregroundStyle(SheetTone.muted)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(SheetTone.subtle)
                .offset(y: -8)
            VStack(spacing: 4) {
                FilterRing(lens: selected, seated: false, glassOverride: spec.compColor)
                    .frame(width: 40, height: 40)
                Text("Comp.").font(.system(size: 10, design: .monospaced)).foregroundStyle(SheetTone.muted)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.softLine, lineWidth: 0.75))
    }

    private var mountActionButton: some View {
        let isMounted = mounted == selected
        return Button {
            mounted = isMounted ? nil : selected
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isMounted ? "checkmark" : "plus")
                    .font(.system(size: 10, weight: .bold))
                Text(isMounted ? "Mounted" : "Mount")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(isMounted ? SheetTone.orange : SheetTone.ink)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(isMounted ? SheetTone.orange.opacity(0.14) : SheetTone.well))
            .overlay(Capsule().strokeBorder(isMounted ? SheetTone.orange.opacity(0.7) : SheetTone.line, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .help(isMounted ? "Remove filter from lens" : "Mount \(selected.rawValue) onto lens")
    }

    // MARK: - 4-Column Spec Strip

    private var specStrip: some View {
        let cctText = spec.cct5500 > 20000 ? "5500 → >20k K" : "5500 → \(spec.cct5500) K"
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 0) {
            specCell("COMPENSATION", selected.compensation, String(format: "Factor %.2f× · once", spec.factor))
            specCell("LUMINOUS T", String(format: "%.1f%%", spec.lumT), String(format: "%.2f EV raw loss", spec.lumStops), leftRule: true)
            specCell("SHIFT (D55)", "\(SheetTone.signed(spec.miredD55, decimals: 1)) MK⁻¹", cctText, leftRule: true)
            specCell("REFERENCE", "Wratten 2", "\(spec.traceStep) · Slot \(spec.slot)", leftRule: true)
        }
        .background(SheetTone.well.opacity(0.75))
        .overlay(alignment: .top) { Rectangle().fill(SheetTone.line).frame(height: 0.75) }
        .overlay(alignment: .bottom) { Rectangle().fill(SheetTone.line).frame(height: 0.75) }
    }

    private func specCell(_ label: String, _ value: String, _ sub: String, leftRule: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(SheetTone.subtle)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 10.5))
                .foregroundStyle(SheetTone.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .overlay(alignment: .leading) {
            if leftRule { Rectangle().fill(SheetTone.softLine).frame(width: 0.75) }
        }
    }

    // MARK: - Tabs

    private var tabBar: some View {
        let items = [("01", "Spectral Curve"), ("02", "Optical Path"), ("03", "Data & Source")]
        return HStack(spacing: 4) {
            ForEach(0..<items.count, id: \.self) { i in
                let on = tab == i
                Button { tab = i } label: {
                    HStack(spacing: 5) {
                        Text(items[i].0)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(on ? SheetTone.orange : SheetTone.subtle)
                        Text(items[i].1)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(on ? SheetTone.ink : SheetTone.muted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(on ? SheetTone.orange : .clear).frame(height: 2)
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .background(SheetTone.card)
        .overlay(alignment: .bottom) { Rectangle().fill(SheetTone.line).frame(height: 0.75) }
    }

    // MARK: - Tab 01: Spectral Curve

    private var curveTab: some View {
        let nm = 400 + probeIndex * 10
        return VStack(alignment: .leading, spacing: 14) {
            // Controls row
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    metricToggle
                    compToggle
                    Spacer()
                    compareToggle
                    stockMenu
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { metricToggle; compToggle }
                    HStack(spacing: 8) { compareToggle; stockMenu }
                }
            }

            // Live wavelength loupe bar
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Circle().fill(SheetTone.waveColor(nm)).frame(width: 8, height: 8)
                    Text("\(nm) nm").font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Text(SheetTone.waveName(nm)).font(.system(size: 11.5)).foregroundStyle(SheetTone.muted)
                }
                Spacer()
                HStack(spacing: 12) {
                    readout("T", String(format: "%.1f%%", spec.rawT(probeIndex)))
                    readout("D", String(format: "%.3f", spec.rawD(probeIndex)))
                    readout("Comp", String(format: "%.1f%%", spec.compT(probeIndex)))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(SheetTone.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.softLine, lineWidth: 0.75))

            // Chart + spectral axis
            VStack(spacing: 5) {
                SpectralCurveCanvas(
                    spec: spec,
                    showDensity: showDensity,
                    compensated: compensated,
                    compareAll: compareAll,
                    overlayStock: overlayStock,
                    probeIndex: $probeIndex
                )
                .frame(height: 230)

                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(LinearGradient(gradient: SheetTone.spectrum, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 5)
                    .padding(.leading, 44).padding(.trailing, 10)
            }

            Divider().overlay(SheetTone.softLine)

            // EV shifts + reading note
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    let target = overlayStock ?? activeStock
                    HStack {
                        Text("LAYER SHIFT (D55, COMP.)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .tracking(0.8).foregroundStyle(SheetTone.subtle)
                        Spacer()
                        Text(target.rawValue).font(.system(size: 10.5)).foregroundStyle(SheetTone.muted)
                    }
                    let shifts = spec.evShifts(for: target)
                    ForEach(0..<3, id: \.self) { i in
                        evBar(SheetTone.recordNames[i], value: shifts[i], color: SheetTone.records[i])
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    Text("READING THIS CURVE")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.8).foregroundStyle(SheetTone.subtle)
                    Text(spec.curveNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SheetTone.muted)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        legendDot(SheetTone.orange, "Filter")
                        legendDot(SheetTone.red.opacity(0.75), "R")
                        legendDot(SheetTone.green.opacity(0.75), "G")
                        legendDot(SheetTone.blue.opacity(0.75), "B sens.")
                    }
                    .padding(.top, 2)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(SheetTone.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.softLine, lineWidth: 0.75))
            }
        }
    }

    private var metricToggle: some View {
        pillPair("Transmittance", "Density (D)", isSecond: $showDensity)
    }

    private var compToggle: some View {
        pillPair("Raw", "Compensated", isSecond: $compensated)
    }

    private func pillPair(_ a: String, _ b: String, isSecond: Binding<Bool>) -> some View {
        HStack(spacing: 2) {
            pillButton(a, active: !isSecond.wrappedValue) { isSecond.wrappedValue = false }
            pillButton(b, active: isSecond.wrappedValue) { isSecond.wrappedValue = true }
        }
        .padding(2)
        .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
    }

    private func pillButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(active ? SheetTone.ink : SheetTone.muted)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(active ? SheetTone.card : .clear))
        }
        .buttonStyle(.plain)
    }

    private var compareToggle: some View {
        Button { compareAll.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: compareAll ? "checkmark.square.fill" : "square")
                    .foregroundStyle(compareAll ? SheetTone.orange : SheetTone.subtle)
                    .font(.system(size: 11.5))
                Text("All 6").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(SheetTone.ink)
            .padding(.horizontal, 8).padding(.vertical, 5.5)
            .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private var stockMenu: some View {
        Menu {
            Button("None") { overlayStock = nil }
            Divider()
            ForEach(ReferenceStock.allCases) { s in
                Button {
                    overlayStock = s
                    activeStock = s
                } label: {
                    if overlayStock == s { Label(s.rawValue, systemImage: "checkmark") }
                    else { Text(s.rawValue) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(overlayStock?.rawValue ?? "No overlay")
                    .font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5))
                    .foregroundStyle(SheetTone.subtle)
            }
            .foregroundStyle(SheetTone.ink)
            .padding(.horizontal, 8).padding(.vertical, 5.5)
            .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .fixedSize()
    }

    private func readout(_ key: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(key + ":").foregroundStyle(SheetTone.subtle)
            Text(value).fontWeight(.semibold).foregroundStyle(SheetTone.ink)
        }
        .font(.system(size: 11, design: .monospaced))
        .monospacedDigit()
    }

    private func evBar(_ name: String, value: Double, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(SheetTone.muted)
                .frame(width: 38, alignment: .leading)
            GeometryReader { geo in
                let mid = geo.size.width / 2
                let frac = min(1, abs(value) / 2.0)
                let w = max(2, frac * mid)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(SheetTone.well)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(SheetTone.softLine, lineWidth: 0.6))
                    Rectangle().fill(SheetTone.line).frame(width: 0.8).offset(x: mid)
                    RoundedRectangle(cornerRadius: 2).fill(color)
                        .frame(width: w, height: geo.size.height - 4)
                        .offset(x: value >= 0 ? mid : mid - w)
                }
            }
            .frame(height: 14)
            Text("\(SheetTone.signed(value, decimals: 2)) EV")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .frame(width: 60, alignment: .trailing)
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 10, height: 2)
            Text(label).font(.system(size: 10)).foregroundStyle(SheetTone.subtle)
        }
    }

    // MARK: - Tab 02: Exploded Optical Path

    private var explodedTab: some View {
        let inMired = 1_000_000.0 / kelvin
        let outMired = inMired + spec.miredD55
        let outK = outMired > 18 ? (1_000_000.0 / outMired) : 99_999
        let inColor = SheetTone.kelvinColor(kelvin)
        let outColor = outK > 20_000 ? Color(.sRGB, red: 0.57, green: 0.73, blue: 1.0) : SheetTone.kelvinColor(outK)
        let shifts = spec.evShifts(for: activeStock)
        let detail = stageDetails[activeStage]

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text("SCENE LIGHT")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(SheetTone.subtle)
                    Slider(value: $kelvin, in: 2800...8000, step: 100)
                        .tint(SheetTone.orange)
                        .frame(width: 130)
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                    Text("\(Int(kelvin)) K")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .frame(width: 52, alignment: .leading)
                }
                Spacer()
                Menu {
                    ForEach(ReferenceStock.allCases) { s in
                        Button(s.rawValue) { activeStock = s }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeStock.rawValue).font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8.5)).foregroundStyle(SheetTone.subtle)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .fixedSize()

                Button(exploded ? "Collapse" : "Explode") {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.12)) {
                        exploded.toggle()
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
                .buttonStyle(.plain)
            }

            // CCT Bridge
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).fill(inColor)
                        .frame(width: 30, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.35), lineWidth: 0.7))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Incident").font(.system(size: 10)).foregroundStyle(SheetTone.subtle)
                        Text("\(Int(kelvin)) K · \(SheetTone.kelvinLabel(kelvin))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                }
                Spacer()
                Text("\(selected.rawValue) · \(SheetTone.signed(spec.miredD55, decimals: 0)) MK⁻¹")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(SheetTone.surface))
                    .overlay(Capsule().strokeBorder(SheetTone.line, lineWidth: 0.7))
                Spacer()
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6).fill(outColor)
                        .frame(width: 30, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.black.opacity(0.35), lineWidth: 0.7))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Filtered").font(.system(size: 10)).foregroundStyle(SheetTone.subtle)
                        Text(outK > 20_000 ? ">20,000 K · Extreme" : "\(Int(outK.rounded())) K · \(SheetTone.kelvinLabel(outK))")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                }
            }
            .padding(12)
            .background(SheetTone.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.softLine, lineWidth: 0.75))

            // 5 Exploded Stages
            HStack(spacing: exploded ? 10 : 2) {
                stageCard(index: 0, tag: "METER", title: "Scene Light", sub: "380–780 nm") {
                    RoundedRectangle(cornerRadius: 6).fill(inColor)
                        .overlay(Text("\(Int(kelvin)) K").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundStyle(.black.opacity(0.75)))
                }
                stageCard(index: 1, tag: "GLASS", title: "\(selected.rawValue) Filter", sub: String(format: "%.1f%% lum T", spec.lumT), highlightTag: true) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(SheetTone.surface)
                        FilterRing(lens: selected, seated: false)
                            .frame(width: 36, height: 36)
                            .rotation3DEffect(.degrees(exploded ? -22 : 0), axis: (x: 0, y: 1, z: 0))
                    }
                }
                stageCard(index: 2, tag: "GAIN", title: "Compensation", sub: String(format: "×%.2f once", spec.factor)) {
                    VStack(spacing: 1) {
                        Text(spec.evShort).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(SheetTone.orange)
                        Text("Fixed").font(.system(size: 9.5)).foregroundStyle(SheetTone.subtle)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SheetTone.surface, in: RoundedRectangle(cornerRadius: 6))
                }
                stageCard(index: 3, tag: "LAYERS", title: "Emulsion", sub: activeStock.rawValue) {
                    VStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { i in
                            HStack {
                                Text(["R","G","B"][i])
                                Spacer()
                                Text(SheetTone.signed(shifts[i], decimals: 2))
                            }
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .frame(maxHeight: .infinity)
                            .background(SheetTone.records[i].opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                }
                stageCard(index: 4, tag: "FINISH", title: "Dev & Print", sub: activeStock.process) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(SheetTone.surface)
                        Canvas { ctx, sz in
                            var p = Path()
                            p.move(to: CGPoint(x: 8, y: sz.height - 10))
                            p.addCurve(to: CGPoint(x: sz.width - 8, y: 10),
                                       control1: CGPoint(x: sz.width * 0.42, y: sz.height - 10),
                                       control2: CGPoint(x: sz.width * 0.58, y: 10))
                            ctx.stroke(p, with: .color(SheetTone.orange), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.12), value: exploded)

            // Inspector detail card
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(detail.title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(detail.file).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SheetTone.subtle)
                }
                Text(detail.body)
                    .font(.system(size: 12))
                    .foregroundStyle(SheetTone.muted)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(SheetTone.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(SheetTone.softLine, lineWidth: 0.75))
        }
    }

    private func stageCard<Visual: View>(index: Int, tag: String, title: String, sub: String, highlightTag: Bool = false, @ViewBuilder visual: () -> Visual) -> some View {
        let on = activeStage == index
        return Button { activeStage = index } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("0\(index + 1)").foregroundStyle(SheetTone.subtle)
                    Spacer()
                    Text(tag).foregroundStyle(highlightTag ? SheetTone.orange : SheetTone.subtle)
                }
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))

                visual().frame(height: 50)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Text(sub).font(.system(size: 9.5)).foregroundStyle(SheetTone.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SheetTone.card, in: RoundedRectangle(cornerRadius: exploded ? 9 : 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: exploded ? 9 : 4, style: .continuous)
                    .strokeBorder(on ? SheetTone.orange : SheetTone.line, lineWidth: on ? 1.3 : 0.7)
            )
        }
        .buttonStyle(.plain)
    }

    private var stageDetails: [(title: String, file: String, body: String)] {
        let s = spec
        let sh = s.evShifts(for: activeStock)
        return [
            ("01 · Scene Light & Metering", "spectra.py · assistant.py",
             "Incoming RGB pixels are reconstructed into an 81-band spectrum (380–780 nm at 5 nm) under the smooth D55 prior. Lab Tech meters the unfiltered stock here — before the glass sits in front of the lens — so the filter’s intentional warming or cooling is never cancelled out by automatic metering."),
            ("02 · \(selected.rawValue) Optical Glass (\(selected.finish.name))", "filters.py",
             String(format: "Each 5 nm wavelength is multiplied by the filter’s raw transmittance T(λ) = 10^(−D(λ)). For %@, that passes %.1f%% of D55 luminance overall (%.2f EV raw loss), shifting the spectrum by %@ MK⁻¹ before light ever reaches the emulsion.",
                    selected.rawValue, s.lumT, s.lumStops, SheetTone.signed(s.miredD55, decimals: 1))),
            ("03 · Fixed Exposure Compensation (\(selected.compensation))", "filters.py · stocks.py",
             String(format: "Like opening the aperture %@ on a real camera, the filtered spectrum is multiplied once by %.2f× (2^(%d/3)). The exposure denominator retains each stock’s unfiltered reference white (%@ for %@; D55 for daylight stocks, 3200 K for CineStill 800T) so the filter cast is never white-balanced away.",
                    selected.compensation, s.factor, s.thirds, activeStock.referenceWhite, activeStock.rawValue)),
            ("04 · \(activeStock.rawValue) Emulsion Records", "stocks.py · material.py",
             "Filtered light integrates against \(activeStock.rawValue)’s red-, green-, and blue-sensitive spectral curves. Under D55 with compensation, \(selected.rawValue) shifts the three records by R \(SheetTone.signed(sh[0])) EV, G \(SheetTone.signed(sh[1])) EV, and B \(SheetTone.signed(sh[2])) EV. Because it acts spectrally before the H&D curves, it behaves like physical glass rather than a post-hoc tint."),
            ("05 · Scatter, Development & Output", "optics.py · darkroom.py",
             "Only after filtration and layer exposure do spatial optics (halation, diffusion, grain) and \(activeStock.process) development run, followed by final viewing (\(activeStock.finish)). Strong filters like 85B or 80A naturally shift how each dye layer drives into its toe and shoulder.")
        ]
    }

    // MARK: - Tab 03: Data Table & Source

    private var tableTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("ALL SIX FILTERS · CLICK A ROW TO INSPECT")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .tracking(0.8).foregroundStyle(SheetTone.subtle)
                VStack(spacing: 0) {
                    HStack {
                        Text("Code").frame(width: 58, alignment: .leading)
                        Text("Name").frame(width: 118, alignment: .leading)
                        Text("Comp").frame(width: 56, alignment: .leading)
                        Text("Lum T").frame(width: 52, alignment: .trailing)
                        Text("Δ Mired").frame(width: 58, alignment: .trailing)
                        Text("Typical use").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
                    }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SheetTone.subtle)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(SheetTone.well)

                    ForEach(LensFilter.allCases, id: \.self) { lens in
                        let fs = FilterSpec.of(lens)
                        let on = lens == selected
                        Button { selected = lens } label: {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(lens.glass).frame(width: 8, height: 8)
                                        .overlay(Circle().strokeBorder(.black.opacity(0.4), lineWidth: 0.5))
                                    Text(lens.rawValue).fontWeight(.semibold)
                                }.frame(width: 58, alignment: .leading)
                                Text(lens.finish.name).frame(width: 118, alignment: .leading).lineLimit(1)
                                Text(lens.compensation).frame(width: 56, alignment: .leading)
                                Text(String(format: "%.1f%%", fs.lumT)).frame(width: 52, alignment: .trailing)
                                Text(SheetTone.signed(fs.miredD55, decimals: 1)).frame(width: 58, alignment: .trailing)
                                Text(fs.typicalUse).foregroundStyle(SheetTone.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12).lineLimit(1)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(on ? SheetTone.orange.opacity(0.14) : SheetTone.card)
                            .overlay(alignment: .top) { Rectangle().fill(SheetTone.softLine).frame(height: 0.6) }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(selected.rawValue) SPECTRAL READOUT (400–700 NM)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.8).foregroundStyle(SheetTone.subtle)
                    Spacer()
                    pillPair("20 nm", "10 nm", isSecond: Binding(get: { tableStep == 1 }, set: { tableStep = $0 ? 1 : 2 }))
                }
                VStack(spacing: 0) {
                    HStack {
                        Text("λ (nm)").frame(width: 54, alignment: .leading)
                        Text("Band").frame(width: 68, alignment: .leading)
                        Text("Density").frame(width: 64, alignment: .trailing)
                        Text("Raw T").frame(width: 64, alignment: .trailing)
                        Text("Comp T").frame(width: 68, alignment: .trailing)
                        Text("Transmission").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                    }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SheetTone.subtle)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(SheetTone.well)

                    ForEach(Array(stride(from: 0, through: 30, by: tableStep)), id: \.self) { i in
                        let nm = 400 + i * 10
                        let rt = spec.rawT(i)
                        HStack {
                            Text("\(nm)").fontWeight(.medium).frame(width: 54, alignment: .leading)
                            HStack(spacing: 5) {
                                Circle().fill(SheetTone.waveColor(nm)).frame(width: 6, height: 6)
                                Text(SheetTone.waveName(nm)).foregroundStyle(SheetTone.muted)
                            }.frame(width: 68, alignment: .leading)
                            Text(String(format: "%.3f", spec.rawD(i))).frame(width: 64, alignment: .trailing)
                            Text(String(format: "%.1f%%", rt)).frame(width: 64, alignment: .trailing)
                            Text(String(format: "%.1f%%", spec.compT(i))).foregroundStyle(SheetTone.muted).frame(width: 68, alignment: .trailing)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 2).fill(SheetTone.well)
                                    RoundedRectangle(cornerRadius: 2).fill(SheetTone.orange)
                                        .frame(width: geo.size.width * min(1, rt / 100))
                                }
                            }
                            .frame(height: 6).padding(.leading, 14)
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(SheetTone.card)
                        .overlay(alignment: .top) { Rectangle().fill(SheetTone.softLine).frame(height: 0.5) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.line, lineWidth: 0.7))
            }

            HStack(alignment: .top, spacing: 12) {
                infoBox("EQUATION & INTEGRATION",
                        equation: "T(λ) = 10^(−D(λ))\nTc(λ) = T(λ) · 2^(k/3)",
                        body: "Filtration multiplies incident reconstructed light before scatter, grain, and development. The exposure denominator preserves each stock’s unfiltered reference white (D55 for daylight stocks, 3200 K for CineStill 800T). Defined in filmcomputer/filters.py and spectra.py.")
                infoBox("PROVENANCE & UNCERTAINTY",
                        equation: nil,
                        body: "Approximate diffuse-density readings from Kodak WRATTEN 2 spectral transmittance brochures (81, 82, 85, and 80 series) with fixed exposure compensation from Kodak’s motion picture filter tables (pp. 33–34). 81C is sampled every 5 nm; the other five every 10 nm, interpolated onto the 5 nm mesh with nearest endpoints held for 380–395 nm and 705–780 nm. Line width limits precision, especially for 85B near 400 nm. Independent measurement remains open.")
            }
        }
    }

    private func infoBox(_ title: String, equation: String?, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(0.8).foregroundStyle(SheetTone.subtle)
            if let equation {
                Text(equation)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SheetTone.well, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(SheetTone.softLine, lineWidth: 0.6))
            }
            Text(body)
                .font(.system(size: 11.5))
                .foregroundStyle(SheetTone.muted)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SheetTone.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SheetTone.softLine, lineWidth: 0.75))
    }

    private var footer: some View {
        HStack {
            Text("FILM COMPUTER · PUB. OPT-01")
            Spacer()
            Text("REV 2026.12")
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(SheetTone.subtle)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(SheetTone.well.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(SheetTone.softLine).frame(height: 0.7) }
    }
}

// MARK: - Interactive Spectral Curve Canvas

private struct SpectralCurveCanvas: View {
    let spec: FilterSpec
    let showDensity: Bool
    let compensated: Bool
    let compareAll: Bool
    let overlayStock: ReferenceStock?
    @Binding var probeIndex: Int

    private func value(_ s: FilterSpec, _ i: Int) -> Double {
        showDensity ? (compensated ? s.compD(i) : s.rawD(i)) : (compensated ? s.compT(i) : s.rawT(i))
    }

    private func yBounds() -> (Double, Double) {
        let pool = compareAll ? LensFilter.allCases.map(FilterSpec.of) : [spec]
        if !showDensity {
            var peak = 100.0
            if compensated {
                for s in pool { for i in 0...30 { peak = max(peak, s.compT(i)) } }
            }
            let hi = peak <= 100 ? 100 : (peak <= 150 ? 150 : (peak <= 200 ? 200 : ceil(peak / 50) * 50))
            return (0, hi)
        } else {
            var peak = 0.4, lo = 0.0
            for s in pool {
                for i in 0...30 {
                    let v = compensated ? s.compD(i) : s.rawD(i)
                    peak = max(peak, v); lo = min(lo, v)
                }
            }
            let hi = peak <= 0.4 ? 0.5 : (peak <= 0.8 ? 1.0 : ceil(peak * 2) / 2)
            return (lo < 0 ? floor(lo * 5) / 5 : 0, hi)
        }
    }

    var body: some View {
        let (yMin, yMax) = yBounds()
        let padL: CGFloat = 44, padR: CGFloat = 10, padT: CGFloat = 10, padB: CGFloat = 22

        GeometryReader { geo in
            let pw = max(20, geo.size.width - padL - padR)
            let ph = max(20, geo.size.height - padT - padB)
            let xOf: (Int) -> CGFloat = { i in padL + CGFloat(i) / 30.0 * pw }
            let yOf: (Double) -> CGFloat = { v in padT + CGFloat((yMax - v) / max(0.0001, yMax - yMin)) * ph }

            Canvas { ctx, _ in
                // Horizontal gridlines & labels
                for t in 0...4 {
                    let v = yMin + (yMax - yMin) * Double(t) / 4.0
                    let y = yOf(v)
                    var line = Path()
                    line.move(to: CGPoint(x: padL, y: y))
                    line.addLine(to: CGPoint(x: padL + pw, y: y))
                    ctx.stroke(line, with: .color(.white.opacity(t == 0 ? 0.22 : 0.08)), lineWidth: 0.8)

                    let label = showDensity ? String(format: "%.1f", v) : "\(Int(v.rounded()))%"
                    ctx.draw(Text(label).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SheetTone.muted),
                             at: CGPoint(x: padL - 6, y: y), anchor: .trailing)
                }

                // Unity reference line when compensated
                if compensated {
                    let refV = showDensity ? 0.0 : 100.0
                    if refV > yMin && refV < yMax {
                        let ry = yOf(refV)
                        var r = Path()
                        r.move(to: CGPoint(x: padL, y: ry))
                        r.addLine(to: CGPoint(x: padL + pw, y: ry))
                        ctx.stroke(r, with: .color(.white.opacity(0.32)), style: StrokeStyle(lineWidth: 0.9, dash: [4, 4]))
                    }
                }

                // Vertical wavelength ticks
                for nm in stride(from: 400, through: 700, by: 50) {
                    let i = (nm - 400) / 10
                    let x = xOf(i)
                    var vline = Path()
                    vline.move(to: CGPoint(x: x, y: padT))
                    vline.addLine(to: CGPoint(x: x, y: padT + ph))
                    ctx.stroke(vline, with: .color(.white.opacity(0.06)), lineWidth: 0.8)
                    ctx.draw(Text("\(nm)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SheetTone.muted),
                             at: CGPoint(x: x, y: padT + ph + 11))
                }

                // Stock sensitivity overlay
                if let stock = overlayStock {
                    for c in 0..<3 {
                        let row = stock.sensitivity[c]
                        var p = Path()
                        for i in 0...30 {
                            let pt = CGPoint(x: xOf(i), y: padT + ph - CGFloat(row[i]) * ph * 0.72)
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        ctx.stroke(p, with: .color(SheetTone.records[c].opacity(0.45)),
                                   style: StrokeStyle(lineWidth: 1.3, dash: [3, 3]))
                        p.addLine(to: CGPoint(x: xOf(30), y: padT + ph))
                        p.addLine(to: CGPoint(x: xOf(0), y: padT + ph))
                        p.closeSubpath()
                        ctx.fill(p, with: .color(SheetTone.records[c].opacity(0.08)))
                    }
                }

                // Ghost comparison curves
                if compareAll {
                    for lens in LensFilter.allCases where lens != spec.lens {
                        let gs = FilterSpec.of(lens)
                        var gp = Path()
                        for i in 0...30 {
                            let pt = CGPoint(x: xOf(i), y: yOf(value(gs, i)))
                            if i == 0 { gp.move(to: pt) } else { gp.addLine(to: pt) }
                        }
                        ctx.stroke(gp, with: .color(.white.opacity(0.24)), lineWidth: 1.2)
                    }
                }

                // Active curve fill & stroke
                var curve = Path()
                for i in 0...30 {
                    let pt = CGPoint(x: xOf(i), y: yOf(value(spec, i)))
                    if i == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
                }
                var area = curve
                area.addLine(to: CGPoint(x: xOf(30), y: padT + ph))
                area.addLine(to: CGPoint(x: xOf(0), y: padT + ph))
                area.closeSubpath()
                ctx.fill(area, with: .linearGradient(
                    Gradient(colors: [SheetTone.orange.opacity(0.24), SheetTone.orange.opacity(0.01)]),
                    startPoint: CGPoint(x: 0, y: padT),
                    endPoint: CGPoint(x: 0, y: padT + ph)
                ))
                ctx.stroke(curve, with: .color(SheetTone.orange), style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))

                // Probe hairline & dot
                let px = xOf(probeIndex)
                let py = yOf(value(spec, probeIndex))
                var probe = Path()
                probe.move(to: CGPoint(x: px, y: padT))
                probe.addLine(to: CGPoint(x: px, y: padT + ph))
                ctx.stroke(probe, with: .color(.white.opacity(0.32)), lineWidth: 1)

                let dot = Path(ellipseIn: CGRect(x: px - 4.5, y: py - 4.5, width: 9, height: 9))
                ctx.fill(dot, with: .color(SheetTone.orange))
                ctx.stroke(dot, with: .color(SheetTone.surface), lineWidth: 1.8)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let t = max(0, min(1, (drag.location.x - padL) / pw))
                        probeIndex = Int((t * 30).rounded())
                    }
            )
            #if os(macOS)
            .onContinuousHover { phase in
                if case .active(let loc) = phase {
                    let t = max(0, min(1, (loc.x - padL) / pw))
                    probeIndex = Int((t * 30).rounded())
                }
            }
            #endif
        }
    }
}

// Mini Film Computer film-frame emblem echoing native/Icon.svg.
private struct FilmComputerMark: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let rect = CGRect(x: 0.5, y: 0.5, width: s - 1, height: s - 1)
            let outer = Path(roundedRect: rect, cornerRadius: s * 0.2)
            ctx.fill(outer, with: .color(Color(.sRGB, white: 0.12)))
            ctx.stroke(outer, with: .color(.white.opacity(0.24)), lineWidth: 0.75)

            let holeW = s * 0.10, holeH = s * 0.065
            for xFrac in [0.16, 0.34, 0.52, 0.70] {
                for yFrac in [0.19, 0.745] {
                    let hr = CGRect(x: s * xFrac, y: s * yFrac, width: holeW, height: holeH)
                    ctx.fill(Path(roundedRect: hr, cornerRadius: 0.6), with: .color(.white.opacity(0.45)))
                }
            }
            let frame = CGRect(x: s * 0.20, y: s * 0.34, width: s * 0.60, height: s * 0.32)
            ctx.fill(Path(roundedRect: frame, cornerRadius: 1.5), with: .color(Color(.sRGB, red: 0.89, green: 0.88, blue: 0.85)))
            var wedge = Path()
            wedge.move(to: CGPoint(x: frame.minX, y: frame.minY))
            wedge.addLine(to: CGPoint(x: frame.minX + frame.width * 0.60, y: frame.minY))
            wedge.addLine(to: CGPoint(x: frame.minX + frame.width * 0.33, y: frame.maxY))
            wedge.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            wedge.closeSubpath()
            ctx.fill(wedge, with: .color(SheetTone.orange))
        }
        .accessibilityHidden(true)
    }
}
