import SwiftUI

private extension LensFilter {
    // D55 through uncompensated glass, adapted to sRGB. See test_slide_glass.
    var finish: (name: String, stops: String, rgb: Int) {
        switch self {
        case .warmLight: ("Light warming", "⅓", 0xF0E9DF)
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

// Only the loose glass is backlit. The lens opening always shows the actual
// developed image, so seating the filter never adds a second color cast.
private struct FilterRing: View {
    let lens: LensFilter
    let seated: Bool

    var body: some View {
        ZStack {
            Circle().fill(lens.glass)
                .overlay {
                    Circle().fill(RadialGradient(colors: [.clear, .black.opacity(0.30)],
                        center: .center, startRadius: 12, endRadius: 22))
                }
                .overlay {
                    Circle().fill(LinearGradient(stops: [
                        .init(color: .white.opacity(0.65), location: 0),
                        .init(color: .clear, location: 0.32),
                        .init(color: .white.opacity(0.38), location: 0.37),
                        .init(color: .clear, location: 0.52)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .padding(3).opacity(seated ? 0 : 1)
            Circle().strokeBorder(.black, lineWidth: 5)
            Circle().strokeBorder(AngularGradient(colors: [
                .gray, .black, .gray, .black, .white.opacity(0.8), .black, .gray
            ], center: .center), lineWidth: 3)
            Circle().strokeBorder(.black.opacity(0.72), style: StrokeStyle(lineWidth: 3, dash: [0.8, 1.3]))
            Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.6)
            Circle().inset(by: 4).strokeBorder(lens.glass.opacity(0.85), lineWidth: 1)
            Capsule().fill(seated ? Color.orange : .white)
                .frame(width: 3, height: 4).frame(maxHeight: .infinity, alignment: .top)
        }
        .shadow(color: .black.opacity(0.7), radius: 2, y: 2)
    }
}

struct SpectralFilters<Proof: View>: View {
    @Binding var mounted: LensFilter?
    @ViewBuilder let proof: Proof
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space
    #if FIELD
    private let accent = Color.orange, silver = Field.silver
    #endif
    @GestureState private var held: (lens: LensFilter, point: CGPoint)?
    private let center = CGPoint(x: 46, y: 46)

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

    private var mount: some View {
        let lens = held?.lens ?? mounted
        return HStack(spacing: 12) {
            ZStack {
                Circle().fill(.black)
                proof.frame(width: 70, height: 70).clipShape(Circle())
                Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1)
                Circle().inset(by: 4).strokeBorder(.white.opacity(0.25),
                    style: StrokeStyle(lineWidth: 3, dash: [1, 3]))
                if let held, inMount(held.point) {
                    Circle().strokeBorder(accent, lineWidth: 2)
                }
            }
            .frame(width: 88, height: 88).padding(2)
            .contentShape(Circle())
            .onTapGesture { seat(nil) }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("SPECTRAL FILTERS").tracking(1.4)
                    .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(silver)
                Text(lens.map { $0.rawValue + "  " + $0.finish.name } ?? "Bare lens")
                    .font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                if let lens {
                    HStack(spacing: 10) {
                        Text(lens.compensation).foregroundStyle(lens.glass)
                        if held == nil {
                            Button("Remove") { seat(nil) }
                                .foregroundStyle(accent)
                                .padding(.horizontal, 6).frame(minHeight: 44)
                                .contentShape(Rectangle()).padding(.vertical, -12)
                                .accessibilityIdentifier("remove-filter")
                        }
                    }
                } else {
                    Text("Tap or drag glass onto the lens").foregroundStyle(silver)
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
            ZStack(alignment: .topLeading) {
                mount
                ForEach(Array(LensFilter.allCases.enumerated()), id: \.element) { index, lens in
                    let slot = CGPoint(x: (CGFloat(index) + 0.5) * pitch, y: 121)
                    let on = mounted == lens
                    let lifted = held.flatMap { $0.lens == lens ? $0.point : nil }
                    let lifting = lifted != nil
                    Button { seat(on ? nil : lens) } label: {
                        VStack(spacing: 5) {
                            Circle().fill(.black.opacity(0.6))
                                .overlay { Circle().strokeBorder(on ? accent : .white.opacity(0.15), lineWidth: 1) }
                                .overlay {
                                    if on { Image(systemName: "checkmark").foregroundStyle(accent) }
                                }.frame(width: 44, height: 44)
                            Text(lens.rawValue).font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(on ? accent : silver)
                        }.frame(width: pitch, height: 66).contentShape(Rectangle())
                    }
                    .accessibilityLabel(lens.rawValue + " " + lens.finish.name + ", " + lens.compensation)
                    .accessibilityIdentifier("filter-" + lens.rawValue)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .help(lens.finish.name + " · " + lens.compensation)
                    .simultaneousGesture(pickup(lens), including: on ? .subviews : .all)
                    .position(x: slot.x, y: slot.y + 10)
                    FilterRing(lens: lens, seated: on && !lifting)
                        .frame(width: 44, height: 44)
                        .scaleEffect(on ? 1.8 : lifting ? 1.3 : 1)
                        .rotationEffect(.degrees(on ? 0 : -38))
                        .position(lifted ?? (on ? center : slot))
                        .animation(reduceMotion || lifting ? nil : .spring(duration: 0.46, bounce: 0.14), value: mounted)
                        .zIndex(lifting ? 3 : on ? 2 : 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .coordinateSpace(name: space)
        }
        .frame(height: 166)
        .buttonStyle(.plain)
        .help("Lab Tech meters before filtration. Exposure compensation is included.")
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
                    picture(previous)
                        .mask {
                            TimelineView(.animation) { clock in
                                let t = min(1, max(0, clock.date.timeIntervalSince(start) / 0.45))
                                let edge = 1.4 * t * t * (3 - 2 * t) - 0.3
                                LinearGradient(colors: [.clear, .white],
                                    startPoint: UnitPoint(x: edge, y: 0.46),
                                    endPoint: UnitPoint(x: edge + 0.2, y: 0.50))
                            }
                        }
                        .allowsHitTesting(false)
                        .task(id: start) {
                            do { try await Task.sleep(for: .milliseconds(460)) } catch { return }
                            self.previous = nil
                        }
                }
            }
            .onChange(of: source) { _, _ in previous = nil; displayed = nil }
            .onChange(of: image, initial: true) { before, after in
                defer { displayed = edit }
                guard !reduceMotion, var old = displayed, edit.lens != old.lens,
                      edit.material == old.material, edit.crop == old.crop else {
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
