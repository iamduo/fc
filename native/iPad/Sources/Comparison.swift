import SwiftUI

struct Wipe: View {
    let session: Session
    let layout: Layout
    @State private var split = 0.5
    @State private var comparison = 0
    private var compareLab: Bool { comparison == 1 }

    var body: some View {
        let manual = session.printView(edit: withAssist(false))
        let left = compareLab ? manual : session.printView(edit: withAssist(false, neutral: true))
        let right = compareLab ? session.printView(edit: withAssist(true)) : session.printView()
        VStack(spacing: 12) {
            if comparison == 2 {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 12) {
                        ForEach(0..<2, id: \.self) { col in
                            let edit = withAssist(row == 1, neutral: col == 0)
                            VStack {
                                session.printView(edit: edit).aspectRatio(left.aspect, contentMode: .fit)
                                Text((row == 1 ? "Assisted · " : "") + (col == 0 ? "Neutral" : session.filmName))
                                    .font(.caption).foregroundStyle(Color.silver)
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
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.76), in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 1.3))
                            .offset(x: size.width * split - 22)
                    }
                    .frame(width: size.width, height: size.height)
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
                    Text(compareLab ? "Lab off" : "Neutral")
                    Spacer()
                    Text(compareLab ? "Lab on" : session.filmName).fontWeight(.semibold)
                }.font(.system(size: 15)).foregroundStyle(Color.silver)
            }
            ChoiceBar(items: [("Film", 0), ("Lab Tech", 1), ("Four up", 2)], selected: $comparison, navigation: true)
        }.padding(.horizontal, layout.margin).padding(.vertical, 18)
    }

    func withAssist(_ enabled: Bool, neutral: Bool = false) -> Edit {
        var edit = session.live
        if neutral, let index = session.frame.stocks.firstIndex(where: { $0.id == "neutral" }) {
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
    @State private var interval = 0.5

    var body: some View {
        let portrait = layout.size.height > layout.width
        let vertical = portrait && session.printView().aspect > 1
        let arrangement = vertical ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 10))
        let base = session.edit.offset(.exposure)
        let center = base < -3 + interval ? 0 : (base > 3 - interval ? 2 : 1)
        VStack(spacing: 18) {
            Text("Select a frame to apply its exposure.").font(.subheadline).foregroundStyle(Color.silver)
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
                                .font(.system(size: layout.compact ? 13 : 17, weight: .medium).monospacedDigit())
                                .foregroundStyle(delta == 0 ? Color.marker : .white)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                    }.accessibilityIdentifier("trial-\(i)")
                }
            }
            ChoiceBar(items: [("⅓ EV", 1.0 / 3), ("½ EV", 0.5), ("1 EV", 1.0)], selected: $interval)
        }.padding(.horizontal, layout.margin).padding(.vertical, 24)
    }
}

private struct ChoiceBar<Value: Hashable>: View {
    let items: [(String, Value)]
    @Binding var selected: Value
    var navigation = false
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.1) { title, value in
                Button { selected = value } label: {
                    Text(title).font(.system(size: 15, weight: selected == value ? .semibold : .regular))
                        .foregroundStyle(selected == value ? Color.white : .silver)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if navigation && selected == value {
                                NavigationRule()
                            } else {
                                Rectangle().fill(selected == value ? Color.marker : .rule)
                                    .frame(height: selected == value ? 2 : 0.5)
                            }
                        }
                }.accessibilityAddTraits(selected == value ? .isSelected : [])
            }
        }.frame(maxWidth: 276)
    }
}
