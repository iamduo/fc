import AppKit
import SwiftUI

// Style globals expected by SpectralFilters.swift / FilterDataSheet.swift
// when compiled independently of native/Controls.swift.
let accent = FilmIdentity.signal
let silver = FilmIdentity.silver
let hairline = FilmIdentity.rule

// MARK: - Rich 39-Stock Emulsion Catalog

struct ArtStock: Identifiable, Equatable {
    let id: String
    let name: String
    let shortName: String
    let index: String
    let chemistry: String
    let balance: String
    let shell: Color
    let stripe: Color
    let spectral: [Double] // 9-point normalized density/sensitivity profile for X-ray & OLED graphics
    let dxBits: [Bool]     // 8-cell authentic DX cassette code pattern
    var underReview: Bool = false

    var material: String {
        switch id {
        case "negative": return "negative"
        case "fp100c": return "instant"
        case "original", "neutral": return id
        default:
            return negativeStocks.contains(where: { $0.0 == id }) ? "negative" : "reversal"
        }
    }

    var processLabel: String {
        switch material {
        case "negative": return "Color Negative"
        case "instant": return "Peel-Apart"
        case "original": return "Authored Positive"
        case "neutral": return "Digital Neutral"
        default: return "Reversal Slide"
        }
    }

    var reviewCategory: UnderReviewCategory? {
        guard underReview else { return nil }
        let isSlide = slideStocks.contains { $0.0 == id }
        return UnderReviewCategory.category(for: id, isSlide: isSlide)
    }

    static func active(_ edit: Edit) -> ArtStock {
        let id = edit.stockID
        return all.first { $0.id == id } ?? all[0]
    }

    static var released: [ArtStock] { all.filter { !$0.underReview } }
    static var underReviewList: [ArtStock] { underReviewSubgroups.flatMap(\.1) }
    static var underReviewSubgroups: [(UnderReviewCategory, [ArtStock])] {
        let items = all.filter { $0.underReview }
        return UnderReviewCategory.allCases.compactMap { cat in
            let matches = items.filter { $0.reviewCategory == cat }
            return matches.isEmpty ? nil : (cat, matches)
        }
    }

    static let all: [ArtStock] = [
        // 13 Released Stocks
        ArtStock(id: "negative", name: "Portra 400", shortName: "PORTRA 400", index: "400",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.98, green: 0.76, blue: 0.22), stripe: Color(red: 0.78, green: 0.22, blue: 0.12),
                 spectral: [0.35, 0.72, 0.58, 0.44, 0.84, 0.62, 0.38, 0.91, 0.52],
                 dxBits: [true, false, true, true, false, true, false, true]),
        ArtStock(id: "cinestill800t", name: "CineStill 800T", shortName: "800T", index: "800T",
                 chemistry: "CS-41", balance: "3200K",
                 shell: Color(red: 0.24, green: 0.50, blue: 0.68), stripe: Color(red: 0.90, green: 0.20, blue: 0.14),
                 spectral: [0.68, 0.88, 0.64, 0.42, 0.76, 0.58, 0.46, 0.96, 0.78],
                 dxBits: [true, true, false, true, false, false, true, true]),
        ArtStock(id: "pro400h", name: "Pro 400H", shortName: "PRO 400H", index: "400H",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.74, green: 0.88, blue: 0.80), stripe: Color(red: 0.11, green: 0.52, blue: 0.35),
                 spectral: [0.42, 0.76, 0.82, 0.74, 0.88, 0.56, 0.44, 0.74, 0.40],
                 dxBits: [true, false, true, false, true, true, false, true]),
        ArtStock(id: "ektar100", name: "Ektar 100", shortName: "EKTAR 100", index: "100",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.98, green: 0.70, blue: 0.14), stripe: Color(red: 0.84, green: 0.12, blue: 0.12),
                 spectral: [0.30, 0.82, 0.48, 0.32, 0.92, 0.54, 0.30, 0.98, 0.60],
                 dxBits: [true, false, false, true, true, false, true, false]),
        ArtStock(id: "vision3_250d", name: "Vision3 250D", shortName: "250D", index: "250D",
                 chemistry: "ECN-2", balance: "5500K",
                 shell: Color(red: 0.90, green: 0.76, blue: 0.34), stripe: Color(red: 0.15, green: 0.25, blue: 0.36),
                 spectral: [0.40, 0.70, 0.62, 0.50, 0.80, 0.68, 0.48, 0.84, 0.54],
                 dxBits: [true, true, false, false, true, false, true, true]),
        ArtStock(id: "aerocolor125", name: "Aerocolor 125", shortName: "AERO 125", index: "125",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.88, green: 0.84, blue: 0.66), stripe: Color(red: 0.80, green: 0.34, blue: 0.12),
                 spectral: [0.36, 0.68, 0.54, 0.48, 0.86, 0.66, 0.42, 0.94, 0.72],
                 dxBits: [false, true, true, false, true, false, false, true]),
        ArtStock(id: "ektachrome100", name: "Ektachrome 100", shortName: "E100", index: "100",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.60, green: 0.80, blue: 0.96), stripe: Color(red: 0.16, green: 0.40, blue: 0.88),
                 spectral: [0.56, 0.92, 0.72, 0.44, 0.86, 0.54, 0.36, 0.84, 0.46],
                 dxBits: [true, false, true, false, false, true, true, false]),
        ArtStock(id: "provia100f", name: "Provia 100F", shortName: "PROVIA", index: "100F",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.48, green: 0.84, blue: 0.68), stripe: Color(red: 0.26, green: 0.30, blue: 0.78),
                 spectral: [0.50, 0.86, 0.78, 0.56, 0.90, 0.60, 0.38, 0.82, 0.44],
                 dxBits: [true, false, false, true, false, true, true, true]),
        ArtStock(id: "velvia100", name: "Velvia 100", shortName: "VELVIA 100", index: "100",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.94, green: 0.52, blue: 0.62), stripe: Color(red: 0.56, green: 0.16, blue: 0.68),
                 spectral: [0.46, 0.90, 0.58, 0.34, 0.96, 0.52, 0.32, 0.98, 0.66],
                 dxBits: [true, true, true, false, false, true, false, true]),
        ArtStock(id: "kodachrome64", name: "Kodachrome 64", shortName: "K64", index: "64",
                 chemistry: "K-14", balance: "D50",
                 shell: Color(red: 0.98, green: 0.50, blue: 0.24), stripe: Color(red: 0.98, green: 0.82, blue: 0.16),
                 spectral: [0.34, 0.78, 0.52, 0.40, 0.82, 0.58, 0.48, 0.95, 0.74],
                 dxBits: [false, true, true, true, false, true, false, false]),
        ArtStock(id: "fp100c", name: "FP-100C", shortName: "FP-100C", index: "100C",
                 chemistry: "PEEL", balance: "D50",
                 shell: Color(red: 0.92, green: 0.91, blue: 0.87), stripe: Color(red: 0.12, green: 0.48, blue: 0.28),
                 spectral: [0.40, 0.72, 0.66, 0.58, 0.78, 0.64, 0.50, 0.80, 0.48],
                 dxBits: [false, false, true, true, true, false, true, false]),
        ArtStock(id: "original", name: "Original 01", shortName: "ORIG 01", index: "01",
                 chemistry: "POS", balance: "D50",
                 shell: Color(white: 0.92), stripe: Color(red: 0.95, green: 0.33, blue: 0.14),
                 spectral: [0.48, 0.82, 0.70, 0.52, 0.76, 0.66, 0.56, 0.88, 0.62],
                 dxBits: [true, false, true, false, true, false, true, false]),
        ArtStock(id: "neutral", name: "Neutral", shortName: "NEUTRAL", index: "00",
                 chemistry: "RAW", balance: "sRGB",
                 shell: Color(white: 0.70), stripe: Color(white: 0.96),
                 spectral: [0.55, 0.55, 0.55, 0.55, 0.55, 0.55, 0.55, 0.55, 0.55],
                 dxBits: [false, false, false, false, false, false, false, false]),

        // 26 Under Review Stocks
        ArtStock(id: "gold200", name: "Gold 200", shortName: "GOLD 200", index: "200",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 1.0, green: 0.82, blue: 0.16), stripe: Color(red: 0.84, green: 0.18, blue: 0.12),
                 spectral: [0.30, 0.70, 0.54, 0.46, 0.88, 0.72, 0.48, 0.94, 0.60],
                 dxBits: [true, false, true, true, false, false, true, false], underReview: true),
        ArtStock(id: "portra160", name: "Portra 160", shortName: "PORTRA 160", index: "160",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.98, green: 0.86, blue: 0.56), stripe: Color(red: 0.78, green: 0.42, blue: 0.18),
                 spectral: [0.38, 0.74, 0.60, 0.48, 0.82, 0.60, 0.40, 0.88, 0.50],
                 dxBits: [true, false, false, true, false, true, false, true], underReview: true),
        ArtStock(id: "portra800", name: "Portra 800", shortName: "PORTRA 800", index: "800",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.94, green: 0.66, blue: 0.18), stripe: Color(red: 0.58, green: 0.18, blue: 0.12),
                 spectral: [0.36, 0.78, 0.62, 0.42, 0.86, 0.64, 0.44, 0.92, 0.58],
                 dxBits: [true, true, false, true, true, false, false, true], underReview: true),
        ArtStock(id: "ultramax400", name: "Ultramax 400", shortName: "UMAX 400", index: "400",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 1.0, green: 0.78, blue: 0.14), stripe: Color(red: 0.12, green: 0.34, blue: 0.78),
                 spectral: [0.42, 0.82, 0.58, 0.40, 0.86, 0.62, 0.44, 0.94, 0.62],
                 dxBits: [true, false, true, true, true, false, false, false], underReview: true),
        ArtStock(id: "superia400", name: "Superia X-Tra 400", shortName: "SUP 400", index: "400",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.24, green: 0.72, blue: 0.44), stripe: Color(red: 0.88, green: 0.18, blue: 0.22),
                 spectral: [0.44, 0.78, 0.84, 0.76, 0.90, 0.56, 0.38, 0.80, 0.44],
                 dxBits: [false, true, false, true, true, true, false, true], underReview: true),
        ArtStock(id: "fujic200", name: "Fujifilm C200", shortName: "FUJI C200", index: "200",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.38, green: 0.78, blue: 0.52), stripe: Color(red: 0.08, green: 0.44, blue: 0.24),
                 spectral: [0.40, 0.74, 0.80, 0.70, 0.88, 0.58, 0.42, 0.82, 0.48],
                 dxBits: [false, true, true, false, false, true, true, false], underReview: true),
        ArtStock(id: "vision3_50d", name: "Vision3 50D", shortName: "50D", index: "50D",
                 chemistry: "ECN-2", balance: "5500K",
                 shell: Color(red: 0.96, green: 0.86, blue: 0.48), stripe: Color(red: 0.18, green: 0.30, blue: 0.42),
                 spectral: [0.42, 0.74, 0.64, 0.52, 0.82, 0.66, 0.46, 0.86, 0.52],
                 dxBits: [false, false, true, false, true, true, false, true], underReview: true),
        ArtStock(id: "vision3_200t", name: "Vision3 200T", shortName: "200T", index: "200T",
                 chemistry: "ECN-2", balance: "3200K",
                 shell: Color(red: 0.46, green: 0.66, blue: 0.82), stripe: Color(red: 0.82, green: 0.52, blue: 0.16),
                 spectral: [0.64, 0.86, 0.66, 0.46, 0.78, 0.60, 0.44, 0.86, 0.58],
                 dxBits: [true, true, false, false, false, true, true, false], underReview: true),
        ArtStock(id: "vision3_500t", name: "Vision3 500T", shortName: "500T", index: "500T",
                 chemistry: "ECN-2", balance: "3200K",
                 shell: Color(red: 0.30, green: 0.48, blue: 0.70), stripe: Color(red: 0.78, green: 0.20, blue: 0.18),
                 spectral: [0.68, 0.90, 0.66, 0.44, 0.78, 0.58, 0.44, 0.90, 0.62],
                 dxBits: [true, true, true, false, true, false, false, true], underReview: true),
        ArtStock(id: "velvia50", name: "Velvia 50", shortName: "VELVIA 50", index: "50",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.96, green: 0.44, blue: 0.56), stripe: Color(red: 0.44, green: 0.16, blue: 0.62),
                 spectral: [0.48, 0.94, 0.60, 0.30, 0.98, 0.48, 0.28, 0.98, 0.70],
                 dxBits: [false, true, true, true, true, false, true, false], underReview: true),
        ArtStock(id: "natura1600", name: "Natura 1600", shortName: "NAT 1600", index: "1600",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.95, green: 0.78, blue: 0.68), stripe: Color(red: 0.18, green: 0.48, blue: 0.36),
                 spectral: [0.44, 0.76, 0.74, 0.64, 0.84, 0.62, 0.44, 0.82, 0.50],
                 dxBits: [true, true, true, true, false, false, true, false], underReview: true),
        ArtStock(id: "reala100", name: "Superia Reala", shortName: "REALA", index: "100",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.52, green: 0.82, blue: 0.72), stripe: Color(red: 0.08, green: 0.38, blue: 0.44),
                 spectral: [0.46, 0.78, 0.86, 0.78, 0.88, 0.56, 0.40, 0.78, 0.44],
                 dxBits: [false, true, false, true, false, true, true, true], underReview: true),
        ArtStock(id: "pro160s", name: "Pro 160S", shortName: "PRO 160S", index: "160S",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.82, green: 0.91, blue: 0.85), stripe: Color(red: 0.16, green: 0.54, blue: 0.38),
                 spectral: [0.42, 0.74, 0.80, 0.72, 0.84, 0.58, 0.42, 0.76, 0.42],
                 dxBits: [false, true, false, false, true, true, false, true], underReview: true),
        ArtStock(id: "pro160c", name: "Pro 160C", shortName: "PRO 160C", index: "160C",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.76, green: 0.88, blue: 0.94), stripe: Color(red: 0.14, green: 0.38, blue: 0.66),
                 spectral: [0.46, 0.80, 0.76, 0.66, 0.86, 0.60, 0.42, 0.84, 0.48],
                 dxBits: [false, true, true, false, true, true, false, false], underReview: true),
        ArtStock(id: "eterna500", name: "Eterna 500T", shortName: "ETR 500T", index: "500T",
                 chemistry: "ECN-2", balance: "3200K",
                 shell: Color(red: 0.44, green: 0.64, blue: 0.64), stripe: Color(red: 0.84, green: 0.66, blue: 0.24),
                 spectral: [0.62, 0.84, 0.72, 0.54, 0.80, 0.62, 0.46, 0.82, 0.54],
                 dxBits: [true, false, true, true, false, true, true, false], underReview: true),
        ArtStock(id: "eterna_vivid500", name: "Eterna Vivid 500", shortName: "VIVID 500", index: "500V",
                 chemistry: "ECN-2", balance: "3200K",
                 shell: Color(red: 0.42, green: 0.58, blue: 0.80), stripe: Color(red: 0.82, green: 0.26, blue: 0.48),
                 spectral: [0.66, 0.88, 0.68, 0.48, 0.86, 0.60, 0.44, 0.90, 0.60],
                 dxBits: [true, true, false, true, false, true, true, false], underReview: true),
        ArtStock(id: "agfa_vista100", name: "Agfa Vista 100", shortName: "VISTA 100", index: "100",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.94, green: 0.34, blue: 0.24), stripe: Color(red: 0.96, green: 0.88, blue: 0.74),
                 spectral: [0.36, 0.76, 0.56, 0.44, 0.84, 0.64, 0.52, 0.96, 0.68],
                 dxBits: [true, false, false, false, true, true, true, false], underReview: true),
        ArtStock(id: "vericolor3", name: "Vericolor III", shortName: "VPS III", index: "160",
                 chemistry: "C-41", balance: "5500K",
                 shell: Color(red: 0.94, green: 0.88, blue: 0.72), stripe: Color(red: 0.74, green: 0.48, blue: 0.14),
                 spectral: [0.38, 0.70, 0.58, 0.48, 0.78, 0.64, 0.46, 0.84, 0.52],
                 dxBits: [false, false, true, true, false, true, false, true], underReview: true),
        ArtStock(id: "exr_100t", name: "EXR 100T 5248", shortName: "EXR 5248", index: "100T",
                 chemistry: "ECN-2", balance: "3200K",
                 shell: Color(red: 0.80, green: 0.64, blue: 0.42), stripe: Color(red: 0.16, green: 0.42, blue: 0.50),
                 spectral: [0.60, 0.84, 0.64, 0.48, 0.80, 0.60, 0.44, 0.88, 0.56],
                 dxBits: [true, false, false, true, true, true, false, false], underReview: true),
        ArtStock(id: "eastman_5247", name: "Eastman 5247 II", shortName: "5247 II", index: "100T",
                 chemistry: "ECN-2", balance: "3200K",
                 shell: Color(red: 0.78, green: 0.70, blue: 0.56), stripe: Color(red: 0.28, green: 0.34, blue: 0.44),
                 spectral: [0.58, 0.80, 0.62, 0.50, 0.78, 0.62, 0.48, 0.86, 0.58],
                 dxBits: [false, true, false, true, true, false, true, false], underReview: true),
        ArtStock(id: "astia100f", name: "Astia 100F", shortName: "ASTIA", index: "100F",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.94, green: 0.78, blue: 0.84), stripe: Color(red: 0.12, green: 0.52, blue: 0.34),
                 spectral: [0.46, 0.80, 0.72, 0.58, 0.82, 0.60, 0.42, 0.80, 0.46],
                 dxBits: [false, true, true, false, true, false, true, true], underReview: true),
        ArtStock(id: "provia400x", name: "Provia 400X", shortName: "P400X", index: "400X",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.36, green: 0.76, blue: 0.82), stripe: Color(red: 0.16, green: 0.24, blue: 0.60),
                 spectral: [0.54, 0.88, 0.78, 0.54, 0.88, 0.58, 0.38, 0.84, 0.46],
                 dxBits: [true, true, false, true, false, false, true, false], underReview: true),
        ArtStock(id: "t64", name: "Fujichrome T64", shortName: "T64", index: "64T",
                 chemistry: "E-6", balance: "3200K",
                 shell: Color(red: 0.42, green: 0.58, blue: 0.88), stripe: Color(red: 0.88, green: 0.54, blue: 0.14),
                 spectral: [0.70, 0.92, 0.66, 0.42, 0.80, 0.54, 0.36, 0.82, 0.50],
                 dxBits: [true, false, true, false, true, false, false, true], underReview: true),
        ArtStock(id: "e100vs", name: "Ektachrome E100VS", shortName: "E100VS", index: "100VS",
                 chemistry: "E-6", balance: "D50",
                 shell: Color(red: 0.96, green: 0.36, blue: 0.26), stripe: Color(red: 0.98, green: 0.80, blue: 0.14),
                 spectral: [0.52, 0.94, 0.64, 0.38, 0.92, 0.54, 0.34, 0.96, 0.64],
                 dxBits: [true, true, false, false, true, true, false, false], underReview: true),
        ArtStock(id: "kodachrome25", name: "Kodachrome 25", shortName: "K25", index: "25",
                 chemistry: "K-14", balance: "D50",
                 shell: Color(red: 0.98, green: 0.76, blue: 0.18), stripe: Color(red: 0.86, green: 0.16, blue: 0.14),
                 spectral: [0.32, 0.80, 0.50, 0.38, 0.84, 0.56, 0.46, 0.96, 0.76],
                 dxBits: [false, false, true, true, false, false, true, true], underReview: true),
        ArtStock(id: "kodachrome200", name: "Kodachrome 200", shortName: "K200", index: "200",
                 chemistry: "K-14", balance: "D50",
                 shell: Color(red: 0.88, green: 0.30, blue: 0.22), stripe: Color(red: 0.98, green: 0.76, blue: 0.18),
                 spectral: [0.36, 0.76, 0.54, 0.42, 0.82, 0.60, 0.50, 0.94, 0.72],
                 dxBits: [false, true, true, false, false, true, true, true], underReview: true),
    ]
}

// MARK: - Bundled Sample Photograph Loader

enum ArtSample {
    /// Returns a crisp, ready-to-render 3:2 photograph bundled in the app or checkout.
    static func defaultPhotoURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "SampleCoast", withExtension: "png"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        let cached = root.appendingPathComponent(".work/SampleCoast.png")
        if FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        let webp = root.appendingPathComponent("experiments/light-path/coast.webp")
        if FileManager.default.fileExists(atPath: webp.path),
           let img = NSImage(contentsOf: webp),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(
                at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? png.write(to: cached)
            return cached
        }
        let raw = labDirectory.appendingPathComponent("FilmComputerPublicRAWs/p02.raf")
        if FileManager.default.fileExists(atPath: raw.path) { return raw }
        return nil
    }
}

// MARK: - Live Finish Stage Controller (Real Metal ScanKernel + Scopes)

@MainActor
final class LiveFinishController: ObservableObject {
    @Published var draft: ScanFinish = .identity
    @Published var preview: NSImage?
    @Published var originalPreview: NSImage?
    @Published var scopes: ScanScopesData?
    @Published var clipping = ScanClippingStats()
    @Published var bypass = false
    @Published var scopeKind: ScanScopeKind = .histogram
    @Published var busy = false
    @Published var error = ""
    @Published var activePage: Int = 0 // 0 = Tone, 1 = Color, 2 = Detail

    private var task: Task<Void, Never>?
    private var lastSyncedDoc = -1
    private var lastSyncedEdit: Edit?

    func sync(from studio: Studio, force: Bool = false) {
        if !force && lastSyncedDoc == studio.document && lastSyncedEdit == studio.edit { return }
        lastSyncedDoc = studio.document
        lastSyncedEdit = studio.edit
        draft = studio.edit.scanForScanWorkspace()
        bypass = false
        scheduleRender(on: studio, immediate: true)
    }

    func set(_ value: Double, for control: ScanControl, on studio: Studio) {
        draft.set(value, for: control)
        scheduleRender(on: studio)
    }

    func reset(on studio: Studio) {
        draft = .identity
        scheduleRender(on: studio, immediate: true)
    }

    func toggleBypass(on studio: Studio) {
        bypass.toggle()
        scheduleRender(on: studio, immediate: true)
    }

    func apply(to studio: Studio) {
        studio.applyScanDraft(draft)
        lastSyncedEdit = studio.edit
    }

    func scheduleRender(on studio: Studio, immediate: Bool = false) {
        task?.cancel()
        guard studio.hasImage, ScanSupport.canOpenScanWorkspace(material: studio.edit.material) else {
            preview = nil
            scopes = nil
            return
        }
        let currentDraft = draft
        let currentBypass = bypass
        let isSlide = studio.edit.material == "reversal"
        let slideOverride = isSlide ? "lab_scan" : nil
        let paperOverride = studio.edit.material == "negative" ? studio.edit.scanOutputID : nil
        busy = true
        task = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(35))
            }
            guard !Task.isCancelled else { return }
            do {
                let (img, clip, scopeData) = try await studio.renderScanPreview(
                    scan: currentDraft,
                    slideViewOverride: slideOverride,
                    paperOverride: paperOverride,
                    bypass: currentBypass,
                    edge: 1160,
                    includeScopes: true
                )
                guard !Task.isCancelled else { return }
                preview = img
                clipping = clip
                if let scopeData { scopes = scopeData }
                error = ""
                busy = false
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                busy = false
            }
        }
    }

    /// Synchronous wait helper for headless visual tests.
    func awaitSettled(timeout: TimeInterval = 15) {
        let deadline = Date().addingTimeInterval(timeout)
        while busy && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}

// MARK: - Relative Hardware Encoder / Scrubber Input

struct RelativeWheelArea: NSViewRepresentable {
    let onDelta: (_ delta: Double, _ fine: Bool) -> Void
    let onReset: () -> Void
    var onActiveChange: ((Bool) -> Void)? = nil

    final class WheelView: NSView {
        var area: RelativeWheelArea
        var last = CGPoint.zero

        init(_ area: RelativeWheelArea) {
            self.area = area
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            last = event.locationInWindow
            if event.clickCount == 2 {
                area.onReset()
                return
            }
            area.onActiveChange?(true)
            NSCursor.closedHand.set()
        }

        override func mouseDragged(with event: NSEvent) {
            let p = event.locationInWindow
            let fine = event.modifierFlags.contains(.shift)
            let raw = (p.x - last.x) + (p.y - last.y)
            area.onDelta(raw / (fine ? 5.0 : 1.0), fine)
            last = p
        }

        override func mouseUp(with event: NSEvent) {
            area.onActiveChange?(false)
            NSCursor.openHand.set()
        }

        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let primary = abs(dy) >= abs(dx) ? dy : -dx
            guard abs(primary) > 1e-4 else { return }
            let fine = event.modifierFlags.contains(.shift)
            let scale = (event.hasPreciseScrollingDeltas ? 0.55 : 5.5) / (fine ? 4.0 : 1.0)
            area.onDelta(Double(primary) * scale, fine)
        }
    }

    func makeNSView(context: Context) -> WheelView { WheelView(self) }
    func updateNSView(_ nsView: WheelView, context: Context) { nsView.area = self }
}

// MARK: - Formatting Helpers

enum ArtFormat {
    static func signed(_ v: Double, places: Int = 2, unit: String = "") -> String {
        let clean = abs(v) < 0.004 ? 0.0 : v
        let fmt = clean > 0 ? "%+.*f" : "%.*f"
        return String(format: fmt, places, clean) + unit
    }

    static func unsigned(_ v: Double, places: Int = 2, unit: String = "") -> String {
        String(format: "%.*f", places, abs(v) < 0.004 ? 0.0 : v) + unit
    }

    static func labStatusText(edit: Edit, status: String, tradeoff: Bool) -> String {
        guard edit.assist else { return "MANUAL" }
        if tradeoff { return "STRIP CHECK" }
        switch status {
        case "apply": return "ADJUSTED"
        case "hold": return "HELD"
        case "abstain": return "STANDBY"
        default: return "METERING"
        }
    }
}
