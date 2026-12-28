import SwiftUI

// MARK: - Teenage Engineering Industrial Design Tokens (Field Aluminum + OP-XY Stealth)

enum TEChassisFinish: String, CaseIterable {
    case field = "field"
    case stealth = "stealth"
}

enum TEColors {
    // Iconic OP-1 / OP-1 Field 4-Encoder Color System
    static let orange = Color(red: 0.949, green: 0.329, blue: 0.133)    // #F25422 Signal Vermilion
    static let blue   = Color(red: 0.243, green: 0.604, blue: 0.839)    // #3E9AD6 Sky Encoder Blue
    static let green  = Color(red: 0.416, green: 0.718, blue: 0.420)    // #6AB76B Field Ochre-Green
    static let bone   = Color(red: 0.922, green: 0.914, blue: 0.890)    // #EBE9E3 Warm Cap Bone
    static let ochre  = Color(red: 0.918, green: 0.678, blue: 0.220)    // #EAAD38 Accent Ochre

    // Optical OLED Void
    static let oledVoid = Color(red: 0.032, green: 0.035, blue: 0.042)  // #08090B
    static let oledGrid = Color.white.opacity(0.085)
    static let oledInk  = Color(red: 0.945, green: 0.945, blue: 0.935)
    static let oledDim  = Color(red: 0.56, green: 0.58, blue: 0.62)
}

struct TETheme {
    let finish: TEChassisFinish
    var isStealth: Bool { finish == .stealth }

    // Anodized CNC aluminum face gradient
    var chassisColors: [Color] {
        if isStealth {
            return [
                Color(red: 0.145, green: 0.149, blue: 0.161),
                Color(red: 0.114, green: 0.118, blue: 0.129),
                Color(red: 0.094, green: 0.098, blue: 0.106)
            ]
        } else {
            return [
                Color(red: 0.914, green: 0.910, blue: 0.894),
                Color(red: 0.882, green: 0.878, blue: 0.863),
                Color(red: 0.847, green: 0.843, blue: 0.827)
            ]
        }
    }

    var chassisBase: Color {
        isStealth ? Color(red: 0.118, green: 0.122, blue: 0.133)
                  : Color(red: 0.886, green: 0.882, blue: 0.867)
    }

    // Milled keycap pocket / recessed well
    var well: Color {
        isStealth ? Color(red: 0.067, green: 0.071, blue: 0.078)
                  : Color(red: 0.776, green: 0.773, blue: 0.753)
    }

    // Tactile keycap body
    var keyTop: Color {
        isStealth ? Color(red: 0.204, green: 0.212, blue: 0.231)
                  : Color(red: 0.953, green: 0.949, blue: 0.933)
    }

    var keyBottom: Color {
        isStealth ? Color(red: 0.145, green: 0.149, blue: 0.165)
                  : Color(red: 0.863, green: 0.859, blue: 0.839)
    }

    // Silkscreen inks on anodized metal (Teenage Engineering lowercase Helvetica aesthetic)
    var ink: Color {
        isStealth ? Color(red: 0.918, green: 0.914, blue: 0.898)
                  : Color(red: 0.094, green: 0.098, blue: 0.106)
    }

    var secondary: Color {
        isStealth ? Color(red: 0.565, green: 0.580, blue: 0.612)
                  : Color(red: 0.365, green: 0.373, blue: 0.392)
    }

    var grooveDark: Color {
        isStealth ? Color.black.opacity(0.65) : Color.black.opacity(0.16)
    }

    var grooveLight: Color {
        isStealth ? Color.white.opacity(0.08) : Color.white.opacity(0.88)
    }

    var cardFill: Color {
        isStealth ? Color(red: 0.138, green: 0.142, blue: 0.155)
                  : Color(red: 0.922, green: 0.918, blue: 0.902)
    }
}

enum TEType {
    // Authentic Teenage Engineering silkscreen typography: clean Helvetica Neue + crisp monospaced telemetry
    static func silk(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .custom("Helvetica Neue", size: size).weight(weight)
    }
    static func data(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Micro-Blasted Anodized Aluminum CNC Chassis Surface

struct TEChassisFace: View {
    let theme: TETheme

    // Stationary deterministic bead-blast micro-texture (applied ONLY to the metal frame, NEVER over the photo)
    private static let beadBlast: CGImage? = {
        let side = 256
        var s: UInt32 = 4219
        let bytes = Data((0..<side * side).map { _ -> UInt8 in
            s = 1664525 &* s &+ 1013904223
            return UInt8(s >> 24)
        })
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: [], provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }()

    var body: some View {
        LinearGradient(colors: theme.chassisColors, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                if let tex = Self.beadBlast {
                    Image(decorative: tex, scale: 2)
                        .resizable(resizingMode: .tile)
                        .interpolation(.none)
                        .opacity(theme.isStealth ? 0.032 : 0.042)
                }
            }
            .overlay(alignment: .top) {
                Rectangle().fill(theme.grooveLight).frame(height: 1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Recessed machined seam separating CNC chassis sections.
struct TEMilledSeam: View {
    let theme: TETheme
    var vertical: Bool = true

    var body: some View {
        if vertical {
            HStack(spacing: 0) {
                Rectangle().fill(theme.grooveDark).frame(width: 1)
                Rectangle().fill(theme.grooveLight).frame(width: 1)
            }
        } else {
            VStack(spacing: 0) {
                Rectangle().fill(theme.grooveDark).frame(height: 1)
                Rectangle().fill(theme.grooveLight).frame(height: 1)
            }
        }
    }
}

/// Authentic chamfered CNC Torx/Hex chassis fastener.
struct TEHexScrew: View {
    let theme: TETheme
    var size: CGFloat = 8

    var body: some View {
        ZStack {
            Circle()
                .fill(theme.well)
                .overlay(Circle().strokeBorder(theme.grooveLight, lineWidth: 0.6))
            Circle()
                .fill(LinearGradient(colors: [theme.keyTop, theme.keyBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(1.2)
            Image(systemName: "hexagon.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(theme.grooveDark)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Recessed dark OLED glass housing with milled inner bezel and bottom catchlight.
struct TEOLEDFrame<Content: View>: View {
    let theme: TETheme
    var cornerRadius: CGFloat = 12
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(TEColors.oledVoid)
            content()
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.black.opacity(0.85), lineWidth: 1.5)
        }
        .shadow(color: theme.grooveLight, radius: 0.5, y: 1)
        .shadow(color: Color.black.opacity(theme.isStealth ? 0.55 : 0.28), radius: 1.5, y: -1)
    }
}
