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

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Text("Crop").font(.headline)
                Spacer()
                Button("Apply") { apply(value); dismiss() }.keyboardShortcut(.defaultAction).disabled(image == nil)
            }
            GeometryReader { proxy in
                let w = min(proxy.size.width, proxy.size.height * aspect)
                let h = w / aspect
                ZStack {
                    if let image {
                        Image(decorative: image, scale: 1).resizable()
                        overlay(w, h)
                    } else if let failure { Text(failure) }
                    else { ProgressView() }
                }
                .frame(width: w, height: h)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }.padding(12)
            .accessibilityHint("Drag a corner to resize or drag inside to move the crop.")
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
                    HStack {
                        Text(title)
                        #if os(iOS)
                        Image(systemName: "chevron.down").font(.caption)
                        #endif
                    }.frame(minWidth: 64, minHeight: 44)
                }.fixedSize()
                Button {
                    let target = box.height / (box.width * aspect)
                    let name = presets.first { abs(CGFloat($0.1) / CGFloat($0.0) - target) < 0.0001 }
                    select(name.map { "\($0.1):\($0.0)" } ?? String(format: "%.2f:1", target), target)
                } label: {
                    Image(systemName: "arrow.left.arrow.right.square").frame(width: 44, height: 44)
                }.accessibilityLabel("Swap width and height")
                Spacer()
                Button("Reset") { box = Framing.full; ratio = nil; title = "Free" }
            }
            let pixels = Framing(value).pixels(size)
            Text("\(Int(pixels.width)) × \(Int(pixels.height)) px").monospacedDigit()
                .accessibilityIdentifier("crop-size")
        }
        .padding(24).background(Color(white: 0.07)).preferredColorScheme(.dark)
        .task {
            box = Framing(current).rect
            do { (image, camera) = try await load() }
            catch { failure = error.localizedDescription }
        }
    }

    private func select(_ label: String, _ target: CGFloat) {
        title = label
        ratio = target / aspect
        box = Framing.fitted(target / aspect)
    }

    private func overlay(_ w: CGFloat, _ h: CGFloat) -> some View {
        let r = CGRect(x: box.minX*w, y: box.minY*h, width: box.width*w, height: box.height*h)
        return ZStack(alignment: .topLeading) {
            Path { p in
                p.addRect(CGRect(x: 0, y: 0, width: w, height: h))
                p.addRect(r)
            }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
            Path { p in
                p.addRect(r)
                for i in [CGFloat(1)/3, CGFloat(2)/3] {
                    let x = r.minX + i*r.width, y = r.minY + i*r.height
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }.stroke(.white.opacity(0.8), lineWidth: 1)
            Rectangle().fill(.clear).frame(width: r.width, height: r.height).contentShape(Rectangle())
                .position(x: r.midX, y: r.midY).gesture(drag(w, h, nil))
            ForEach(0..<4) { i in
                Circle().fill(.white).frame(width: 12, height: 12).shadow(radius: 2)
                    .frame(width: min(44, r.width * 0.65), height: min(44, r.height * 0.65))
                    .contentShape(Rectangle()).gesture(drag(w, h, i))
                    .position(x: i % 2 == 0 ? r.minX : r.maxX, y: i < 2 ? r.minY : r.maxY)
            }
        }
    }

    private func drag(_ w: CGFloat, _ h: CGFloat, _ corner: Int?) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { event in
            let b = start ?? box
            start = b
            let dx = event.translation.width / w, dy = event.translation.height / h
            guard let corner else {
                box.origin = CGPoint(x: min(1-b.width, max(0, b.minX+dx)), y: min(1-b.height, max(0, b.minY+dy)))
                return
            }
            let left = corner % 2 == 0, top = corner < 2
            let limitX = left ? b.maxX : 1-b.minX, limitY = top ? b.maxY : 1-b.minY
            var x = min(limitX, max(0.04, b.width + (left ? -dx : dx)))
            var y = min(limitY, max(0.04, b.height + (top ? -dy : dy)))
            if let ratio {
                x = min(limitX, limitY*ratio, abs(dx*w) >= abs(dy*h) ? x : y*ratio)
                y = x / ratio
            }
            box = CGRect(x: left ? max(0,b.maxX-x) : b.minX, y: top ? max(0,b.maxY-y) : b.minY, width: x, height: y)
        }.onEnded { _ in start = nil }
    }
}
