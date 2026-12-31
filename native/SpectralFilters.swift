import SwiftUI

struct StockVersionPicker: View {
    let versions: StockVersions
    var isRaw: Bool = true
    let choose: (StockVersion) -> Void

    private func choices(_ items: [StockVersion]) -> some View {
        ForEach(items) { item in
            let blocked = item.requiresRaw && !isRaw && item != versions.current
            Button { choose(item) } label: {
                let suffix = item == versions.releases.first ? " (default)" : (blocked ? " (RAW)" : "")
                let name = item.name + suffix
                if item == versions.current { Label(name, systemImage: "checkmark") }
                else { Text(name) }
            }.disabled(blocked)
        }
    }

    var body: some View {
        if !versions.releases.isEmpty {
            HStack(spacing: 8) {
                Text("Version")
                Spacer()
                Menu {
                    Section { choices(versions.releases) }
                    if !versions.experiments.isEmpty {
                        Section("Experiments") { choices(versions.experiments) }
                    }
                } label: {
                    #if os(iOS)
                    HStack(spacing: 5) {
                        Text(versions.title).lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                    #else
                    Text(versions.title)
                    #endif
                }
                #if os(macOS)
                .menuStyle(.button).fixedSize()
                #else
                .foregroundStyle(accent)
                #endif
                .accessibilityLabel("Stock version")
                .accessibilityValue(versions.title)
                .accessibilityIdentifier("stock-version")
            }
        }
    }
}

struct SlideViewPicker: View {
    @Binding var selection: String
    #if !FIELD
    @Environment(\.opticalLightTable) private var lightTable
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
    #endif

    var body: some View {
        #if os(iOS)
        HStack(spacing: 0) {
            ForEach([("lightbox", "Lightbox"), ("lab_scan", "Lab Scan")], id: \.0) { code, title in
                let active = selection == code
                Button { selection = code } label: {
                    Text(title)
                        .font(.system(size: 15, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? p.ink : p.inkSecondary)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(active ? p.signal : p.line)
                                .frame(height: active ? 2 : 0.5)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        #else
        Picker("Slide view", selection: $selection) {
            Text("Lightbox").tag("lightbox")
            Text("Lab Scan").tag("lab_scan")
        }.labelsHidden().pickerStyle(.segmented)
            .help("Lightbox shows the slide against D50 light. Lab Scan balances the clear film base to white. Both show the same developed film.")
        #endif
    }
}

extension LensFilter {
    // D55 through uncompensated glass, adapted to sRGB. See test_slide_glass.
    var finish: (name: String, stops: String, rgb: Int) {
        switch self {
        case .warmLight: ("Light warming", "⅓", 0xF0E9DF)
        case .warmMed: ("Medium warming", "⅓", 0xECE1D3)
        case .warm: ("Warming", "⅓", 0xEADAC9)
        case .amber: ("Amber conversion", "⅔", 0xFDB47C)
        case .coolLight: ("Light cooling", "⅓", 0xD6DEEA)
        case .cool: ("Cooling", "⅔", 0xC3D1E5)
        case .blue: ("Blue conversion", "2", 0x6998DD)
        }
    }
    var glass: Color {
        let rgb = finish.rgb
        return Color(.sRGB, red: Double(rgb >> 16) / 255,
                     green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    var compensation: String { "+\(finish.stops) " + (self == .blue ? "stops" : "stop") }
}

// Machined matte-anodized filter ring with multi-coated optical glass.
// Only the loose glass is backlit. The lens opening always shows the actual
// developed image, so seating the filter never adds a second color cast.
struct FilterRing: View {
    let lens: LensFilter
    let seated: Bool
    var lifting = false
    var glassOverride: Color? = nil

    #if FIELD
    private let indicator = Field.orange
    #else
    private let indicator = accent
    #endif

    private var tint: Color { glassOverride ?? lens.glass }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let bezel = min(6.2, max(3.6, side * 0.088))
            let aperture = max(4, side - bezel * 2)

            ZStack {
                if !seated {
                    opticalGlass(aperture: aperture)
                        .frame(width: aperture, height: aperture)
                }

                // Precision anodized barrel, subtle anisotropic sheen, and micro-knurling.
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let outerR = side / 2
                    let innerR = max(2, outerR - bezel)
                    let midR = (outerR + innerR) / 2

                    let ringRect = CGRect(x: c.x - midR, y: c.y - midR, width: midR * 2, height: midR * 2)
                    let ringPath = Path(ellipseIn: ringRect)

                    // Base satin black anodized aluminum.
                    ctx.stroke(
                        ringPath,
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(.sRGB, white: 0.21),
                                Color(.sRGB, white: 0.11),
                                Color(.sRGB, white: 0.06)
                            ]),
                            startPoint: CGPoint(x: c.x - outerR, y: c.y - outerR),
                            endPoint: CGPoint(x: c.x + outerR, y: c.y + outerR)
                        ),
                        lineWidth: bezel
                    )

                    // Restrained brushed-metal sheen (avoids harsh chrome banding).
                    ctx.stroke(
                        ringPath,
                        with: .conicGradient(
                            Gradient(colors: [
                                .white.opacity(0.02),
                                .white.opacity(0.11),
                                .black.opacity(0.20),
                                .white.opacity(0.04),
                                .white.opacity(0.13),
                                .black.opacity(0.22),
                                .white.opacity(0.02)
                            ]),
                            center: c,
                            angle: .degrees(-35)
                        ),
                        lineWidth: bezel * 0.86
                    )

                    // Fine radial micro-knurling on the outer shoulder (96-tooth precision ring).
                    let ticks = max(54, min(112, Int((side * 1.35).rounded())))
                    let kInner = midR + bezel * 0.02
                    let kOuter = outerR - 0.75
                    var darkTicks = Path()
                    var lightTicks = Path()
                    for i in 0..<ticks {
                        let a = Double(i) / Double(ticks) * .pi * 2
                        let ca = CGFloat(cos(a)), sa = CGFloat(sin(a))
                        let p0 = CGPoint(x: c.x + ca * kInner, y: c.y + sa * kInner)
                        let p1 = CGPoint(x: c.x + ca * kOuter, y: c.y + sa * kOuter)
                        if i.isMultiple(of: 2) {
                            darkTicks.move(to: p0); darkTicks.addLine(to: p1)
                        } else {
                            lightTicks.move(to: p0); lightTicks.addLine(to: p1)
                        }
                    }
                    ctx.stroke(darkTicks, with: .color(.black.opacity(0.48)), lineWidth: 0.58)
                    ctx.stroke(lightTicks, with: .color(.white.opacity(0.11)), lineWidth: 0.48)

                    // Engraved precision double-bevel inner retaining groove.
                    let outerPath = Path(ellipseIn: CGRect(x: c.x - outerR + 0.35, y: c.y - outerR + 0.35,
                                                           width: (outerR - 0.35) * 2, height: (outerR - 0.35) * 2))
                    ctx.stroke(
                        outerPath,
                        with: .linearGradient(
                            Gradient(colors: [.white.opacity(0.38), .white.opacity(0.10), .white.opacity(0.03)]),
                            startPoint: CGPoint(x: c.x - outerR, y: c.y - outerR),
                            endPoint: CGPoint(x: c.x + outerR, y: c.y + outerR)
                        ),
                        lineWidth: 0.72
                    )

                    // Stepped inner retaining groove.
                    let stepR = innerR + bezel * 0.24
                    ctx.stroke(
                        Path(ellipseIn: CGRect(x: c.x - stepR, y: c.y - stepR, width: stepR * 2, height: stepR * 2)),
                        with: .color(.black.opacity(0.76)),
                        lineWidth: 0.80
                    )

                    // Subtle multi-coated optical glass-edge refraction catch along the inner lip.
                    let lipR = innerR + 0.38
                    ctx.stroke(
                        Path(ellipseIn: CGRect(x: c.x - lipR, y: c.y - lipR, width: lipR * 2, height: lipR * 2)),
                        with: .color(tint.opacity(seated ? 0.72 : 0.48)),
                        lineWidth: seated ? 0.95 : 0.70
                    )
                }
                .allowsHitTesting(false)

                // Recessed 12-o'clock engraved alignment tick (glows Optical Coral when seated).
                Capsule(style: .continuous)
                    .fill(seated ? indicator : Color.white.opacity(lifting ? 0.92 : 0.72))
                    .frame(width: max(1.8, side * 0.034), height: max(2.8, bezel * 0.54))
                    .shadow(color: seated ? indicator.opacity(0.75) : .clear, radius: seated ? 3.2 : 0)
                    .offset(y: -(side / 2 - bezel * 0.48))
            }
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .shadow(color: .black.opacity(lifting ? 0.56 : 0.62), radius: lifting ? 3.5 : 1.4, y: lifting ? 2.5 : 1)
        .shadow(color: .black.opacity(lifting ? 0.55 : 0.34), radius: lifting ? 12 : 5, y: lifting ? 8 : 3)
    }

    private func opticalGlass(aperture: CGFloat) -> some View {
        ZStack {
            Circle().fill(tint)

            // Gentle edge-thickness Beer-Lambert absorption gradient.
            Circle().fill(
                RadialGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black.opacity(0.05), location: 0.62),
                        .init(color: .black.opacity(0.28), location: 1.0)
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: aperture * 0.52
                )
            )

            // Subtle directional optical depth across the glass element.
            Circle().fill(
                LinearGradient(
                    colors: [.white.opacity(0.14), .clear, .black.opacity(0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // Subtle multi-layer anti-reflective coating iridescence glint (Zeiss T* / Leica feel).
            Ellipse()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.66, green: 0.84, blue: 1.0).opacity(0.22), location: 0.0),
                            .init(color: Color(red: 0.72, green: 0.62, blue: 1.0).opacity(0.09), location: 0.45),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: aperture * 0.90, height: aperture * 0.54)
                .rotationEffect(.degrees(-24))
                .offset(x: -aperture * 0.08, y: -aperture * 0.18)

            // Crisp curved meniscus specular sheen (upper-left).
            Ellipse()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.44), location: 0.0),
                            .init(color: .white.opacity(0.11), location: 0.55),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: aperture * 0.82, height: aperture * 0.40)
                .rotationEffect(.degrees(-28))
                .offset(x: -aperture * 0.14, y: -aperture * 0.25)

            // Whisper-soft lower-right internal reflection bounce.
            Circle().fill(
                RadialGradient(
                    colors: [.white.opacity(0.20), .clear],
                    center: UnitPoint(x: 0.78, y: 0.80),
                    startRadius: 0,
                    endRadius: aperture * 0.36
                )
            )

            // Seated inner retaining shadow where the glass meets the anodized lip.
            Circle().strokeBorder(.black.opacity(0.32), lineWidth: 0.95)
        }
        .clipShape(Circle())
    }
}

/// High-fidelity inline Optical Glass Filter Bay for the v3 Optical Instrument rail.
/// Renders physical knurled multi-coated optical glass rings with 1-click bayonet mount
/// (triggering the LensReveal glass sweep) plus instant access to the full Bayonet Lab & Datasheet.
struct OpticalFilterBayInline<Proof: View>: View {
    @Binding var mounted: LensFilter?
    var stockID: String? = nil
    @ViewBuilder let proof: Proof
    @Environment(\.opticalLightTable) private var lightTable
    @State private var showingBayonetLab = false
    @State private var showingDataSheet = false

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("OPTICAL GLASS FILTERS")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .tracking(1.0)
                    .foregroundStyle(p.inkSecondary)
                Spacer(minLength: 4)
                Button {
                    showingBayonetLab = true
                } label: {
                    Text("BAYONET LAB ↗")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(p.ink)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("filter-bayonet-lab")
                .popover(isPresented: $showingBayonetLab) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("OPTICAL BAYONET MOUNT")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .tracking(1.1)
                                .foregroundStyle(FilmIdentity.silver)
                            Spacer()
                            Button("Datasheet ↗") {
                                showingBayonetLab = false
                                showingDataSheet = true
                            }
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(FilmIdentity.signal)
                            .buttonStyle(.plain)
                        }
                        SpectralFilters(mounted: $mounted, stockID: stockID) { proof }
                            .frame(width: 344)
                    }
                    .padding(18)
                    .background(FilmIdentity.panel)
                    .foregroundStyle(.white)
                    .preferredColorScheme(.dark)
                }
                .sheet(isPresented: $showingDataSheet) {
                    FilterDataSheet(initial: mounted ?? .warm, mounted: $mounted, stockID: stockID)
                }
            }

            OpticalFilterSlotsRow(mounted: mounted, lightTable: lightTable) { selected in
                mounted = selected
            }
            .equatable()
        }
    }
}

private struct OpticalFilterSlotsRow: View, Equatable {
    let mounted: LensFilter?
    let lightTable: Bool
    let onSelect: (LensFilter?) -> Void

    private static let quickFilters: [LensFilter] = [.warmLight, .warm, .amber, .blue]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.mounted == rhs.mounted && lhs.lightTable == rhs.lightTable
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 6) {
            bareSlot(p)
            ForEach(Self.quickFilters, id: \.self) { flt in
                filterSlot(flt, palette: p)
            }
        }
    }

    private func bareSlot(_ p: OpticalPalette) -> some View {
        let active = mounted == nil
        return Button {
            if mounted != nil { onSelect(nil) }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.08, green: 0.08, blue: 0.09))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 2.8))
                        .overlay(Circle().inset(by: 3.2).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
                        .frame(width: 30, height: 30)
                }
                Text("Bare")
                    .font(.system(size: 8.5, weight: active ? .semibold : .medium, design: .monospaced))
                    .foregroundStyle(active ? p.ink : p.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(active ? p.elevated : p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(active ? p.invBg : p.line, lineWidth: active ? 1.1 : 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bare lens")
    }

    private func filterSlot(_ flt: LensFilter, palette p: OpticalPalette) -> some View {
        let active = mounted == flt
        return Button {
            onSelect(active ? nil : flt)
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    FilterRing(lens: flt, seated: false, lifting: active)
                        .frame(width: 30, height: 30)
                        .rotationEffect(.degrees(active ? 0 : -22))
                    if active {
                        Capsule(style: .continuous)
                            .fill(p.coral)
                            .frame(width: 2.2, height: 4.5)
                            .shadow(color: p.coral.opacity(0.8), radius: 2.5)
                            .offset(y: -12.8)
                    }
                }
                Text(flt.rawValue)
                    .font(.system(size: 8.5, weight: active ? .semibold : .medium, design: .monospaced))
                    .foregroundStyle(active ? p.ink : p.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(active ? p.elevated : p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(active ? p.invBg : p.line, lineWidth: active ? 1.1 : 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(flt.rawValue + " " + flt.finish.name)
        .accessibilityIdentifier("inline-filter-" + flt.rawValue)
    }
}

/// Physical Kodak Wratten optical contrast glass bay for 81-band Spectral B&W Sheet Films.
/// Renders dyed-glass optical rings (#8 Yellow, #21 Orange, #25 Red, #11 Green) directly on
/// the primary Optical Instrument rail (Mac & iPad) with Rebate-Gold 12-o'clock seated fiducials.
struct BWWrattenBayInline: View {
    @Binding var mounted: BWContrastFilter?
    var stockID: String = "acros100"
    @Environment(\.opticalLightTable) private var lightTable

    private func glassColor(_ flt: BWContrastFilter) -> Color {
        switch flt {
        case .w8:  return Color(red: 0.94, green: 0.82, blue: 0.22)
        case .w21: return Color(red: 0.95, green: 0.50, blue: 0.14)
        case .w25: return Color(red: 0.88, green: 0.22, blue: 0.20)
        case .w11: return Color(red: 0.30, green: 0.74, blue: 0.40)
        }
    }

    private func cutOnLabel(_ flt: BWContrastFilter) -> String {
        switch flt {
        case .w8:  return "480 NM · +1 EV"
        case .w21: return "555 NM · +2 EV"
        case .w25: return "605 NM · +3 EV"
        case .w11: return "530 NM · +2 EV"
        }
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("WRATTEN CONTRAST FILTERS")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .tracking(1.0)
                    .foregroundStyle(p.inkSecondary)
                Spacer(minLength: 4)
                Text(mounted.map { cutOnLabel($0) } ?? "BARE · 0 EV")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .tracking(0.8)
                    .foregroundStyle(mounted != nil ? p.signal : p.inkTertiary)
            }

            HStack(spacing: 6) {
                slot(nil, label: "Bare", palette: p)
                ForEach(BWContrastFilter.allCases) { flt in
                    slot(flt, label: flt.shortTitle, palette: p)
                }
            }
        }
    }

    private func slot(_ flt: BWContrastFilter?, label: String, palette p: OpticalPalette) -> some View {
        let active = mounted == flt
        return Button {
            mounted = active && flt != nil ? nil : flt
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    if let flt {
                        let tint = glassColor(flt)
                        Circle()
                            .fill(RadialGradient(
                                colors: [tint.opacity(0.68), tint.opacity(0.32), Color.black.opacity(0.75)],
                                center: .init(x: 0.35, y: 0.30),
                                startRadius: 1,
                                endRadius: 15
                            ))
                            .overlay(Circle().strokeBorder(Color(white: 0.22), lineWidth: 2.8))
                            .overlay(Circle().inset(by: 3.0).strokeBorder(tint.opacity(0.75), lineWidth: 0.9))
                            .frame(width: 30, height: 30)
                        if active {
                            Capsule(style: .continuous)
                                .fill(p.signal)
                                .frame(width: 2.2, height: 4.5)
                                .shadow(color: p.signal.opacity(0.8), radius: 2.5)
                                .offset(y: -12.8)
                        }
                    } else {
                        Circle()
                            .fill(Color(red: 0.08, green: 0.08, blue: 0.09))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 2.8))
                            .overlay(Circle().inset(by: 3.2).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.7))
                            .frame(width: 30, height: 30)
                    }
                }
                Text(label)
                    .font(.system(size: 8.5, weight: active ? .semibold : .medium, design: .monospaced))
                    .foregroundStyle(active ? p.ink : p.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(active ? p.elevated : p.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(active ? p.invBg : p.line, lineWidth: active ? 1.1 : 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(flt.map { "Wratten filter \($0.title)" } ?? "Bare lens")
        .accessibilityIdentifier("inline-bw-filter-" + (flt?.rawValue ?? "bare"))
    }
}

struct SpectralFilters<Proof: View>: View {
    @Binding var mounted: LensFilter?
    var stockID: String? = nil
    @ViewBuilder let proof: Proof
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.opticalLightTable) private var lightTable
    @Namespace private var space
    @GestureState private var held: (lens: LensFilter, point: CGPoint)?
    @ViewState private var showingSheet = false
    @ViewState private var inspected: LensFilter = .warm
    private let center = CGPoint(x: 46, y: 46)
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }
    private var sig: Color {
        #if FIELD
        return Field.orange
        #else
        return p.signal
        #endif
    }
    private var subInk: Color {
        #if FIELD
        return Field.silver
        #else
        return p.inkSecondary
        #endif
    }
    private var mainInk: Color {
        #if FIELD
        return .white
        #else
        return p.ink
        #endif
    }

    private func inMount(_ point: CGPoint) -> Bool {
        hypot(point.x - center.x, point.y - center.y) < 52
    }

    private func seat(_ lens: LensFilter?) {
        if mounted != lens { mounted = lens }
    }

    private func pickup(_ lens: LensFilter) -> some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .named(space))
            .updating($held) { value, state, _ in state = (lens, value.location) }
            .onEnded { value in
                if inMount(value.location) { seat(lens) }
            }
    }

    private var lensBarrel: some View {
        let targeted = held.map { inMount($0.point) } ?? false
        return ZStack {
            // Satin anodized outer barrel housing.
            Circle().fill(
                LinearGradient(
                    colors: [Color(.sRGB, white: 0.11), Color(.sRGB, white: 0.05), Color(.sRGB, white: 0.025)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // Concentric machined anti-reflection baffle rings.
            Circle().inset(by: 2.2).strokeBorder(.white.opacity(0.065), lineWidth: 0.55)
            Circle().inset(by: 4.8).strokeBorder(.white.opacity(0.095), lineWidth: 0.55)
            Circle().inset(by: 7.2).strokeBorder(.black.opacity(0.85), lineWidth: 0.8)

            // Subtle 12-o'clock bayonet alignment dot (visible when bare).
            Circle()
                .fill(.white.opacity(mounted == nil ? 0.28 : 0))
                .frame(width: 2.4, height: 2.4)
                .offset(y: -39.5)

            // Unobstructed developed proof opening.
            proof
                .frame(width: 70, height: 70)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(.black.opacity(0.72), lineWidth: 0.8)
                }

            // Outer chamfer lip.
            Circle().strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.24), .white.opacity(0.06), .white.opacity(0.03)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.7
            )

            if targeted {
                Circle()
                    .strokeBorder(sig, lineWidth: 1.5)
                    .shadow(color: sig.opacity(0.45), radius: 4)
            }
        }
        .frame(width: 88, height: 88).padding(2)
        .contentShape(Circle())
        .onTapGesture { seat(nil) }
        .accessibilityHidden(true)
    }

    private func sheetButton(for lens: LensFilter?) -> some View {
        Button {
            inspected = lens ?? mounted ?? .warm
            showingSheet = true
        } label: {
            Image(systemName: "doc.text")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(showingSheet ? sig : subInk)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .padding(.vertical, -8)
        .padding(.trailing, -6)
        .accessibilityLabel(lens.map { "Open \($0.rawValue) \($0.finish.name) technical data sheet" }
                            ?? "Open spectral filter technical data sheet")
        .accessibilityIdentifier("filter-datasheet")
        .help("Open technical data sheet")
    }

    private var mount: some View {
        let lens = held?.lens ?? mounted
        return HStack(spacing: 12) {
            lensBarrel
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("SPECTRAL FILTERS").tracking(1.2)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(subInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    sheetButton(for: lens)
                }
                Text(lens.map { $0.rawValue + "  " + $0.finish.name } ?? "Bare lens")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(mainInk)
                    .lineLimit(1).minimumScaleFactor(0.75)
                if let lens {
                    HStack(spacing: 10) {
                        Text(lens.compensation)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(lightTable ? sig : lens.glass)
                        if held == nil {
                            Button("Remove") { seat(nil) }
                                .foregroundStyle(sig)
                                .padding(.horizontal, 6).frame(minHeight: 44)
                                .contentShape(Rectangle()).padding(.vertical, -12)
                                .accessibilityIdentifier("remove-filter")
                        }
                    }
                } else {
                    Text("Tap or drag glass onto the lens").foregroundStyle(subInk)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
        }
        .frame(height: 92)
    }

    var body: some View {
        GeometryReader { geo in
            let pitch = geo.size.width / CGFloat(LensFilter.allCases.count)
            let wellSize = min(44, max(36, pitch - 4))
            ZStack(alignment: .topLeading) {
                mount
                ForEach(Array(LensFilter.allCases.enumerated()), id: \.element) { index, lens in
                    let slot = CGPoint(x: (CGFloat(index) + 0.5) * pitch, y: 121)
                    let on = mounted == lens
                    let lifted = held.flatMap { $0.lens == lens ? $0.point : nil }
                    let lifting = lifted != nil
                    let ringSize: CGFloat = on ? 82 : lifting ? 56 : wellSize

                    Button { seat(on ? nil : lens) } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                Circle().fill(
                                    LinearGradient(
                                        colors: lightTable
                                            ? [Color(red: 0.85, green: 0.84, blue: 0.80), Color(red: 0.90, green: 0.89, blue: 0.86)]
                                            : [Color.black.opacity(0.78), Color(.sRGB, white: 0.06)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                Circle().strokeBorder(
                                    on ? sig.opacity(0.85) : p.lineStrong,
                                    lineWidth: on ? 1.1 : 0.75
                                )
                                if on {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(sig)
                                }
                            }
                            .frame(width: wellSize, height: wellSize)
                            Text(lens.rawValue)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(on ? sig : subInk)
                        }.frame(width: pitch, height: 66).contentShape(Rectangle())
                    }
                    .accessibilityLabel(lens.rawValue + " " + lens.finish.name + ", " + lens.compensation)
                    .accessibilityIdentifier("filter-" + lens.rawValue)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .help(lens.finish.name + " · " + lens.compensation)
                    .simultaneousGesture(pickup(lens), including: on ? .subviews : .all)
                    .position(x: slot.x, y: slot.y + 10)

                    FilterRing(lens: lens, seated: on && !lifting, lifting: lifting)
                        .frame(width: ringSize, height: ringSize)
                        .rotationEffect(.degrees(on ? 0 : -28))
                        .position(lifted ?? (on ? center : slot))
                        .animation(reduceMotion || lifting ? nil : .spring(duration: 0.44, bounce: 0.14), value: mounted)
                        .zIndex(lifting ? 3 : on ? 2 : 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .coordinateSpace(name: space)
        }
        .frame(height: 166)
        .buttonStyle(.plain)
        .help("Lab Tech meters before filtration. Exposure compensation is included.")
        .sheet(isPresented: $showingSheet) {
            FilterDataSheet(initial: inspected, mounted: $mounted, stockID: stockID)
                .environment(\.opticalLightTable, lightTable)
        }
    }
}

// Keep the outgoing proof only while the edge of the glass travels across it.
// A delayed render starts the reveal on arrival. Later refinements update the
// incoming picture without replaying the animation.
struct LensReveal<Frame: Equatable, Picture: View>: View {
    let image: Frame
    let edit: Edit
    let source: String
    @ViewBuilder let picture: (Frame) -> Picture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var displayed: Edit?
    @ViewState private var previous: Frame?
    @ViewState private var start = Date.distantPast

    var body: some View {
        picture(image)
            .overlay {
                if let previous, !reduceMotion {
                    TimelineView(.animation) { clock in
                        let t = min(1, max(0, clock.date.timeIntervalSince(start) / 0.48))
                        let s = t * t * (3 - 2 * t)
                        let edge = 1.42 * s - 0.28
                        ZStack {
                            picture(previous)
                                .mask {
                                    LinearGradient(
                                        colors: [.clear, .white],
                                        startPoint: UnitPoint(x: edge, y: 0.46),
                                        endPoint: UnitPoint(x: edge + 0.18, y: 0.50)
                                    )
                                }
                            // Luminous angled optical glass meniscus edge sweeping across the frame.
                            GeometryReader { geo in
                                let glassTint = edit.lens?.glass ?? Color.white
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: glassTint.opacity(0.22), location: 0.42),
                                        .init(color: Color.white.opacity(0.36), location: 0.52),
                                        .init(color: .clear, location: 1.0)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: max(36, geo.size.width * 0.085), height: geo.size.height * 1.24)
                                .rotationEffect(.degrees(-4.5))
                                .position(x: geo.size.width * CGFloat(edge + 0.09), y: geo.size.height * 0.5)
                                .opacity(sin(t * .pi))
                            }
                        }
                    }
                    .allowsHitTesting(false)
                    .task(id: start) {
                        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                        self.previous = nil
                    }
                }
            }
            .onChange(of: source) { _, _ in previous = nil; displayed = nil }
            .onChange(of: image, initial: true) { before, after in
                defer { displayed = edit }
                guard !reduceMotion, var old = displayed, edit.lens != old.lens,
                      edit.material == old.material, edit.crop == old.crop, edit.geometry == old.geometry else {
                    if edit != displayed { previous = nil }
                    return
                }
                old.lens = edit.lens
                guard old == edit, before != after else { previous = nil; return }
                previous = before
                start = Date()
            }
    }
}
