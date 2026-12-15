import SwiftUI

// Slide one magnifier across all three previews. Keep the labels attached to
// their pictures, including when a tall window leaves space above and below.
struct FieldStrips: View {
    let items: [ProofItem]
    @ObservedObject var m: Studio
    @State private var point: UnitPoint?
    @State private var magnify = false

    func strip(_ item: ProofItem, size: CGSize) -> some View {
        let delta = item.metadata["delta"] ?? 0
        let white = 100 * (item.metadata["near_white"] ?? 0)
        let black = 100 * (item.metadata["near_black"] ?? 0)
        return Button {
            guard !m.waiting, m.mode == "strips", let value = item.metadata["value"] else { return }
            m.edit.manual["film_ev"] = value
            m.fileSaved = nil
            m.setMode("current")
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Image(nsImage: item.image).resizable().frame(width: size.width, height: size.height)
                    .scaleEffect(magnify && point != nil ? 2 : 1, anchor: point ?? .center)
                    .clipped()
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard magnify else { return }
                        if case .active(let p) = phase {
                            point = UnitPoint(x: p.x / size.width, y: p.y / size.height)
                        } else { point = nil }
                    }
                HStack {
                    Text(delta == 0 ? "Current" : String(format: "%+.2f EV", delta))
                        .font(Field.label)
                    Spacer()
                    Text(String(format: "W %.1f%%   B %.1f%%", white, black))
                        .font(Field.data).foregroundStyle(Field.silver)
                        .help("Share of this preview near display white and black")
                }.lineLimit(1).minimumScaleFactor(0.8)
            }.frame(width: size.width).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(m.waiting)
    }
    var body: some View {
        GeometryReader { geo in
            let ratio = items[0].image.size.width / items[0].image.size.height
            let width = min((geo.size.width - 24) / 3, max(1, geo.size.height - 100) * ratio)
            VStack(spacing: 16) {
                HStack {
                    Text("Choose an exposure").font(Field.title)
                    Spacer()
                    Toggle("2× loupe", isOn: $magnify).toggleStyle(.switch).controlSize(.small)
                        .help("Move over a strip to inspect the same point in all three working previews.")
                }
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { tile in
                        strip(tile, size: CGSize(width: width, height: width / ratio))
                    }
                }
            }.frame(width: 3 * width + 24)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
