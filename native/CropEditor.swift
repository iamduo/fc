import SwiftUI

struct CropEditor: View {
    let size: CGSize
    let current: [Double]?
    let load: () async throws -> (CGImage, CGRect?)
    let apply: ([Double]?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var camera: CGRect?
    @State private var failure: String?
    @State private var box = Framing.full
    @State private var start: CGRect?
    @State private var ratio: CGFloat?
    @State private var title = "Free"

    private let presets = [(1,1), (5,4), (4,3), (3,2), (16,9), (2,1), (65,24)]
    private var aspect: CGFloat { size.width / size.height }
    private var value: [Double]? { box == Framing.full ? nil : [box.minX, box.minY, box.width, box.height] }
    private var isSquare: Bool { abs(box.width * aspect - box.height) < 0.001 }

    private enum Handle {
        case move
        case corner(Int)
        case left, right, top, bottom
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Cancel") { dismiss() }
                    .foregroundStyle(FilmIdentity.silver)
                    .frame(minHeight: 36)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Crop").font(.headline)
                Spacer()
                Button("Apply") { apply(value); dismiss() }
                    .fontWeight(.semibold)
                    .foregroundStyle(image == nil ? FilmIdentity.silver.opacity(0.4) : FilmIdentity.signal)
                    .frame(minHeight: 36)
                    .keyboardShortcut(.defaultAction)
                    .disabled(image == nil)
            }
            Hairline()
            GeometryReader { proxy in
                let w = min(proxy.size.width, proxy.size.height * aspect)
                let h = w / aspect
                ZStack {
                    if let image {
                        Image(decorative: image, scale: 1).resizable()
                        overlay(w, h)
                    } else if let failure { Text(failure).foregroundStyle(FilmIdentity.signal) }
                    else { ProgressView().tint(FilmIdentity.signal) }
                }
                .frame(width: w, height: h)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }.padding(12)
            .accessibilityHint("Drag a corner or edge to resize, or drag inside to move the crop.")
            HStack(spacing: 16) {
                Menu {
                    Button("Free") { title = "Free"; ratio = nil }
                    Button("Lock current ratio") {
                        ratio = box.width / box.height
                        title = "Locked"
                    }
                    Button("Original ratio") { select("Original", aspect) }
                    if let camera {
                        Button("As shot · RAW") {
                            box = camera
                            ratio = camera.width / camera.height
                            title = "As shot"
                        }
                    }
                    Divider()
                    ForEach(presets.indices, id: \.self) { index in
                        let (x, y) = presets[index]
                        let name = "\(x):\(y)"
                        Button(name) { select(name, CGFloat(x) / CGFloat(y)) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(title)
                        #if os(iOS)
                        Image(systemName: "chevron.down").font(.caption)
                        #endif
                    }.frame(minWidth: 64, minHeight: 44).contentShape(Rectangle())
                }.fixedSize()
                Button {
                    let target = box.height / (box.width * aspect)
                    let label = matchedPresetLabel(for: target) ?? String(format: "%.2f:1", target)
                    select(label, target)
                } label: {
                    Image(systemName: "arrow.left.arrow.right.square")
                        .foregroundStyle(isSquare ? FilmIdentity.silver.opacity(0.35) : .white)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(isSquare)
                .accessibilityLabel("Swap width and height")
                Spacer()
                Button("Reset") { box = Framing.full; ratio = nil; title = "Free" }
                    .foregroundStyle(box == Framing.full ? FilmIdentity.silver.opacity(0.4) : FilmIdentity.signal)
                    .disabled(box == Framing.full)
                    .frame(minHeight: 44)
            }
            let pixels = Framing(value).pixels(size)
            Text("\(Int(pixels.width)) × \(Int(pixels.height)) px")
                .font(.caption.monospaced())
                .foregroundStyle(FilmIdentity.silver)
                .accessibilityIdentifier("crop-size")
        }
        .padding(24)
        .background(FilmIdentity.surround)
        .foregroundStyle(.white)
        .tint(FilmIdentity.signal)
        .preferredColorScheme(.dark)
        .task {
            box = Framing(current).rect
            do { (image, camera) = try await load() }
            catch { failure = error.localizedDescription }
        }
    }

    private func matchedPresetLabel(for target: CGFloat) -> String? {
        for (x, y) in presets {
            if abs(CGFloat(x) / CGFloat(y) - target) < 0.0005 { return "\(x):\(y)" }
            if abs(CGFloat(y) / CGFloat(x) - target) < 0.0005 { return "\(y):\(x)" }
        }
        return nil
    }

    private func select(_ label: String, _ target: CGFloat) {
        title = label
        ratio = target / aspect
        box = Framing.fitted(target / aspect)
    }

    private func overlay(_ w: CGFloat, _ h: CGFloat) -> some View {
        let r = CGRect(x: box.minX * w, y: box.minY * h, width: box.width * w, height: box.height * h)
        let edgeW = max(12, min(28, r.width * 0.35))
        let edgeH = max(12, min(28, r.height * 0.35))
        return ZStack(alignment: .topLeading) {
            Path { p in
                p.addRect(CGRect(x: 0, y: 0, width: w, height: h))
                p.addRect(r)
            }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
            Path { p in
                p.addRect(r)
                for i in [CGFloat(1)/3, CGFloat(2)/3] {
                    let x = r.minX + i * r.width, y = r.minY + i * r.height
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }.stroke(.white.opacity(0.82), lineWidth: 1)
            Rectangle().fill(.clear).frame(width: r.width, height: r.height).contentShape(Rectangle())
                .position(x: r.midX, y: r.midY).gesture(drag(w, h, .move))

            // Side-edge midpoint handles
            Capsule().fill(.white).frame(width: 22, height: 3).shadow(radius: 1.5)
                .frame(width: max(36, edgeW), height: 28).contentShape(Rectangle())
                .gesture(drag(w, h, .top)).position(x: r.midX, y: r.minY)
            Capsule().fill(.white).frame(width: 22, height: 3).shadow(radius: 1.5)
                .frame(width: max(36, edgeW), height: 28).contentShape(Rectangle())
                .gesture(drag(w, h, .bottom)).position(x: r.midX, y: r.maxY)
            Capsule().fill(.white).frame(width: 3, height: 22).shadow(radius: 1.5)
                .frame(width: 28, height: max(36, edgeH)).contentShape(Rectangle())
                .gesture(drag(w, h, .left)).position(x: r.minX, y: r.midY)
            Capsule().fill(.white).frame(width: 3, height: 22).shadow(radius: 1.5)
                .frame(width: 28, height: max(36, edgeH)).contentShape(Rectangle())
                .gesture(drag(w, h, .right)).position(x: r.maxX, y: r.midY)

            // Corner handles
            ForEach(0..<4, id: \.self) { i in
                Circle().fill(.white).frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(.black.opacity(0.45), lineWidth: 1))
                    .shadow(radius: 2)
                    .frame(width: min(44, r.width * 0.55), height: min(44, r.height * 0.55))
                    .contentShape(Rectangle()).gesture(drag(w, h, .corner(i)))
                    .position(x: i % 2 == 0 ? r.minX : r.maxX, y: i < 2 ? r.minY : r.maxY)
            }
        }
    }

    private func drag(_ w: CGFloat, _ h: CGFloat, _ handle: Handle) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { event in
            let b = start ?? box
            start = b
            let dx = event.translation.width / w, dy = event.translation.height / h
            switch handle {
            case .move:
                box.origin = CGPoint(x: min(1 - b.width, max(0, b.minX + dx)),
                                     y: min(1 - b.height, max(0, b.minY + dy)))
            case .corner(let corner):
                let left = corner % 2 == 0, top = corner < 2
                let limitX = left ? b.maxX : 1 - b.minX, limitY = top ? b.maxY : 1 - b.minY
                var x = min(limitX, max(0.04, b.width + (left ? -dx : dx)))
                var y = min(limitY, max(0.04, b.height + (top ? -dy : dy)))
                if let ratio {
                    x = min(limitX, limitY * ratio, abs(dx * w) >= abs(dy * h) ? x : y * ratio)
                    y = x / ratio
                }
                box = CGRect(x: left ? max(0, b.maxX - x) : b.minX,
                             y: top ? max(0, b.maxY - y) : b.minY, width: x, height: y)
            case .left:
                var x = min(b.maxX, max(0.04, b.width - dx))
                var y = b.height, originY = b.minY
                if let ratio {
                    x = min(x, ratio)
                    y = min(1, max(0.04, x / ratio))
                    x = y * ratio
                    originY = min(1 - y, max(0, b.midY - y / 2))
                }
                box = CGRect(x: max(0, b.maxX - x), y: originY, width: x, height: y)
            case .right:
                var x = min(1 - b.minX, max(0.04, b.width + dx))
                var y = b.height, originY = b.minY
                if let ratio {
                    x = min(x, ratio)
                    y = min(1, max(0.04, x / ratio))
                    x = y * ratio
                    originY = min(1 - y, max(0, b.midY - y / 2))
                }
                box = CGRect(x: b.minX, y: originY, width: x, height: y)
            case .top:
                var y = min(b.maxY, max(0.04, b.height - dy))
                var x = b.width, originX = b.minX
                if let ratio {
                    y = min(y, 1 / ratio)
                    x = min(1, max(0.04, y * ratio))
                    y = x / ratio
                    originX = min(1 - x, max(0, b.midX - x / 2))
                }
                box = CGRect(x: originX, y: max(0, b.maxY - y), width: x, height: y)
            case .bottom:
                var y = min(1 - b.minY, max(0.04, b.height + dy))
                var x = b.width, originX = b.minX
                if let ratio {
                    y = min(y, 1 / ratio)
                    x = min(1, max(0.04, y * ratio))
                    y = x / ratio
                    originX = min(1 - x, max(0, b.midX - x / 2))
                }
                box = CGRect(x: originX, y: b.minY, width: x, height: y)
            }
        }.onEnded { _ in start = nil }
    }
}
