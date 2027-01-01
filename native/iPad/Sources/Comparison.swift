import SwiftUI

struct Wipe: View {
    let session: Session
    let layout: Layout
    @Environment(\.opticalLightTable) private var lightTable
    @State private var split = 0.5
    @State private var comparison = 0
    private var compareLab: Bool { comparison == 1 }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let manual = session.printView(edit: withAssist(false))
        let left = compareLab ? manual : session.printView(edit: withAssist(false, neutral: true))
        let right = compareLab ? session.printView(edit: withAssist(true)) : session.printView()
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                if comparison == 2 {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 12) {
                            ForEach(0..<2, id: \.self) { col in
                                let edit = withAssist(row == 1, neutral: col == 0)
                                VStack(spacing: 6) {
                                    session.printView(edit: edit).aspectRatio(left.aspect, contentMode: .fit)
                                    Text((row == 1 ? "ASSISTED · " : "") + (col == 0 ? "NATURAL" : session.filmName.uppercased()))
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .tracking(0.9)
                                        .foregroundStyle(Color.white.opacity(0.65))
                                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                } else {
                    GeometryReader { proxy in
                        let size = Viewport(size: proxy.size, aspect: left.aspect).fitted
                        ZStack(alignment: .leading) {
                            right
                            left.mask(alignment: .leading) { Rectangle().frame(width: size.width * split) }
                            Rectangle().fill(.white).frame(width: 1.5).offset(x: size.width * split - 0.75)
                            Image(systemName: "arrow.left.and.right")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(.black.opacity(0.76), in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 1.3))
                                .offset(x: size.width * split - 22)
                        }
                        .frame(width: size.width, height: size.height)
                        .overlay { OpticalPhotoFiducials().padding(-8) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { split = min(1, max(0, $0.location.x / size.width)) })
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Comparison divider")
                        .accessibilityValue("\(Int(split * 100)) percent")
                        .accessibilityAdjustableAction { direction in
                            split = min(1, max(0, split + (direction == .increment ? 0.05 : -0.05)))
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    HStack {
                        Text((compareLab ? "Lab off" : "Natural").uppercased())
                        Spacer()
                        Text((compareLab ? "Lab on" : session.filmName).uppercased()).fontWeight(.semibold).foregroundStyle(.white)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .tracking(1.0)
                    .foregroundStyle(Color.white.opacity(0.62))
                }
            }
            .padding(.horizontal, layout.margin).padding(.vertical, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.photoWell)

            OpticalHairline()
            HStack {
                Spacer()
                ChoiceBar(items: [("Film", 0), ("Lab Tech", 1), ("Four up", 2)], selected: $comparison, navigation: true)
                Spacer()
            }
            .padding(.vertical, 8)
            .background(p.rail)
        }
    }

    func withAssist(_ enabled: Bool, neutral: Bool = false) -> Edit {
        var edit = session.live
        if neutral, let index = session.frame.stocks.firstIndex(where: { $0.id == "natural" })
            ?? session.frame.stocks.firstIndex(where: { $0.id == "neutral" }) {
            edit.index = index
            edit.virtual = nil
            edit.stockVariant = nil
            edit.frozen = nil
        }
        if edit.assisted != enabled { edit.frozen = nil }
        edit.assisted = enabled
        return edit
    }
}

struct Strips: View {
    let session: Session
    let layout: Layout
    @Binding var mode: Mode
    @Environment(\.opticalLightTable) private var lightTable
    @State private var interval = 0.5

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let portrait = layout.size.height > layout.width
        let vertical = portrait && session.printView().aspect > 1
        let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 10))
        let base = session.edit.offset(.exposure)
        let center = base < -3 + interval ? 0 : (base > 3 - interval ? 2 : 1)
        VStack(spacing: 0) {
            VStack(spacing: 18) {
                Text("SELECT A FRAME TO APPLY ITS EXPOSURE")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(Color.white.opacity(0.62))
                arrangement {
                    ForEach(0..<3, id: \.self) { i in
                        let delta = interval * Double(i - center)
                        let trial = session.variant(base + delta, axis: .exposure)
                        Button {
                            session.activate(.exposure)
                            if delta != 0 { session.nudge(delta) }
                            mode = .develop
                        } label: {
                            VStack(spacing: 10) {
                                trial.aspectRatio(trial.aspect, contentMode: .fit)
                                    .overlay { if delta == 0 { ProofOutline() } }
                                Text(delta == 0 ? "Current" : Control.exposure.label(delta, unit: true))
                                    .font(.system(size: layout.compact ? 13 : 16, weight: .medium, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(delta == 0 ? p.coral : .white)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        }.accessibilityIdentifier("trial-\(i)")
                    }
                }
            }
            .padding(.horizontal, layout.margin).padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.photoWell)

            OpticalHairline()
            HStack {
                Spacer()
                ChoiceBar(items: [("⅓ EV", 1.0 / 3), ("½ EV", 0.5), ("1 EV", 1.0)], selected: $interval)
                Spacer()
            }
            .padding(.vertical, 8)
            .background(p.rail)
        }
    }
}

private struct ChoiceBar<Value: Hashable>: View {
    let items: [(String, Value)]
    @Binding var selected: Value
    var navigation = false
    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        HStack(spacing: 0) {
            ForEach(items, id: \.1) { title, value in
                Button { selected = value } label: {
                    Text(title).font(.system(size: 15, weight: selected == value ? .semibold : .regular))
                        .foregroundStyle(selected == value ? p.ink : p.inkSecondary)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if navigation && selected == value {
                                NavigationRule()
                            } else {
                                Rectangle().fill(selected == value ? p.coral : p.line)
                                    .frame(height: selected == value ? 2 : 0.5)
                            }
                        }
                }.accessibilityAddTraits(selected == value ? .isSelected : [])
            }
        }.frame(maxWidth: 276)
    }
}
