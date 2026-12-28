import SwiftUI

// MARK: - Nothing Design Language Tokens (Obsidian OLED + Chalk Matte White)

enum NothingSurfaceMode: String, CaseIterable {
    case obsidian = "OBSIDIAN"
    case chalk = "CHALK"
}

struct NothingTheme {
    let mode: NothingSurfaceMode

    var isDark: Bool { mode == .obsidian }

    // Singular chromatic accent — exact Nothing crimson red
    var red: Color { NothingPalette.red }

    // Outer hardware chassis canvas
    var canvas: Color {
        isDark ? Color(red: 0.0, green: 0.0, blue: 0.0)
               : Color(red: 0.918, green: 0.918, blue: 0.902)
    }

    // Smoked polycarbonate / matte ceramic Bento module background
    var module: Color {
        isDark ? Color(red: 0.067, green: 0.071, blue: 0.078)
               : Color(red: 0.969, green: 0.969, blue: 0.957)
    }

    // Elevated pill / inset control well
    var elevated: Color {
        isDark ? Color(red: 0.106, green: 0.112, blue: 0.125)
               : Color(red: 0.878, green: 0.878, blue: 0.859)
    }

    // Recessed OLED readout / optical viewfinder glass (always neutral dark for accurate color judgment)
    var viewfinder: Color {
        Color(red: 0.028, green: 0.029, blue: 0.032)
    }

    var oledWell: Color {
        isDark ? Color(red: 0.035, green: 0.037, blue: 0.043)
               : Color(red: 0.086, green: 0.090, blue: 0.098)
    }

    // Primary / Secondary / Technical inks
    var ink: Color {
        isDark ? Color(red: 0.953, green: 0.953, blue: 0.941)
               : Color(red: 0.067, green: 0.071, blue: 0.078)
    }

    var muted: Color {
        isDark ? Color(red: 0.565, green: 0.580, blue: 0.612)
               : Color(red: 0.392, green: 0.404, blue: 0.431)
    }

    var dim: Color {
        isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.26)
    }

    var border: Color {
        isDark ? Color.white.opacity(0.115) : Color.black.opacity(0.125)
    }

    var borderStrong: Color {
        isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.26)
    }

    var traceInk: Color {
        isDark ? Color.white.opacity(0.042) : Color.black.opacity(0.055)
    }

    var dotGrid: Color {
        isDark ? Color.white.opacity(0.055) : Color.black.opacity(0.075)
    }

    var invertedBg: Color {
        isDark ? Color(red: 0.949, green: 0.949, blue: 0.937)
               : Color(red: 0.075, green: 0.078, blue: 0.086)
    }

    var invertedInk: Color {
        isDark ? Color(red: 0.04, green: 0.04, blue: 0.045)
               : Color(red: 0.96, green: 0.96, blue: 0.95)
    }
}

enum NothingPalette {
    static let red = Color(red: 0.843, green: 0.098, blue: 0.129)     // #D71921
    static let redLED = Color(red: 1.0, green: 0.21, blue: 0.24)      // Luminous OLED LED crimson
    static let redGlow = Color(red: 0.96, green: 0.16, blue: 0.19)
    static let mono9 = Font.system(size: 9.5, weight: .semibold, design: .monospaced)
    static let mono10 = Font.system(size: 10.5, weight: .medium, design: .monospaced)
    static let mono11 = Font.system(size: 11.5, weight: .medium, design: .monospaced)
    static let mono13 = Font.system(size: 13, weight: .medium, design: .monospaced)
    static let sans12 = Font.system(size: 12.5, weight: .medium)
    static let sans13 = Font.system(size: 13.5, weight: .medium)
    static let sans15 = Font.system(size: 15, weight: .semibold)
}

// MARK: - Exposed Hardware Traces & Micro-Dot Substrate (Chrome only — NEVER crosses the photo)

struct NothingExposedSubstrate: View {
    let theme: NothingTheme
    var showTraces: Bool = true

    var body: some View {
        Canvas { ctx, size in
            // Subtle architectural dot grid
            let step: CGFloat = 12
            let dotR: CGFloat = 0.7
            var y: CGFloat = 6
            while y < size.height {
                var x: CGFloat = 6
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2)),
                             with: .color(theme.dotGrid))
                    x += step
                }
                y += step
            }

            guard showTraces else { return }
            // Exposed Nothing-style geometric optical bus traces & circular coil arcs
            var traces = Path()
            let midY = size.height * 0.5
            traces.move(to: CGPoint(x: 18, y: 18))
            traces.addLine(to: CGPoint(x: 72, y: 18))
            traces.addLine(to: CGPoint(x: 92, y: 38))
            traces.addLine(to: CGPoint(x: size.width - 96, y: 38))
            traces.addLine(to: CGPoint(x: size.width - 76, y: 18))
            traces.addLine(to: CGPoint(x: size.width - 18, y: 18))

            traces.move(to: CGPoint(x: 24, y: size.height - 20))
            traces.addLine(to: CGPoint(x: size.width * 0.35, y: size.height - 20))
            traces.addLine(to: CGPoint(x: size.width * 0.35 + 18, y: midY + 12))
            ctx.stroke(traces, with: .color(theme.traceInk), lineWidth: 1)

            // Subtle circular optical coil ring in right corner (homage to Nothing Phone transparent back)
            let ringR = min(size.height * 0.42, 74)
            let ringCenter = CGPoint(x: size.width - ringR - 22, y: size.height * 0.52)
            let ringRect = CGRect(x: ringCenter.x - ringR, y: ringCenter.y - ringR, width: ringR * 2, height: ringR * 2)
            ctx.stroke(Path(ellipseIn: ringRect), with: .color(theme.traceInk), lineWidth: 1)
            let innerRect = ringRect.insetBy(dx: 10, dy: 10)
            ctx.stroke(Path(ellipseIn: innerRect), with: .color(theme.traceInk), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Modular Nothing OS Bento container with crisp 1 pt border and optional exposed hardware screw fiducials.
struct NothingBentoCard<Content: View>: View {
    let theme: NothingTheme
    var cornerRadius: CGFloat = 18
    var showScrews: Bool = false
    var showTraces: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(theme.module)
            if showTraces {
                NothingExposedSubstrate(theme: theme, showTraces: true)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
            content()
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(theme.border, lineWidth: 1)
        }
        .overlay {
            if showScrews {
                NothingCornerScrews(theme: theme)
                    .padding(9)
            }
        }
    }
}

struct NothingCornerScrews: View {
    let theme: NothingTheme
    var body: some View {
        VStack {
            HStack { screw; Spacer(); screw }
            Spacer()
            HStack { screw; Spacer(); screw }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private var screw: some View {
        ZStack {
            Circle().strokeBorder(theme.borderStrong, lineWidth: 0.75)
            Rectangle().fill(theme.borderStrong).frame(width: 3.5, height: 0.6).rotationEffect(.degrees(-45))
        }
        .frame(width: 5.5, height: 5.5)
        .opacity(0.6)
    }
}

struct NothingMicroTag: View {
    let text: String
    let theme: NothingTheme
    var active: Bool = false

    var body: some View {
        Text(text.uppercased())
            .font(NothingPalette.mono9)
            .tracking(1.15)
            .foregroundStyle(active ? theme.red : theme.muted)
            .lineLimit(1)
    }
}
