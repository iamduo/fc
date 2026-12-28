import SwiftUI

// MARK: - Iconic OP-1 / OP-1 Field Tactile Keycap (Circular Concave Cap in Square Recessed Pocket)

struct TEKeycap: View {
    let icon: String?
    let label: String
    let active: Bool
    let theme: TETheme
    var width: CGFloat = 54
    var height: CGFloat = 34
    var showLED: Bool = true
    var ledColor: Color = TEColors.orange
    var accentFill: Color? = nil
    var disabled: Bool = false
    let action: () -> Void

    @SwiftUI.State private var pressed = false

    var body: some View {
        Button {
            action()
        } label: {
            VStack(spacing: 4) {
                if showLED {
                    // Drilled micro LED pinhole right above the keycap
                    Circle()
                        .fill(active ? ledColor : theme.well)
                        .overlay(Circle().strokeBorder(theme.grooveDark, lineWidth: 0.6))
                        .shadow(color: active ? ledColor.opacity(0.75) : .clear, radius: 3.5)
                        .frame(width: 4.5, height: 4.5)
                }

                // Square machined recessed keywell containing soft pill/circular matte keycap
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.well)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(theme.grooveDark, lineWidth: 0.8)
                        )
                        .shadow(color: theme.grooveLight, radius: 0.4, y: 0.8)

                    let topCol = accentFill ?? theme.keyTop
                    let botCol = accentFill != nil ? accentFill!.opacity(0.84) : theme.keyBottom

                    RoundedRectangle(cornerRadius: min(height * 0.44, 14), style: .continuous)
                        .fill(LinearGradient(colors: [topCol, botCol], startPoint: .top, endPoint: .bottom))
                        .overlay {
                            RoundedRectangle(cornerRadius: min(height * 0.44, 14), style: .continuous)
                                .strokeBorder(Color.white.opacity(theme.isStealth ? 0.14 : 0.72), lineWidth: 0.75)
                        }
                        .shadow(color: Color.black.opacity(theme.isStealth ? 0.55 : 0.25), radius: 1.4, y: 1.5)
                        .padding(2.5)

                    // Subtle concave center dish highlight
                    HStack(spacing: 4) {
                        if let icon {
                            Image(systemName: icon)
                                .font(.system(size: 11, weight: .medium))
                        }
                        if !label.isEmpty {
                            Text(label.lowercased())
                                .font(TEType.silk(11, weight: active ? .semibold : .medium))
                                .tracking(-0.1)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(accentFill != nil ? Color.white : (active ? theme.ink : theme.secondary))
                }
                .frame(width: width, height: height)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.36 : 1)
        .accessibilityLabel(label.isEmpty ? (icon ?? "key") : label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

// MARK: - Iconic Teenage Engineering Color-Coded Rotary Encoder (OP-1 / OP-1 Field Signature!)

struct TEColorEncoder: View {
    let title: String
    let valueText: String
    let capColor: Color
    let fraction: Double // 0.0 ... 1.0 mapped across 270 deg travel
    let isModified: Bool
    let isLocked: Bool
    let theme: TETheme
    var diameter: CGFloat = 58
    let onDelta: (_ normalizedDelta: Double) -> Void
    let onReset: () -> Void
    var onToggleLock: (() -> Void)? = nil

    @SwiftUI.State private var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var angleDegrees: Double {
        let clamped = min(1.0, max(0.0, fraction))
        return -135.0 + clamped * 270.0
    }

    private var isLightCap: Bool {
        capColor == TEColors.bone
    }

    var body: some View {
        VStack(spacing: 5) {
            // Color dot + lowercase silkscreen label + optional tiny lock indicator
            HStack(spacing: 4) {
                Circle()
                    .fill(capColor)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.22), lineWidth: 0.6))
                    .frame(width: 6.5, height: 6.5)
                Text(title.lowercased())
                    .font(TEType.silk(11, weight: .medium))
                    .foregroundStyle(theme.ink)
                    .lineLimit(1)
                if let onToggleLock {
                    Button(action: onToggleLock) {
                        Image(systemName: isLocked ? "lock.fill" : "lock.open")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(isLocked ? TEColors.orange : theme.secondary.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help(isLocked ? "Unlock \(title)" : "Lock \(title)")
                }
            }

            // Machined Encoder Assembly
            ZStack {
                // Radial 21-tick engraved collar on the aluminum chassis
                Canvas { ctx, size in
                    ctx.translateBy(x: size.width / 2, y: size.height / 2)
                    ctx.rotate(by: .degrees(-135))
                    let ticks = 20
                    let rOuter = size.width * 0.49
                    for i in 0...ticks {
                        let major = i % 5 == 0
                        let len: CGFloat = major ? 5.0 : 2.8
                        let w: CGFloat = major ? 1.15 : 0.85
                        let isZeroTick = i == ticks / 2
                        let col: Color = isZeroTick ? TEColors.orange : (major ? theme.ink.opacity(0.72) : theme.secondary.opacity(0.45))
                        ctx.fill(Path(CGRect(x: -w / 2, y: -rOuter, width: w, height: len)), with: .color(col))
                        ctx.rotate(by: .degrees(270.0 / Double(ticks)))
                    }
                }
                .frame(width: diameter + 18, height: diameter + 18)

                // Recessed circular pocket
                Circle()
                    .fill(theme.well)
                    .frame(width: diameter + 4, height: diameter + 4)
                    .shadow(color: theme.grooveLight, radius: 0.5, y: 1)

                // Outer machined aluminum / graphite base skirt
                Circle()
                    .fill(LinearGradient(
                        colors: theme.isStealth ? [Color(white: 0.24), Color(white: 0.11)] : [Color(white: 0.42), Color(white: 0.18)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: diameter, height: diameter)
                    .shadow(color: Color.black.opacity(active ? 0.50 : 0.34), radius: active ? 5 : 3.5, y: active ? 4 : 3)

                // Subtle knurled grip flutes rotating with the encoder
                Canvas { ctx, size in
                    ctx.translateBy(x: size.width / 2, y: size.height / 2)
                    let flutes = 48
                    let r = size.width * 0.49
                    for _ in 0..<flutes {
                        ctx.fill(Path(CGRect(x: -0.5, y: -r, width: 1.0, height: 4.5)),
                                 with: .color(Color.black.opacity(0.35)))
                        ctx.rotate(by: .degrees(360.0 / Double(flutes)))
                    }
                }
                .frame(width: diameter, height: diameter)
                .rotationEffect(.degrees(angleDegrees))

                // Iconic Colored Anodized Encoder Cap (TE OP-1 signature!)
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                capColor.opacity(1.0),
                                capColor.opacity(0.86)
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        // Top-left studio rim sheen
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(isLightCap ? 0.92 : 0.52), Color.black.opacity(0.32)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    }
                    .frame(width: diameter - 8, height: diameter - 8)
                    .offset(y: -1)

                // Recessed inner concave finger dish
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.black.opacity(isLightCap ? 0.08 : 0.16), Color.clear],
                            center: .center, startRadius: 0, endRadius: diameter * 0.28
                        )
                    )
                    .frame(width: diameter - 20, height: diameter - 20)
                    .offset(y: -1)

                // Crisp radial indicator pointer notch
                Capsule()
                    .fill(isLightCap ? Color(white: 0.14) : Color.white.opacity(0.95))
                    .frame(width: 2.8, height: diameter * 0.22)
                    .offset(y: -(diameter * 0.25))
                    .rotationEffect(.degrees(angleDegrees))
                    .offset(y: -1)
            }
            .frame(width: diameter + 18, height: diameter + 18)
            .overlay {
                RelativeWheelArea(
                    onDelta: { px, _ in
                        onDelta(px / 220.0)
                    },
                    onReset: {
                        FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
                        onReset()
                    },
                    onActiveChange: { active = $0 }
                )
            }
            .help("Drag or scroll to adjust \(title). Shift-drag for fine precision. Double-click to reset.")

            // Crisp monospaced readout pill underneath
            Text(valueText)
                .font(TEType.data(10.5, weight: isModified ? .bold : .medium))
                .foregroundStyle(isModified ? theme.ink : theme.secondary)
                .lineLimit(1)
        }
        .frame(width: diameter + 24)
    }
}

// MARK: - TP-7 Inspired Motorized 35mm Film Reel / Stock Badge

struct TEReelBadge: View {
    let stock: ArtStock
    let isSpinning: Bool
    let theme: TETheme
    var size: CGFloat = 68

    var body: some View {
        ZStack {
            // Recessed circular anodized bay
            Circle()
                .fill(theme.well)
                .shadow(color: theme.grooveLight, radius: 0.5, y: 1)

            // Colored emulsion tape disc
            Circle()
                .fill(stock.shell)
                .padding(3.5)

            // Diagonal TE geometric stripe across lower third of disc
            Canvas { ctx, sz in
                let rect = CGRect(origin: .zero, size: sz).insetBy(dx: 4, dy: 4)
                ctx.clip(to: Path(ellipseIn: rect))
                let y0 = sz.height * 0.64
                ctx.fill(Path(CGRect(x: 0, y: y0, width: sz.width, height: sz.height - y0)),
                         with: .color(stock.stripe))
                // Machined concentric tape grooves
                ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 4, dy: 4)),
                           with: .color(Color.black.opacity(0.14)), lineWidth: 0.8)
            }

            // TP-7 style central CNC aluminum 3-spoke optical hub
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.74)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 0.9))
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .fill(Color(white: 0.22))
                        .frame(width: 2.2, height: size * 0.14)
                        .offset(y: -size * 0.11)
                        .rotationEffect(.degrees(Double(i) * 120 + (isSpinning ? 45 : 0)))
                }
                Circle()
                    .fill(Color(white: 0.14))
                    .frame(width: size * 0.14, height: size * 0.14)
            }
            .frame(width: size * 0.42, height: size * 0.42)
            .shadow(color: .black.opacity(0.28), radius: 2, y: 1)

            // Crisp top ISO stamp
            VStack {
                Text(stock.index)
                    .font(TEType.silk(size * 0.165, weight: .bold))
                    .foregroundStyle(Color(white: 0.10))
                    .padding(.top, size * 0.10)
                Spacer()
            }
        }
        .frame(width: size, height: size)
    }
}
