import SwiftUI

#if FIELD
private let sheetAccent = Field.orange
private let sheetGround = Field.glass
private let sheetSilver = Field.silver
private let sheetRule = Color.white.opacity(0.24)
#else
private let sheetAccent = FilmIdentity.signal
private let sheetGround = FilmIdentity.surround
private let sheetSilver = FilmIdentity.silver
private let sheetRule = FilmIdentity.rule
#endif

// Mirrors StockFigures.swift colors and spectrum stops so Field (-D FIELD),
// which omits StockFigures.swift, shares the exact same visual language.
private enum OpticalInk {
    static let recordNames = ["Red", "Green", "Blue"]
    static let dyeNames = ["Cyan", "Magenta", "Yellow"]
    static let records = [
        Color(red: 1, green: 0.39, blue: 0.37),
        Color(red: 0.33, green: 0.85, blue: 0.56),
        Color(red: 0.34, green: 0.63, blue: 1)
    ]
    static let dyes = [
        Color(red: 0.23, green: 0.82, blue: 0.97),
        Color(red: 1, green: 0.37, blue: 0.65),
        Color(red: 1, green: 0.81, blue: 0.27)
    ]
    static let transmission = Color(red: 1, green: 0.79, blue: 0.54)
    static let grid = Color.white.opacity(0.12)
    static let spectrum = Gradient(stops: [
        .init(color: .purple, location: 0), .init(color: .indigo, location: 0.12),
        .init(color: .blue, location: 0.21), .init(color: .cyan, location: 0.30),
        .init(color: .green, location: 0.40), .init(color: .yellow, location: 0.49),
        .init(color: .orange, location: 0.56), .init(color: .red, location: 0.66),
        .init(color: .red.opacity(0.4), location: 1)
    ])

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
        String(format: "%+.\(decimals)f", v).replacingOccurrences(of: "-", with: "−")
    }
}

private enum ReferenceStock: String, CaseIterable, Identifiable {
    case ektachrome100 = "Ektachrome 100"
    case kodachrome64 = "Kodachrome 64"
    case t64 = "Fujichrome T64"
    case fp100c = "FP-100C"
    case portra400 = "Portra 400"
    case cinestill800t = "CineStill 800T"
    var id: String { rawValue }

    var negative: Bool { self == .portra400 || self == .cinestill800t }
    var process: String {
        switch self {
        case .ektachrome100, .t64: return "E-6"
        case .kodachrome64: return "K-14"
        case .fp100c: return "Instant"
        case .portra400, .cinestill800t: return "C-41"
        }
    }
    var finish: String {
        switch self {
        case .ektachrome100, .kodachrome64, .t64: return "D50 lightbox"
        case .fp100c: return "Instant peel-apart print"
        case .portra400, .cinestill800t: return "Endura / Crystal Archive"
        }
    }
    var referenceWhite: String {
        (self == .cinestill800t || self == .t64) ? "3200 K" : "D55"
    }

    static func from(stockID: String?) -> ReferenceStock {
        guard let id = stockID?.lowercased() else { return .ektachrome100 }
        if id == "t64" { return .t64 }
        if id.contains("kodachrome") { return .kodachrome64 }
        if id == "fp100c" || id == "instant" { return .fp100c }
        let tungstenNegIDs: Set<String> = [
            "cinestill800t", "vision3_200t", "vision3_500t",
            "eterna500", "eterna_vivid500", "exr_100t", "eastman_5247"
        ]
        if tungstenNegIDs.contains(id) || id.contains("cinestill") { return .cinestill800t }
        let positiveIDs: Set<String> = [
            "ektachrome100", "provia100f", "velvia100", "velvia50",
            "astia100f", "provia400x", "e100vs",
            "reversal", "original", "neutral"
        ]
        if positiveIDs.contains(id) { return .ektachrome100 }
        return .portra400
    }

    // Normalized 400..700 nm (10 nm step) R, G, B spectral sensitivities from filmcomputer/catalog.py.
    var sensitivity: [[Double]] {
        switch self {
        case .ektachrome100:
            return [
                [0,0,0,0,0,0,0,0,0,0,0,0,0,0.001,0.001,0.002,0.003,0.005,0.019,0.093,0.19,0.256,0.362,0.515,0.763,1,0.28,0.027,0.006,0.002,0],
                [0,0,0,0,0,0.001,0.002,0.004,0.014,0.043,0.097,0.148,0.201,0.295,0.409,0.514,0.492,0.508,0.345,0.039,0.008,0.001,0,0,0,0,0,0,0,0,0],
                [0.151,0.395,0.562,0.663,0.438,0.459,0.504,0.286,0.062,0.027,0.016,0.008,0.004,0.002,0.001,0.001,0.001,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
            ]
        case .kodachrome64:
            return [
                [0,0,0,0,0,0,0.001,0.001,0.001,0.002,0.002,0.003,0.004,0.005,0.006,0.008,0.012,0.023,0.051,0.129,0.203,0.262,0.339,0.565,0.818,1,0.61,0.214,0.034,0.008,0.003],
                [0.002,0.002,0.003,0.005,0.008,0.011,0.014,0.018,0.034,0.059,0.099,0.17,0.266,0.383,0.572,0.756,0.698,0.468,0.168,0.027,0.005,0.002,0.001,0,0,0,0,0,0,0,0],
                [0.283,0.435,0.712,0.702,0.587,0.455,0.356,0.274,0.173,0.085,0.035,0.013,0.005,0.002,0.001,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
            ]
        case .t64:
            return [
                [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.001,0.005,0.015,0.027,0.045,0.057,0.075,0.102,0.137,0.163,0.082,0.018,0.005,0.001,0,0],
                [0,0,0,0,0,0,0,0.001,0.006,0.017,0.035,0.056,0.101,0.178,0.285,0.281,0.206,0.175,0.091,0.015,0.004,0.001,0,0,0,0,0,0,0,0,0],
                [0.185,0.553,0.759,0.859,1,0.883,0.817,0.56,0.231,0.102,0.056,0.027,0.007,0.002,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
            ]
        case .fp100c:
            return [
                [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0.001,0.005,0.031,0.07,0.089,0.128,0.188,0.298,0.423,0.672,0.913,0.863,0.205,0.033,0.005,0.001,0],
                [0,0,0,0,0,0,0,0,0.003,0.019,0.063,0.094,0.148,0.227,0.444,0.82,0.921,0.614,0.136,0.026,0.004,0.001,0,0,0,0,0,0,0,0,0],
                [0.602,0.676,0.553,0.51,0.49,0.505,0.659,1,0.773,0.362,0.103,0.027,0.004,0.001,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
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

// Optical specification derived from filmcomputer/filters.py and spectra.py.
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

    var gain: Double { pow(2.0, Double(thirds) / 3.0) }
    var compColor: Color {
        Color(.sRGB, red: Double(compHex >> 16) / 255, green: Double((compHex >> 8) & 255) / 255, blue: Double(compHex & 255) / 255)
    }

    func rawT(_ i: Int) -> Double { pow(10.0, -density10nm[i]) * 100.0 }
    func compT(_ i: Int) -> Double { rawT(i) * gain }
    func rawD(_ i: Int) -> Double { density10nm[i] }
    func compD(_ i: Int) -> Double { density10nm[i] - (Double(thirds) / 3.0) * log10(2.0) }
    func evShifts(for stock: ReferenceStock) -> [Double] { shifts[stock] ?? [0, 0, 0] }

    static func of(_ lens: LensFilter) -> FilterSpec {
        switch lens {
        case .warmLight:
            return FilterSpec(
                lens: lens, series: "81 series · Light balancing",
                thirds: 1, factor: 1.26, lumT: 82.1, lumStops: 0.28, miredD55: 15.3, cct5500: 5045,
                slot: 2, traceStep: "10 nm trace", compHex: 0xFFFFF7,
                summary: "Gently trims short-wave blue to take the cold edge off overcast daylight, flash or cool-leaning reversal stocks.",
                typicalUse: "Mild shade, flash warmth",
                curveNote: "81A has the shallowest slope of the warming series. After the fixed +⅓ stop compensation, green stays near unity while red gains slightly (+0.13 EV) and blue dips (−0.14 EV).",
                density10nm: [0.186,0.183,0.171,0.154,0.138,0.126,0.119,0.113,0.109,0.106,0.105,0.102,0.100,0.095,0.089,0.085,0.083,0.082,0.082,0.081,0.077,0.072,0.065,0.060,0.058,0.057,0.057,0.055,0.054,0.053,0.050],
                shifts: [
                    .ektachrome100: [0.129, 0.041, -0.136], .kodachrome64: [0.129, 0.037, -0.144],
                    .t64: [0.117, 0.039, -0.121], .fp100c: [0.124, 0.046, -0.110],
                    .portra400: [0.115, 0.015, -0.147], .cinestill800t: [0.122, 0.033, -0.141]
                ]
            )
        case .warmMed:
            return FilterSpec(
                lens: lens, series: "81 series · Light balancing",
                thirds: 1, factor: 1.26, lumT: 76.6, lumStops: 0.38, miredD55: 23.3, cct5500: 4875,
                slot: 7, traceStep: "10 nm trace", compHex: 0xFFF9EA,
                summary: "Classic everyday warming glass sitting right between 81A and 81C. Cleans up cool open shade and overcast skies while keeping skin tones natural.",
                typicalUse: "All-around shade, portraits",
                curveNote: "81B sits at the Beer–Lambert midpoint (+27 mired nominal) between 81A and 81C. Its 0.38 EV luminous loss matches Kodak’s +⅓ stop compensation within 0.05 EV while pulling blue back −0.33 EV.",
                density10nm: [0.265,0.262,0.244,0.221,0.194,0.175,0.162,0.155,0.150,0.146,0.144,0.142,0.139,0.133,0.121,0.116,0.113,0.112,0.111,0.108,0.100,0.089,0.080,0.074,0.070,0.068,0.067,0.064,0.061,0.059,0.056],
                shifts: [
                    .ektachrome100: [0.084, -0.067, -0.325], .kodachrome64: [0.084, -0.073, -0.337],
                    .t64: [0.063, -0.071, -0.301], .fp100c: [0.076, -0.060, -0.284],
                    .portra400: [0.062, -0.104, -0.340], .cinestill800t: [0.073, -0.078, -0.332]
                ]
            )
        case .warm:
            return FilterSpec(
                lens: lens, series: "81 series · Light balancing",
                thirds: 1, factor: 1.26, lumT: 72.1, lumStops: 0.47, miredD55: 31.9, cct5500: 4634,
                slot: 1, traceStep: "5 nm trace", compHex: 0xFFF2DF,
                summary: "Field warming glass for slide film in open shade or high-altitude daylight. Pulls back blue roughly half a stop without pushing neutrals orange.",
                typicalUse: "Open shade, Ektachrome",
                curveNote: "81C loses 0.47 EV of raw luminous transmittance under D55, while Kodak’s fixed table adds +⅓ EV (0.33). That slight extra density remains faithfully in the render.",
                density10nm: [0.336,0.3321,0.3099,0.2801,0.2429,0.2181,0.201,0.192,0.187,0.182,0.178,0.1769,0.174,0.1669,0.149,0.1429,0.14,0.1379,0.1371,0.131,0.121,0.1049,0.093,0.0859,0.0809,0.078,0.0751,0.0719,0.068,0.065,0.061],
                shifts: [
                    .ektachrome100: [0.044, -0.163, -0.491], .kodachrome64: [0.044, -0.170, -0.507],
                    .t64: [0.016, -0.167, -0.460], .fp100c: [0.033, -0.153, -0.438],
                    .portra400: [0.015, -0.209, -0.510], .cinestill800t: [0.030, -0.176, -0.499]
                ]
            )
        case .amber:
            return FilterSpec(
                lens: lens, series: "85 series · Color conversion",
                thirds: 2, factor: 1.59, lumT: 55.5, lumStops: 0.85, miredD55: 172.2, cct5500: 2779,
                slot: 3, traceStep: "10 nm trace", compHex: 0xFFDD9A,
                summary: "Strong amber conversion glass used to expose tungsten-balanced stocks like CineStill 800T in daylight without a heavy blue cast.",
                typicalUse: "800T in daylight, amber cast",
                curveNote: "85B rises steeply below 450 nm, absorbing over 98% of violet light at 400 nm (D = 1.76). Switching to Density (D) makes that short-wave wall easier to read.",
                density10nm: [1.76,1.04,0.82,0.73,0.68,0.65,0.61,0.56,0.51,0.47,0.42,0.39,0.39,0.39,0.38,0.36,0.33,0.27,0.18,0.12,0.08,0.06,0.05,0.045,0.043,0.042,0.042,0.042,0.042,0.042,0.042],
                shifts: [
                    .ektachrome100: [0.499, -0.410, -1.662], .kodachrome64: [0.488, -0.483, -1.708],
                    .t64: [0.453, -0.464, -1.567], .fp100c: [0.473, -0.437, -1.512],
                    .portra400: [0.442, -0.594, -1.794], .cinestill800t: [0.464, -0.475, -1.723]
                ]
            )
        case .coolLight:
            return FilterSpec(
                lens: lens, series: "82 series · Light balancing",
                thirds: 1, factor: 1.26, lumT: 72.5, lumStops: 0.46, miredD55: -18.1, cct5500: 6142,
                slot: 4, traceStep: "10 nm trace", compHex: 0xEEF6FF,
                summary: "Pale blue glass that restrains warm early-morning or late-afternoon light while preserving natural skin warmth.",
                typicalUse: "Warm golden hour, tungsten",
                curveNote: "82A slopes downward toward red, passing ~82% at 450 nm and ~65% at 650 nm. With +⅓ stop compensation, blue stays nearly unchanged while red pulls back.",
                density10nm: [0.096,0.092,0.088,0.085,0.084,0.087,0.091,0.096,0.102,0.108,0.115,0.122,0.129,0.135,0.137,0.139,0.143,0.146,0.146,0.144,0.145,0.151,0.161,0.172,0.181,0.187,0.19,0.19,0.191,0.192,0.19],
                shifts: [
                    .ektachrome100: [-0.246, -0.125, 0.035], .kodachrome64: [-0.248, -0.120, 0.033],
                    .t64: [-0.219, -0.123, 0.034], .fp100c: [-0.236, -0.130, 0.020],
                    .portra400: [-0.221, -0.098, 0.031], .cinestill800t: [-0.233, -0.115, 0.026]
                ]
            )
        case .cool:
            return FilterSpec(
                lens: lens, series: "82 series · Light balancing",
                thirds: 2, factor: 1.59, lumT: 62.9, lumStops: 0.67, miredD55: -34.1, cct5500: 6859,
                slot: 5, traceStep: "10 nm trace", compHex: 0xEFFFFF,
                summary: "Stronger cooling glass at roughly twice the mired shift of 82A. Useful for neutralizing household lamps or pushing daylight crisp and cool.",
                typicalUse: "Warm interiors, cool daylight",
                curveNote: "82B’s raw luminous loss (0.67 EV) matches its fixed +⅔ stop compensation closely. Switch to Compensated to see the curve pivot around 540 nm.",
                density10nm: [0.115,0.108,0.102,0.099,0.099,0.104,0.113,0.124,0.136,0.15,0.163,0.175,0.187,0.19,0.193,0.2,0.201,0.199,0.202,0.213,0.23,0.245,0.259,0.267,0.269,0.27,0.272,0.273,0.272,0.27,0.265],
                shifts: [
                    .ektachrome100: [-0.203, 0.022, 0.306], .kodachrome64: [-0.201, 0.028, 0.302],
                    .t64: [-0.174, 0.023, 0.301], .fp100c: [-0.190, 0.014, 0.275],
                    .portra400: [-0.170, 0.064, 0.299], .cinestill800t: [-0.184, 0.035, 0.289]
                ]
            )
        case .blue:
            return FilterSpec(
                lens: lens, series: "80 series · Color conversion",
                thirds: 6, factor: 4.00, lumT: 30.4, lumStops: 1.72, miredD55: -154.7, cct5500: 61006,
                slot: 6, traceStep: "10 nm trace", compHex: 0xC7FFFF,
                summary: "Deep blue conversion glass designed to shoot daylight-balanced film under 3200 K tungsten lighting. Absorbs over two-thirds of visible light.",
                typicalUse: "Daylight film under 3200 K",
                curveNote: "80A transmits ~72% at 450 nm and ~18% at 650 nm—a two-stop spread. Under +2 stops compensation (4×), the blue layer climbs to +1.48 EV relative to unfiltered D55 white.",
                density10nm: [0.19,0.16,0.14,0.13,0.13,0.145,0.17,0.2,0.235,0.27,0.32,0.37,0.415,0.46,0.5,0.54,0.57,0.59,0.61,0.64,0.66,0.68,0.7,0.72,0.735,0.735,0.72,0.715,0.725,0.75,0.745],
                shifts: [
                    .ektachrome100: [-0.372, 0.303, 1.476], .kodachrome64: [-0.355, 0.355, 1.464],
                    .t64: [-0.316, 0.324, 1.465], .fp100c: [-0.347, 0.247, 1.389],
                    .portra400: [-0.288, 0.564, 1.452], .cinestill800t: [-0.307, 0.399, 1.426]
                ]
            )
        }
    }
}

struct FilterDataSheet: View {
    @Binding var mounted: LensFilter?
    @Environment(\.dismiss) private var dismiss

    @ViewState private var selected: LensFilter
    @ViewState private var view = 0
    @ViewState private var showDensity = false
    @ViewState private var compensated = false
    @ViewState private var compareAll = false
    @ViewState private var overlayStock: ReferenceStock?
    @ViewState private var activeStock: ReferenceStock
    @ViewState private var probeIndex = 5 // 450 nm
    @ViewState private var kelvin = 5500.0
    @ViewState private var expanded = true
    @ViewState private var yaw = 0.44
    @ViewState private var tilt = 0.34
    @ViewState private var stage = 1 // Optical glass selected by default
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
        GeometryReader { geo in
            let narrow = geo.size.width < 600
            VStack(spacing: 0) {
                header(narrow: narrow)
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        selectorStrip
                        summaryBand(narrow: narrow)
                        switch view {
                        case 0: curveSection(narrow: narrow)
                        case 1: pathSection(narrow: narrow)
                        default: dataSection(narrow: narrow)
                        }
                        Hairline()
                        HStack {
                            Text("FC-OPT-\(selected.rawValue)  ·  \(spec.series)")
                            Spacer()
                            Text("Modeled · Wratten 2 reference")
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(sheetSilver)
                    }
                    .padding(narrow ? 16 : 22)
                }
            }
        }
        .background(sheetGround)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(sheetAccent)
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 620, idealWidth: 720, minHeight: 560, idealHeight: 700)
        #else
        .presentationDragIndicator(.visible)
        .presentationBackground(sheetGround)
        #endif
    }

    // MARK: - Header (matches StockLab.swift)

    private var headerTabs: some View {
        HStack(spacing: 18) {
            ForEach(0..<3, id: \.self) { i in
                Button { view = i } label: {
                    Text(["Curve", "Optical path", "Data"][i])
                        .foregroundStyle(view == i ? .white : sheetSilver)
                        .fontWeight(view == i ? .semibold : .regular)
                        .frame(height: 44).contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if view == i { NavigationRule() }
                        }
                }.accessibilityAddTraits(view == i ? .isSelected : [])
            }
        }
    }

    private func header(narrow: Bool) -> some View {
        let isMounted = mounted == selected
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { dismiss() } label: {
                    Label("Done", systemImage: "chevron.left")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .keyboardShortcut(.cancelAction)

                Text("Spectral filters")
                    .font(.system(size: narrow ? 16 : 17, weight: .semibold))
                    .lineLimit(1)

                Spacer(minLength: 8)

                if !narrow {
                    headerTabs
                    Spacer(minLength: 8)
                }

                Button {
                    mounted = isMounted ? nil : selected
                } label: {
                    if isMounted {
                        Text("Remove")
                            .fontWeight(.medium)
                            .foregroundStyle(sheetAccent)
                            .padding(.horizontal, 10).frame(minHeight: 34)
                    } else {
                        Text("Mount")
                            .fontWeight(.semibold)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14).frame(minHeight: 32)
                            .background(sheetAccent, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .frame(minHeight: 44).contentShape(Rectangle())
                .help(isMounted ? "Remove filter from lens" : "Mount \(selected.rawValue) on lens")
            }
            .padding(.horizontal, narrow ? 16 : 22)
            .frame(height: 54)
            if narrow {
                headerTabs.frame(maxWidth: .infinity).padding(.horizontal, 16)
            }
        }
        .font(.system(size: 14))
    }

    // MARK: - Flat Filter Selector & Spec Strip (matches PanelOption & StockLab Data sheet)

    private var selectorStrip: some View {
        HStack(spacing: 6) {
            ForEach(LensFilter.allCases, id: \.self) { lens in
                let on = lens == selected
                let isMounted = mounted == lens
                Button { selected = lens } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            FilterRing(lens: lens, seated: false, lifting: on)
                                .frame(width: 34, height: 34)
                                .rotationEffect(.degrees(on ? 0 : -24))
                            if isMounted {
                                Capsule(style: .continuous)
                                    .fill(sheetAccent)
                                    .frame(width: 2.4, height: 5)
                                    .shadow(color: sheetAccent.opacity(0.75), radius: 2.5)
                                    .offset(y: -14.2)
                            }
                        }
                        Text(lens.rawValue)
                            .font(.system(size: 11, weight: on ? .semibold : .medium, design: .monospaced))
                            .foregroundStyle(on ? .white : sheetSilver)
                        Text(lens.compensation)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(isMounted ? sheetAccent : sheetSilver.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        (on ? FilmIdentity.elevated : FilmIdentity.surface),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(on ? Color.white.opacity(0.85) : sheetRule, lineWidth: on ? 1.1 : 0.7)
                    )
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func summaryBand(narrow: Bool) -> some View {
        let cctText = spec.cct5500 > 20000 ? "5500 → >20,000 K" : "5500 → \(spec.cct5500) K"
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                FilterRing(lens: selected, seated: false, lifting: true)
                    .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(selected.rawValue)
                            .font(.system(size: 36, weight: .light).monospacedDigit())
                            .tracking(-1.4)
                        Text(selected.finish.name)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    Text(spec.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(sheetSilver)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }

            if narrow {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                    metricColumn("COMPENSATION", selected.compensation, String(format: "%.2f× · applied once", spec.factor))
                    metricColumn("LUMINOUS T", String(format: "%.1f%%", spec.lumT), String(format: "%.2f EV raw loss", spec.lumStops))
                    metricColumn("SHIFT (D55)", "\(OpticalInk.signed(spec.miredD55, decimals: 1)) MK⁻¹", cctText)
                    metricColumn("REFERENCE", "Wratten 2", "\(spec.traceStep) · slot \(spec.slot)")
                }
                .padding(12)
                .background(FilmIdentity.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(sheetRule, lineWidth: 0.8))
            } else {
                HStack(alignment: .top, spacing: 18) {
                    metricColumn("COMPENSATION", selected.compensation, String(format: "%.2f× · applied once", spec.factor))
                    metricColumn("LUMINOUS T", String(format: "%.1f%%", spec.lumT), String(format: "%.2f EV raw loss", spec.lumStops))
                    metricColumn("SHIFT (D55)", "\(OpticalInk.signed(spec.miredD55, decimals: 1)) MK⁻¹", cctText)
                    metricColumn("REFERENCE", "Wratten 2", "\(spec.traceStep) · slot \(spec.slot)")
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(FilmIdentity.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(sheetRule, lineWidth: 0.8))
            }
        }
    }

    private func metricColumn(_ caption: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(caption)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(sheetSilver)
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.85)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(sheetSilver)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Curve Tab (matches StockLab + StockPlot)

    private func curveSection(narrow: Bool) -> some View {
        let nm = 400 + probeIndex * 10
        let target = overlayStock ?? activeStock
        let overlayMenu = Menu {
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
            HStack(spacing: 5) {
                Text(overlayStock?.rawValue ?? "No overlay")
                    .foregroundStyle(overlayStock == nil ? sheetSilver : .white)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10))
                    .foregroundStyle(sheetSilver)
            }
            .font(.system(size: 13))
            #if os(iOS)
            .frame(minHeight: 40).contentShape(Rectangle())
            #endif
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        #endif
        .fixedSize()

        return VStack(alignment: .leading, spacing: 14) {
            Hairline()

            if narrow {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        inlineChoice("Transmittance", active: !showDensity) { showDensity = false }
                        inlineChoice("Density (D)", active: showDensity) { showDensity = true }
                        Spacer()
                        overlayMenu
                    }
                    HStack(spacing: 14) {
                        inlineChoice("Raw", active: !compensated) { compensated = false }
                        inlineChoice("Compensated", active: compensated) { compensated = true }
                        Hairline(vertical: true).frame(height: 14)
                        inlineChoice("All 7", active: compareAll) { compareAll.toggle() }
                    }
                }
            } else {
                HStack(spacing: 16) {
                    inlineChoice("Transmittance", active: !showDensity) { showDensity = false }
                    inlineChoice("Density (D)", active: showDensity) { showDensity = true }
                    Hairline(vertical: true).frame(height: 14)
                    inlineChoice("Raw", active: !compensated) { compensated = false }
                    inlineChoice("Compensated", active: compensated) { compensated = true }
                    Hairline(vertical: true).frame(height: 14)
                    inlineChoice("All 7", active: compareAll) { compareAll.toggle() }
                    Spacer()
                    overlayMenu
                }
            }

            HStack {
                Text(showDensity ? "Diffuse density (D) · nm" : "Spectral transmittance (%) · nm")
                    .fontWeight(.medium)
                Spacer()
                Text(String(format: "%d nm · %@ · %.1f%% · %.3f D",
                            nm, OpticalInk.waveName(nm), spec.rawT(probeIndex), spec.rawD(probeIndex)))
                    .foregroundStyle(sheetSilver)
                    .monospacedDigit()
            }
            .font(.system(size: 13))

            FilterPlot(
                spec: spec,
                showDensity: showDensity,
                compensated: compensated,
                compareAll: compareAll,
                overlayStock: overlayStock,
                probeIndex: $probeIndex
            )
            .frame(height: 236)

            HStack {
                Text("Compensated at \(nm) nm: \(spec.compT(probeIndex), specifier: "%.1f")%")
                Spacer()
                Text(overlayStock == nil ? "Drag across the curve to inspect" : "Dashed curves show \(target.rawValue) sensitivity")
            }
            .font(.system(size: 12))
            .foregroundStyle(sheetSilver)
            .monospacedDigit()

            Hairline()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Layer exposure shift · D55, compensated").fontWeight(.medium)
                    Spacer()
                    Text(target.rawValue).foregroundStyle(sheetSilver)
                }
                .font(.system(size: 13))

                ShiftPlot(shifts: spec.evShifts(for: target))
                    .frame(height: 112)
            }

            Hairline()

            Text(spec.curveNote)
                .font(.system(size: 13))
                .foregroundStyle(sheetSilver)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inlineChoice(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? .white : sheetSilver)
                #if os(iOS)
                .frame(minHeight: 40)
                #else
                .frame(minHeight: 28)
                #endif
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(active ? sheetAccent : Color.clear)
                        .frame(height: 2)
                }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Optical Path Tab (matches FilmStack in StockFigures.swift)

    private func pathSection(narrow: Bool) -> some View {
        let inMired = 1_000_000.0 / kelvin
        let outMired = inMired + spec.miredD55
        let outK = outMired > 18 ? (1_000_000.0 / outMired) : 99_999
        let inColor = OpticalInk.kelvinColor(kelvin)
        let outColor = outK > 20_000 ? Color(.sRGB, red: 0.57, green: 0.73, blue: 1.0) : OpticalInk.kelvinColor(outK)
        let info = stageExplanation(for: stage)
        let kelvinGrad = Gradient(colors: [
            OpticalInk.kelvinColor(2800),
            OpticalInk.kelvinColor(4000),
            OpticalInk.kelvinColor(5500),
            OpticalInk.kelvinColor(7000),
            OpticalInk.kelvinColor(8000)
        ])

        let kelvinControl = VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Scene light").font(.system(size: 13, weight: .medium))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(inColor).frame(width: 8, height: 8)
                    Text("\(Int(kelvin)) K → \(outK > 20_000 ? ">20,000 K" : "\(Int(outK.rounded())) K")")
                    Circle().fill(outColor).frame(width: 8, height: 8)
                }
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(sheetSilver)
            }
            CalibratedScale(
                value: kelvin,
                range: 2800...8000,
                defaultValue: 5500,
                step: 100,
                majorCount: 4,
                minorPerMajor: 5,
                gradient: kelvinGrad,
                height: 34,
                onPreview: { kelvin = $0 },
                onCommit: {}
            )
            .accessibilityLabel("Scene color temperature in Kelvin")
        }

        let stockPicker = HStack(spacing: 14) {
            ForEach(ReferenceStock.allCases) { s in
                inlineChoice(s.rawValue, active: activeStock == s) {
                    activeStock = s
                    if overlayStock != nil { overlayStock = s }
                }
            }
        }

        return VStack(alignment: .leading, spacing: 14) {
            Hairline()

            FilterStackView(
                spec: spec,
                stock: activeStock,
                kelvin: kelvin,
                incidentColor: inColor,
                filteredColor: outColor,
                stage: $stage,
                yaw: $yaw,
                tilt: $tilt,
                expanded: $expanded
            )
            .frame(height: 310)

            Hairline()

            if narrow {
                VStack(alignment: .leading, spacing: 10) {
                    kelvinControl
                    stockPicker
                }
            } else {
                HStack(spacing: 18) {
                    kelvinControl.frame(maxWidth: .infinity)
                    stockPicker
                }
            }

            Hairline()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(info.title).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(info.stageLabel)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(sheetSilver)
                }
                Text(info.body)
                    .font(.system(size: 13))
                    .foregroundStyle(sheetSilver)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stageExplanation(for index: Int) -> (title: String, stageLabel: String, body: String) {
        let sh = spec.evShifts(for: activeStock)
        switch index {
        case 0:
            return ("Incident light · Metering", "Stage 1 of 6",
                    "Incoming RGB pixels are reconstructed onto an 81-band spectrum (380–780 nm at 5 nm) under the smooth D55 prior. Lab Tech meters the unfiltered stock here before the glass is applied so the filter’s intentional warmth or cooling is preserved.")
        case 1:
            return ("\(selected.rawValue) optical glass · \(selected.compensation)", "Stage 2 of 6",
                    String(format: "Each 5 nm band is multiplied by T(λ) = 10^(−D(λ)) (%.1f%% D55 luminous transmittance, %.2f EV raw loss), then multiplied once by %.2f× (2^(%d/3)). The exposure denominator keeps %@’s unfiltered %@ reference white (D55 for daylight stocks, 3200 K for CineStill 800T).",
                           spec.lumT, spec.lumStops, spec.factor, spec.thirds, activeStock.rawValue, activeStock.referenceWhite))
        case 2:
            return ("Blue-sensitive record · Yellow dye", "Stage 3 of 6",
                    "Filtered light integrates against \(activeStock.rawValue)’s blue sensitivity curve. Under D55 with compensation, \(selected.rawValue) shifts this layer by \(OpticalInk.signed(sh[2])) EV before development.")
        case 3:
            return ("Green-sensitive record · Magenta dye", "Stage 4 of 6",
                    "Filtered light integrates against \(activeStock.rawValue)’s green sensitivity curve. Under D55 with compensation, \(selected.rawValue) shifts this layer by \(OpticalInk.signed(sh[1])) EV before development.")
        case 4:
            return ("Red-sensitive record · Cyan dye", "Stage 5 of 6",
                    "Filtered light integrates against \(activeStock.rawValue)’s red sensitivity curve. Under D55 with compensation, \(selected.rawValue) shifts this layer by \(OpticalInk.signed(sh[0])) EV before development.")
        default:
            return ("Development & viewing · \(activeStock.finish)", "Stage 6 of 6",
                    "Spatial optics (halation, diffusion, grain) and \(activeStock.process) development run after filtration and layer exposure. Because each layer enters its toe and shoulder at a different level, strong glass like 85B or 80A behaves like physical filtration rather than a post-hoc tint.")
        }
    }

    // MARK: - Data Tab (flat hairline-ruled tables + left accent bar)

    private func dataSection(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("ALL SEVEN FILTERS")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .tracking(0.8).foregroundStyle(sheetSilver)

                Hairline()
                HStack {
                    Spacer().frame(width: 11)
                    Text("Code").frame(width: 58, alignment: .leading)
                    Text("Name").frame(maxWidth: narrow ? .infinity : 132, alignment: .leading)
                    Text("Comp").frame(width: 64, alignment: .leading)
                    Text("Lum T").frame(width: 56, alignment: .trailing)
                    Text("Δ Mired").frame(width: 62, alignment: .trailing)
                    if !narrow {
                        Text("Typical use").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(sheetSilver)

                ForEach(LensFilter.allCases, id: \.self) { lens in
                    let fs = FilterSpec.of(lens)
                    let on = lens == selected
                    Hairline()
                    Button { selected = lens } label: {
                        HStack {
                            Capsule().fill(on ? sheetAccent : .clear).frame(width: 3, height: 18)
                            HStack(spacing: 6) {
                                Circle().fill(lens.glass).frame(width: 8, height: 8)
                                Text(lens.rawValue).fontWeight(on ? .semibold : .regular)
                            }.frame(width: 58, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lens.finish.name).lineLimit(1)
                                if narrow {
                                    Text(fs.typicalUse).font(.system(size: 11)).foregroundStyle(sheetSilver).lineLimit(1)
                                }
                            }.frame(maxWidth: narrow ? .infinity : 132, alignment: .leading)
                            Text(lens.compensation).frame(width: 64, alignment: .leading)
                            Text(String(format: "%.1f%%", fs.lumT)).frame(width: 56, alignment: .trailing)
                            Text(OpticalInk.signed(fs.miredD55, decimals: 1)).frame(width: 62, alignment: .trailing)
                            if !narrow {
                                Text(fs.typicalUse).foregroundStyle(sheetSilver)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14).lineLimit(1)
                            }
                        }
                        .font(.system(size: 12.5, design: .monospaced))
                        #if os(iOS)
                        .frame(minHeight: 40)
                        #else
                        .padding(.vertical, 3)
                        #endif
                        .contentShape(Rectangle())
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(selected.rawValue) SPECTRAL READOUT (400–700 NM)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .tracking(0.8).foregroundStyle(sheetSilver)
                    Spacer()
                    HStack(spacing: 14) {
                        inlineChoice("20 nm", active: tableStep == 2) { tableStep = 2 }
                        inlineChoice("10 nm", active: tableStep == 1) { tableStep = 1 }
                    }
                }

                Hairline()
                HStack {
                    Text("λ (nm)").frame(width: 52, alignment: .leading)
                    Text("Band").frame(width: 62, alignment: .leading)
                    Text("Density").frame(width: 62, alignment: .trailing)
                    Text("Raw T").frame(width: 62, alignment: .trailing)
                    Text("Comp T").frame(width: 66, alignment: .trailing)
                    if !narrow {
                        Text("Transmission").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 16)
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(sheetSilver)

                ForEach(Array(stride(from: 0, through: 30, by: tableStep)), id: \.self) { i in
                    let nm = 400 + i * 10
                    let rt = spec.rawT(i)
                    Rectangle().fill(OpticalInk.grid).frame(height: 0.5)
                    HStack {
                        Text("\(nm)").frame(width: 52, alignment: .leading)
                        Text(OpticalInk.waveName(nm)).foregroundStyle(sheetSilver).frame(width: 62, alignment: .leading)
                        Text(String(format: "%.3f", spec.rawD(i))).frame(width: 62, alignment: .trailing)
                        Text(String(format: "%.1f%%", rt)).frame(width: 62, alignment: .trailing)
                        Text(String(format: "%.1f%%", spec.compT(i))).foregroundStyle(sheetSilver).frame(width: 66, alignment: .trailing)
                        if !narrow {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(OpticalInk.grid).frame(height: 1)
                                    Rectangle().fill(OpticalInk.transmission)
                                        .frame(width: geo.size.width * min(1, rt / 100), height: 2.5)
                                }
                                .frame(maxHeight: .infinity)
                            }
                            .frame(height: 12).padding(.leading, 16)
                        }
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.vertical, 1)
                }
            }

            Hairline()

            VStack(alignment: .leading, spacing: 10) {
                Text("Model & provenance").font(.headline)
                Text("T(λ) = 10^(−D(λ))   ·   Tc(λ) = T(λ) · 2^(k/3)")
                    .font(.system(size: 12.5, design: .monospaced))
                Text("Approximate diffuse-density readings from Kodak WRATTEN 2 spectral transmittance brochures (81, 82, 85 and 80 series), paired with fixed exposure compensation from Kodak’s motion picture filter tables (pp. 33–34). 81C is sampled every 5 nm. The other six are sampled every 10 nm and interpolated onto the 5 nm grid. Values outside 400–700 nm use the nearest endpoint.")
                    .font(.system(size: 13)).foregroundStyle(sheetSilver)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Filtration applies before scatter, grain and development. The exposure denominator retains each stock’s unfiltered reference white (D55 for daylight stocks, 3200 K for tungsten stocks like CineStill 800T and Fujichrome T64). Reading precision is limited by printed line width, especially for 85B near 400 nm. Independent measurement remains open.")
                    .font(.system(size: 13)).foregroundStyle(sheetSilver)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Helpers & Plots (matches StockFigures.swift)

private extension GraphicsContext {
    func strokeLine(_ from: CGPoint, _ to: CGPoint, _ color: Color, width: CGFloat = 1) {
        var path = Path()
        path.move(to: from); path.addLine(to: to)
        stroke(path, with: .color(color), lineWidth: width)
    }
    func mark(_ point: CGPoint, _ radius: CGFloat, _ color: Color) {
        fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
             with: .color(color))
    }
}

private struct FilterPlot: View {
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
            if compensated { for s in pool { for i in 0...30 { peak = max(peak, s.compT(i)) } } }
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
            return (lo < 0 ? floor(lo * 5) / 5 : 0, peak <= 0.4 ? 0.5 : (peak <= 0.8 ? 1.0 : ceil(peak * 2) / 2))
        }
    }

    var body: some View {
        let (lo, hi) = yBounds()
        GeometryReader { box in
            let w = max(20, box.size.width - 56), h = max(20, box.size.height - 38)
            let x: (Int) -> CGFloat = { i in 43 + w * CGFloat(i) / 30 }
            let y: (Double) -> CGFloat = { v in 10 + h * CGFloat((hi - v) / max(0.0001, hi - lo)) }

            Canvas { c, size in
                let font = Font.system(size: 11, design: .monospaced)
                for j in 0...4 {
                    let v = lo + (hi - lo) * Double(j) / 4
                    c.strokeLine(CGPoint(x: 43, y: y(v)), CGPoint(x: 43 + w, y: y(v)), j == 0 ? sheetRule : OpticalInk.grid)
                    let label = showDensity ? String(format: "%.2f", v) : String(format: "%.0f", v)
                    c.draw(Text(label).font(font).foregroundColor(sheetSilver), at: CGPoint(x: 38, y: y(v)), anchor: .trailing)
                }

                if compensated {
                    let ref = showDensity ? 0.0 : 100.0
                    if ref > lo && ref < hi {
                        var r = Path()
                        r.move(to: CGPoint(x: 43, y: y(ref))); r.addLine(to: CGPoint(x: 43 + w, y: y(ref)))
                        c.stroke(r, with: .color(sheetSilver.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                }

                for tick in stride(from: 400, through: 700, by: 50) {
                    let px = x((tick - 400) / 10)
                    c.strokeLine(CGPoint(x: px, y: 10), CGPoint(x: px, y: 10 + h), OpticalInk.grid)
                    c.draw(Text(String(tick)).font(font).foregroundColor(sheetSilver), at: CGPoint(x: px, y: size.height - 10))
                }

                // Flush 2 pt spectral bar matching StockPlot (StockFigures.swift:131).
                c.fill(Path(CGRect(x: 43, y: h + 11, width: w, height: 2)),
                       with: .linearGradient(OpticalInk.spectrum, startPoint: CGPoint(x: 43, y: 0), endPoint: CGPoint(x: 43 + w, y: 0)))

                if let stock = overlayStock {
                    for i in 0..<3 {
                        var p = Path()
                        for k in 0...30 {
                            let pt = CGPoint(x: x(k), y: 10 + h - CGFloat(stock.sensitivity[i][k]) * h * 0.72)
                            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        c.stroke(p, with: .color(OpticalInk.records[i].opacity(0.5)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                    }
                }

                if compareAll {
                    for lens in LensFilter.allCases where lens != spec.lens {
                        let gs = FilterSpec.of(lens)
                        var p = Path()
                        for k in 0...30 {
                            let pt = CGPoint(x: x(k), y: y(value(gs, k)))
                            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        c.stroke(p, with: .color(sheetSilver.opacity(0.32)), lineWidth: 1.2)
                    }
                }

                var path = Path()
                for k in 0...30 {
                    let pt = CGPoint(x: x(k), y: y(value(spec, k)))
                    if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                var area = path
                area.addLine(to: CGPoint(x: 43 + w, y: y(lo)))
                area.addLine(to: CGPoint(x: 43, y: y(lo)))
                area.closeSubpath()
                c.fill(area, with: .linearGradient(
                    Gradient(colors: [OpticalInk.transmission.opacity(0.30), OpticalInk.transmission.opacity(0.02)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: 10 + h)
                ))
                c.stroke(path, with: .color(OpticalInk.transmission), lineWidth: 2.5)

                let sx = x(probeIndex)
                c.strokeLine(CGPoint(x: sx, y: 8), CGPoint(x: sx, y: h + 10), .white.opacity(0.65))
                let pt = CGPoint(x: sx, y: y(value(spec, probeIndex)))
                c.mark(pt, 5, sheetGround)
                c.mark(pt, 3.7, OpticalInk.transmission)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let u = min(1, max(0, (event.location.x - 43) / w))
                probeIndex = Int((u * 30).rounded())
            })
            #if os(macOS)
            .onContinuousHover { phase in
                if case .active(let loc) = phase {
                    let u = min(1, max(0, (loc.x - 43) / w))
                    probeIndex = Int((u * 30).rounded())
                }
            }
            #endif
        }
    }
}

// Diverging anchor-and-dot plot matching StockPlot.interaction (StockFigures.swift:81).
private struct ShiftPlot: View {
    let shifts: [Double]

    var body: some View {
        Canvas { c, size in
            let left: CGFloat = 56, right = size.width - 74
            guard right > left + 20 else { return }
            func x(_ v: Double) -> CGFloat { left + (right - left) * CGFloat((v + 2.0) / 4.0) }
            for tick in [-2.0, -1.0, 0.0, 1.0, 2.0] {
                c.strokeLine(CGPoint(x: x(tick), y: 10), CGPoint(x: x(tick), y: size.height - 24),
                             tick == 0 ? sheetRule : OpticalInk.grid)
                let label = tick == 0 ? "0" : String(format: "%+.0f", tick)
                c.draw(Text(label).font(.caption.monospaced()).foregroundColor(sheetSilver),
                       at: CGPoint(x: x(tick), y: size.height - 10))
            }
            for i in 0..<3 {
                let y = (size.height - 34) * (CGFloat(i) + 0.5) / 3 + 8
                let a = CGPoint(x: x(0), y: y)
                let b = CGPoint(x: x(min(2, max(-2, shifts[i]))), y: y)
                let color = OpticalInk.records[i]
                c.draw(Text(OpticalInk.recordNames[i]).font(.callout).foregroundColor(color),
                       at: CGPoint(x: 0, y: y), anchor: .leading)
                c.strokeLine(CGPoint(x: left, y: y), CGPoint(x: right, y: y), OpticalInk.grid)
                c.strokeLine(a, b, color, width: 3)
                c.mark(a, 5, sheetSilver)
                c.mark(a, 3.5, sheetGround)
                c.mark(b, 4, color)
                c.draw(Text("\(OpticalInk.signed(shifts[i], decimals: 2)) EV").font(.caption.monospaced()).foregroundColor(color),
                       at: CGPoint(x: size.width, y: y), anchor: .trailing)
            }
        }
    }
}

// Open, rotatable 3D schematic matching FilmStack (StockFigures.swift:172).
// The piercing beam changes from incident Kelvin color above the filter glass
// to the filtered transmitted color below it.
private struct FilterStackView: View {
    let spec: FilterSpec
    let stock: ReferenceStock
    let kelvin: Double
    let incidentColor: Color
    let filteredColor: Color
    @Binding var stage: Int
    @Binding var yaw: Double
    @Binding var tilt: Double
    @Binding var expanded: Bool
    @ViewState private var dragStart: CGPoint?

    private func drawFilmPlate(_ context: GraphicsContext, color: Color, picked: Bool, center: CGPoint, width: CGFloat, perforations: Bool) {
        var c = context
        c.translateBy(x: center.x, y: center.y)
        c.scaleBy(x: width / 600, y: width / 600 * sin(tilt))
        c.rotate(by: .radians(yaw))
        let rect = CGRect(x: -260, y: -172, width: 520, height: 344)
        var frame = Path(roundedRect: rect, cornerRadius: 8)
        if perforations {
            for n in 0..<8 {
                for y in [-156, 134] {
                    frame.addRoundedRect(in: CGRect(x: -234 + n * 62, y: y, width: 30, height: 22),
                                         cornerSize: CGSize(width: 4, height: 4))
                }
            }
        }
        var side = c
        side.translateBy(x: sin(yaw) * 10, y: cos(yaw) * 10)
        side.fill(frame, with: .color(color.opacity(picked ? 0.56 : 0.36)), style: FillStyle(eoFill: true))
        c.opacity = picked ? 0.96 : 0.72
        c.fill(frame, with: .color(color), style: FillStyle(eoFill: true))
        c.fill(frame, with: .linearGradient(
            Gradient(colors: [.black.opacity(0.62), .clear, .white.opacity(0.45), .clear]),
            startPoint: CGPoint(x: -280, y: 120), endPoint: CGPoint(x: 280, y: -160)
        ), style: FillStyle(eoFill: true))
        c.stroke(frame, with: .color(.white.opacity(picked ? 0.96 : 0.42)), lineWidth: picked ? 3 : 1.4)
    }

    private func drawFilterDisc(_ context: GraphicsContext, picked: Bool, center: CGPoint, width: CGFloat) {
        let rx = width * 0.40
        let ry = rx * CGFloat(sin(tilt))
        let rect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
        let depth: CGFloat = max(4, width * 0.032)

        // Anodized barrel side wall.
        let lower = rect.offsetBy(dx: 0, dy: depth)
        context.fill(Path(ellipseIn: lower), with: .color(Color(.sRGB, white: 0.08)))
        var wall = Path()
        wall.move(to: CGPoint(x: rect.minX, y: rect.midY))
        wall.addLine(to: CGPoint(x: rect.minX, y: lower.midY))
        wall.addLine(to: CGPoint(x: rect.maxX, y: lower.midY))
        wall.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        wall.closeSubpath()
        context.fill(wall, with: .linearGradient(
            Gradient(colors: [Color(.sRGB, white: 0.20), Color(.sRGB, white: 0.09), Color(.sRGB, white: 0.16)]),
            startPoint: CGPoint(x: rect.minX, y: rect.midY),
            endPoint: CGPoint(x: rect.maxX, y: rect.midY)
        ))

        // Top bezel ring + tinted glass disc.
        let disc = Path(ellipseIn: rect)
        context.fill(disc, with: .color(spec.lens.glass.opacity(picked ? 0.78 : 0.64)))
        context.fill(disc, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.36), .clear, .black.opacity(0.18)]),
            startPoint: CGPoint(x: rect.minX, y: rect.minY),
            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
        ))
        context.stroke(disc, with: .color(Color(.sRGB, white: 0.18)), lineWidth: max(4, width * 0.028))
        context.stroke(disc, with: .color(picked ? sheetAccent : .white.opacity(0.5)), lineWidth: picked ? 2 : 1)
    }

    var body: some View {
        let shifts = spec.evShifts(for: stock)
        let labels: [(Int, String, String, Color?)] = [
            (0, "Incident light", "\(Int(kelvin)) K · metered here", incidentColor),
            (1, "\(spec.lens.rawValue) optical glass", "\(spec.lens.compensation) · \(String(format: "%.1f%%", spec.lumT)) T", spec.lens.glass),
            (2, "Blue record", "\(OpticalInk.signed(shifts[2])) EV · Yellow dye", OpticalInk.dyes[2]),
            (3, "Green record", "\(OpticalInk.signed(shifts[1])) EV · Magenta dye", OpticalInk.dyes[1]),
            (4, "Red record", "\(OpticalInk.signed(shifts[0])) EV · Cyan dye", OpticalInk.dyes[0]),
            (5, "Dev & output", "\(stock.process) · \(stock.finish)", nil)
        ]

        GeometryReader { g in
            let labelCol: CGFloat = 192
            let w = max(140, g.size.width - labelCol)
            let h = g.size.height - 34
            let a = abs(cos(yaw)) + 0.66 * abs(sin(yaw))
            let b = sin(tilt) * (abs(sin(yaw)) + 0.66 * abs(cos(yaw)))
            let width = min((w - 36) / a, h * (expanded ? 0.36 : 0.72) / max(0.15, b), w)
            let gap = expanded ? max(22, (h - b * width - 20) / 5.2) : 6
            let cx = w * 0.48
            let cy = 36 + h * 0.50

            let layerY: (Int) -> CGFloat = { idx in cy + (CGFloat(idx) - 2.5) * gap }
            let labelY: (Int) -> CGFloat = { idx in 42 + h * (CGFloat(idx) + 0.5) / 6.0 }

            Canvas { c, _ in
                let glassY = layerY(1)
                let topBeam = CGPoint(x: cx, y: 28)
                let midBeam = CGPoint(x: cx, y: glassY)
                let botBeam = CGPoint(x: cx, y: layerY(5))

                // Lower filtered beam (drawn behind/through emulsion layers).
                for idx in stride(from: 5, through: 0, by: -1) {
                    let y = layerY(idx)
                    let dx = cx - (idx == stage && expanded ? 6 : 0)
                    let center = CGPoint(x: dx, y: y)
                    let picked = idx == stage

                    switch idx {
                    case 5:
                        let baseColor = stock.negative ? Color(red: 0.78, green: 0.36, blue: 0.15) : Color.gray
                        drawFilmPlate(c, color: baseColor, picked: picked, center: center, width: width, perforations: false)
                    case 4:
                        drawFilmPlate(c, color: OpticalInk.dyes[0], picked: picked, center: center, width: width, perforations: true)
                    case 3:
                        drawFilmPlate(c, color: OpticalInk.dyes[1], picked: picked, center: center, width: width, perforations: true)
                    case 2:
                        drawFilmPlate(c, color: OpticalInk.dyes[2], picked: picked, center: center, width: width, perforations: true)
                    case 1:
                        drawFilterDisc(c, picked: picked, center: center, width: width)
                    default:
                        let rx = width * 0.32, ry = rx * CGFloat(sin(tilt))
                        let aperture = Path(ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2))
                        c.fill(aperture, with: .color(incidentColor.opacity(0.18)))
                        c.stroke(aperture, with: .color(picked ? sheetAccent : .white.opacity(0.4)),
                                 style: StrokeStyle(lineWidth: picked ? 1.8 : 1, dash: [4, 4]))
                    }

                    let beamTint = idx <= 1 ? incidentColor : filteredColor
                    c.mark(center, 7, beamTint.opacity(0.55))
                    c.mark(center, 1.8, .white)

                    // Leader line to right-side label.
                    let edgeX = idx <= 1 ? dx + width * (idx == 1 ? 0.40 : 0.32) : dx + CGFloat(a) * width * 0.43
                    let startPt = CGPoint(x: edgeX, y: y)
                    let endPt = CGPoint(x: w + 2, y: labelY(idx))
                    let lc: Color = picked ? sheetAccent : .white.opacity(0.38)
                    c.strokeLine(startPt, endPt, lc, width: picked ? 1.8 : 0.9)
                    c.mark(startPt, picked ? 4.2 : 2.3, lc)
                }

                // Piercing beam: incident color above glass, filtered color below glass.
                c.strokeLine(midBeam, botBeam, filteredColor.opacity(0.14), width: 13)
                c.strokeLine(midBeam, botBeam, filteredColor.opacity(0.52), width: 3.5)
                c.strokeLine(midBeam, botBeam, .white.opacity(0.80), width: 1)

                c.strokeLine(topBeam, midBeam, incidentColor.opacity(0.14), width: 13)
                c.strokeLine(topBeam, midBeam, incidentColor.opacity(0.55), width: 3.5)
                c.strokeLine(topBeam, midBeam, .white.opacity(0.85), width: 1)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                if dragStart == nil { dragStart = CGPoint(x: yaw, y: tilt) }
                yaw = min(1.30, max(0.08, (dragStart?.x ?? 0.44) + value.translation.width / 215))
                tilt = min(0.82, max(0.18, (dragStart?.y ?? 0.34) - value.translation.height / 310))
            }.onEnded { _ in dragStart = nil })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard tap.location.x < w else { return }
                if let hit = (0...5).min(by: { abs(layerY($0) - tap.location.y) < abs(layerY($1) - tap.location.y) }),
                   abs(layerY(hit) - tap.location.y) < 32 {
                    stage = hit
                }
            })

            ForEach(labels, id: \.0) { idx, title, sub, dot in
                let on = stage == idx
                Button { stage = idx } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                            Text(title)
                                .font(.system(size: 13, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? .white : sheetSilver)
                                .lineLimit(1)
                        }
                        Text(sub)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(on ? (dot ?? .white) : sheetSilver.opacity(0.85))
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .frame(width: labelCol - 12, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .position(x: w + 10 + (labelCol - 12) / 2, y: labelY(idx))
            }

            HStack {
                Button { expanded.toggle() } label: {
                    Label(expanded ? "Exploded schematic" : "Stacked schematic", systemImage: "square.3.layers.3d")
                }
                Spacer()
                Text("Drag to rotate")
                Button { yaw = 0.44; tilt = 0.34 } label: { Image(systemName: "arrow.counterclockwise") }
                    .help("Reset view")
            }
            .font(.system(size: 12))
            .foregroundStyle(sheetSilver)
            .padding(.top, 2)
        }
    }
}
