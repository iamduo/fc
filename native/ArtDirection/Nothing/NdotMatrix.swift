import SwiftUI

// MARK: - Procedural Ndot 5x7 Circular Dot-Matrix Font Engine
// Hand-crafted crisp circular dot bitmaps with optical variable widths so
// headlines ("FC (1)", "PORTRA 400", "+0.50 EV") match Nothing's Ndot 55/57 aesthetic.

enum NdotGlyphs {
    static let rows = 7

    // Each glyph is an array of 7 strings (1 = lit circular dot, . = unlit dot).
    static let map: [Character: [String]] = [
        "A": [".111.", "1...1", "1...1", "11111", "1...1", "1...1", "1...1"],
        "B": ["1111.", "1...1", "1...1", "1111.", "1...1", "1...1", "1111."],
        "C": [".111.", "1...1", "1....", "1....", "1....", "1...1", ".111."],
        "D": ["1111.", "1...1", "1...1", "1...1", "1...1", "1...1", "1111."],
        "E": ["11111", "1....", "1....", "1111.", "1....", "1....", "11111"],
        "F": ["11111", "1....", "1....", "1111.", "1....", "1....", "1...."],
        "G": [".111.", "1...1", "1....", "1..11", "1...1", "1...1", ".1111"],
        "H": ["1...1", "1...1", "1...1", "11111", "1...1", "1...1", "1...1"],
        "I": ["111", ".1.", ".1.", ".1.", ".1.", ".1.", "111"],
        "J": ["..111", "...1.", "...1.", "...1.", "1..1.", "1..1.", ".11.."],
        "K": ["1...1", "1..1.", "1.1..", "11...", "1.1..", "1..1.", "1...1"],
        "L": ["1....", "1....", "1....", "1....", "1....", "1....", "11111"],
        "M": ["1...1", "11.11", "1.1.1", "1.1.1", "1...1", "1...1", "1...1"],
        "N": ["1...1", "11..1", "1.1.1", "1..11", "1...1", "1...1", "1...1"],
        "O": [".111.", "1...1", "1...1", "1...1", "1...1", "1...1", ".111."],
        "P": ["1111.", "1...1", "1...1", "1111.", "1....", "1....", "1...."],
        "Q": [".111.", "1...1", "1...1", "1...1", "1.1.1", "1..1.", ".11.1"],
        "R": ["1111.", "1...1", "1...1", "1111.", "1.1..", "1..1.", "1...1"],
        "S": [".1111", "1....", "1....", ".111.", "....1", "....1", "1111."],
        "T": ["11111", "..1..", "..1..", "..1..", "..1..", "..1..", "..1.."],
        "U": ["1...1", "1...1", "1...1", "1...1", "1...1", "1...1", ".111."],
        "V": ["1...1", "1...1", "1...1", "1...1", "1...1", ".1.1.", "..1.."],
        "W": ["1...1", "1...1", "1...1", "1.1.1", "1.1.1", "11.11", "1...1"],
        "X": ["1...1", "1...1", ".1.1.", "..1..", ".1.1.", "1...1", "1...1"],
        "Y": ["1...1", "1...1", ".1.1.", "..1..", "..1..", "..1..", "..1.."],
        "Z": ["11111", "....1", "...1.", "..1..", ".1...", "1....", "11111"],

        "0": [".111.", "1...1", "1..11", "1.1.1", "11..1", "1...1", ".111."],
        "1": [".1.", "11.", ".1.", ".1.", ".1.", ".1.", "111"],
        "2": [".111.", "1...1", "....1", "..11.", ".1...", "1....", "11111"],
        "3": ["1111.", "....1", "....1", ".111.", "....1", "....1", "1111."],
        "4": ["...1.", "..11.", ".1.1.", "1..1.", "11111", "...1.", "...1."],
        "5": ["11111", "1....", "1111.", "....1", "....1", "1...1", ".111."],
        "6": [".111.", "1....", "1....", "1111.", "1...1", "1...1", ".111."],
        "7": ["11111", "....1", "...1.", "..1..", ".1...", ".1...", ".1..."],
        "8": [".111.", "1...1", "1...1", ".111.", "1...1", "1...1", ".111."],
        "9": [".111.", "1...1", "1...1", ".1111", "....1", "....1", ".111."],

        "+": [".....", "..1..", "..1..", "11111", "..1..", "..1..", "....."],
        "-": [".....", ".....", ".....", "11111", ".....", ".....", "....."],
        "−": [".....", ".....", ".....", "11111", ".....", ".....", "....."],
        "—": [".....", ".....", ".....", "11111", ".....", ".....", "....."],
        ".": ["..", "..", "..", "..", "..", "11", "11"],
        ",": ["..", "..", "..", "..", "..", ".1", "1."],
        ":": [".", ".", "1", ".", ".", "1", "."],
        "/": ["....1", "...1.", "...1.", "..1..", ".1...", ".1...", "1...."],
        "(": ["..1", ".1.", "1..", "1..", "1..", ".1.", "..1"],
        ")": ["1..", ".1.", "..1", "..1", "..1", ".1.", "1.."],
        "%": ["11..1", "11.1.", "..1..", "..1..", ".1.11", "1..11", "....."],
        "×": [".....", "1...1", ".1.1.", "..1..", ".1.1.", "1...1", "....."],
        "·": ["...", "...", "...", ".1.", "...", "...", "..."],
        "→": [".....", "..1..", "...1.", "11111", "...1.", "..1..", "....."],
        "↗": ["..111", "...11", "..1.1", ".1...", "1....", ".....", "....."],
        ">": ["1..", ".1.", "..1", "...1", "..1", ".1.", "1.."],
        "<": ["...1", "..1.", ".1..", "1...", ".1..", "..1.", "...1"],
        " ": ["...", "...", "...", "...", "...", "...", "..."]
    ]

    static func glyph(for char: Character) -> [String] {
        let up = Character(String(char).uppercased())
        return map[up] ?? map[" "]!
    }

    static func columns(for text: String, letterGap: Int = 1) -> Int {
        guard !text.isEmpty else { return 0 }
        var total = 0
        for (idx, ch) in text.enumerated() {
            let g = glyph(for: ch)
            total += g.first?.count ?? 3
            if idx + 1 < text.count { total += letterGap }
        }
        return total
    }
}

/// Crisp Nothing-style circular dot-matrix text view.
struct NdotText: View {
    let text: String
    var pitch: CGFloat = 2.6
    var dotRatio: CGFloat = 0.78
    var letterGap: Int = 1
    var color: Color = .white
    var ghostColor: Color? = nil
    var glow: Bool = false

    private var totalCols: Int { max(1, NdotGlyphs.columns(for: text, letterGap: letterGap)) }
    private var width: CGFloat { CGFloat(totalCols) * pitch }
    private var height: CGFloat { CGFloat(NdotGlyphs.rows) * pitch }

    var body: some View {
        Canvas { ctx, _ in
            let r = (pitch * dotRatio) * 0.5
            let d = r * 2
            var colOffset = 0
            for ch in text {
                let g = NdotGlyphs.glyph(for: ch)
                let w = g.first?.count ?? 3
                for row in 0..<NdotGlyphs.rows {
                    let line = g[row]
                    var col = 0
                    for bit in line {
                        let cx = (CGFloat(colOffset + col) + 0.5) * pitch
                        let cy = (CGFloat(row) + 0.5) * pitch
                        let dotRect = CGRect(x: cx - r, y: cy - r, width: d, height: d)
                        if bit == "1" {
                            ctx.fill(Path(ellipseIn: dotRect), with: .color(color))
                        } else if let ghost = ghostColor {
                            ctx.fill(Path(ellipseIn: dotRect), with: .color(ghost))
                        }
                        col += 1
                    }
                }
                colOffset += w + letterGap
            }
        }
        .frame(width: width, height: height)
        .shadow(color: glow ? color.opacity(0.45) : .clear, radius: glow ? 4 : 0)
        .accessibilityLabel(text)
    }
}

/// Dot-matrix reinterpretation of Film Computer's 5-ray spectral mark.
/// First 4 rays glow in crisp monochrome ink; the 5th ray and top-right optical pip
/// shine in singular Nothing Red (#D71921).
struct NothingDotMark: View {
    var pitch: CGFloat = 3.2
    var ink: Color = .white
    var red: Color = NothingPalette.red

    var body: some View {
        Canvas { ctx, _ in
            let cols = 10
            let rows = 8
            let r = pitch * 0.38
            let ghost = ink.opacity(0.11)

            // Draw faint unlit 10x8 hardware matrix bed
            for row in 0..<rows {
                for col in 0..<cols {
                    let cx = (CGFloat(col) + 0.5) * pitch
                    let cy = (CGFloat(row) + 0.5) * pitch
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - r * 0.55, y: cy - r * 0.55, width: r * 1.1, height: r * 1.1)),
                             with: .color(ghost))
                }
            }

            // 5 rising diagonal spectral rays
            let rays: [(Int, Int, Int, Int, Bool)] = [
                (0, 7, 2, 1, false),
                (2, 7, 4, 2, false),
                (4, 7, 6, 3, false),
                (6, 7, 7, 4, false),
                (8, 7, 9, 5, true)
            ]
            for (x0, y0, x1, y1, isRed) in rays {
                let steps = 8
                for s in 0...steps {
                    let t = CGFloat(s) / CGFloat(steps)
                    let gx = Int((CGFloat(x0) + CGFloat(x1 - x0) * t).rounded())
                    let gy = Int((CGFloat(y0) + CGFloat(y1 - y0) * t).rounded())
                    let cx = (CGFloat(gx) + 0.5) * pitch
                    let cy = (CGFloat(gy) + 0.5) * pitch
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                             with: .color(isRed ? red : ink))
                }
            }

            // Signature Nothing Red top-right LED recording pip
            let px = (CGFloat(8) + 0.5) * pitch
            let py = (CGFloat(1) + 0.5) * pitch
            ctx.fill(Path(ellipseIn: CGRect(x: px - r * 1.25, y: py - r * 1.25, width: r * 2.5, height: r * 2.5)),
                     with: .color(red))
        }
        .frame(width: 10 * pitch, height: 8 * pitch)
        .accessibilityHidden(true)
    }
}
