import SwiftUI

extension Color {
    static let surround = Color(white: 0.062)
    static let marker = Color(red: 1, green: 0.422, blue: 0.08)
    static let silver = Color(white: 0.76)
    static let rule = Color.white.opacity(0.21)
}

struct PrintView: View {
    let frame: Frame
    let stock: Stock
    var edit: Edit
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)

    var native = false
    @State private var image: CGImage?
    @State private var error: String?
    @State private var rendering = false
    var aspect: CGFloat { frame.aspect }
    var key: PrintKey { PrintKey(id: frame.id, edit: edit, native: native) }

    var body: some View {
        ZStack {
            if let image {
                Canvas { context, size in
                    let w = size.width / crop.width, h = size.height / crop.height
                    context.draw(Image(decorative: image, scale: 1),
                                 in: CGRect(x: -crop.minX * w, y: -crop.minY * h, width: w, height: h))
                }.clipped()
            }
            if let error {
                Text(error).font(.caption).padding().background(.black.opacity(0.8))
            } else if image == nil || rendering {
                ProgressView().tint(.marker).controlSize(.small)
            }
        }
        .task(id: key) {
            error = nil
            do {
                if image == nil || native {
                    let proof = try await Darkroom.shared.develop(frame, edit)
                    try Task.checkCancellation()
                    image = proof
                    if !native { rendering = false; return }
                }
                rendering = true
                if native { try await Task.sleep(for: .milliseconds(220)) }
                let result = try await Darkroom.shared.develop(frame, edit, native: native)
                try Task.checkCancellation()
                image = result
                rendering = false
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; image = nil }
            }
        }
    }
}

extension Session {
    func printView(edit custom: Edit? = nil, stock alternate: Stock? = nil, native: Bool = false) -> PrintView {
        var value = custom ?? live
        if let alternate, let index = frame.stocks.firstIndex(where: { $0.id == alternate.id }), index != value.index {
            value.index = index
            value.frozen = nil
        }
        return PrintView(frame: frame, stock: frame.stocks[value.index], edit: value, native: native)
    }
    func variant(_ value: Double, axis: Control) -> PrintView {
        var trial = edit
        trial.manual[axis] = value
        if trial.pins.contains(axis), value != edit.offset(axis) { trial.frozen = nil }
        return printView(edit: trial)
    }
    var baseline: PrintView {
        let neutral = frame.stocks.first { $0.id == "neutral" } ?? stock
        return printView(edit: Edit(assisted: false), stock: neutral)
    }
}

struct Viewport {
    let size: CGSize
    let aspect: CGFloat
    var fitted: CGSize {
        let w = min(size.width, size.height * aspect)
        return CGSize(width: w, height: w / aspect)
    }
    enum Space { case trailing, below, none }
    var detailSpace: Space {
        if size.width > size.height && size.width - fitted.width >= max(320, size.width * 0.38) {
            return .trailing
        }
        if size.height > size.width && size.height - fitted.height >= max(254, size.height * 0.36) && size.width >= 480 {
            return .below
        }
        return .none
    }
    func area(_ zoom: CGFloat, offset: CGSize) -> CGRect {
        let w = fitted.width * zoom, h = fitted.height * zoom
        func origin(_ side: CGFloat, _ available: CGFloat, _ displacement: CGFloat) -> CGFloat {
            if side < available { return (available - side) / 2 }
            return min(0, max(available - side, (available - side) / 2 + displacement))
        }
        return CGRect(x: origin(w, size.width, offset.width), y: origin(h, size.height, offset.height),
                      width: w, height: h)
    }
    func crop(point: CGPoint, tileAspect: CGFloat) -> CGRect {
        let width = min(1, min(tileAspect / aspect, 0.114 * max(1, 1 / aspect)))
        let height = min(1, width * aspect / tileAspect)
        return CGRect(x: max(0, min(1 - width, point.x - width / 2)),
                      y: max(0, min(1 - height, point.y - height / 2)), width: width, height: height)
    }
}

struct Zoom {
    var factor: CGFloat = 1
    var offset: CGSize = .zero
    var showingPixels = false
    mutating func actual(_ p: CGPoint, port: Viewport, pixels: CGFloat, scale: CGFloat) {
        let ratio = pixels / max(1, port.fitted.width * scale)
        factor = ratio
        offset = CGSize(width: (0.5 - p.x) * port.fitted.width * ratio,
                        height: (0.5 - p.y) * port.fitted.height * ratio)
        settle(in: port)
        showingPixels = true
    }
    mutating func center(_ p: CGPoint, in frame: Viewport, factor newValue: CGFloat) {
        showingPixels = false
        factor = max(1, min(6, newValue))
        offset = CGSize(width: (0.5 - p.x) * frame.fitted.width * factor,
                        height: (0.5 - p.y) * frame.fitted.height * factor)
        settle(in: frame)
    }
    mutating func settle(in frame: Viewport) {
        let r = frame.area(factor, offset: offset)
        offset = CGSize(width: r.midX - frame.size.width / 2, height: r.midY - frame.size.height / 2)
    }
}

// Rotation can leave a whole second working area beside the fitted photograph.
// Both views use the same source point. The overview always keeps its framing.
struct LightTable: View {
    let session: Session
    let layout: Layout
    let immersive: Bool
    @Binding var zoom: Zoom
    @State private var showDetail = true
    @State private var power = 3

    var body: some View {
        GeometryReader { geo in
            let port = Viewport(size: geo.size, aspect: session.printView().aspect)
            let space = immersive || zoom.factor != 1 || zoom.showingPixels ? Viewport.Space.none : port.detailSpace
            let direction = space == .below ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 16))
            let detail = showDetail && space != .none
            direction {
                Photograph(session: session, tileAspect: layout.tileAspect, immersive: immersive, zoom: $zoom)
                    .frame(width: detail ? port.fitted.width : geo.size.width,
                           height: detail ? port.fitted.height : geo.size.height)
                if detail {
                    VStack(spacing: 0) {
                        GeometryReader { area in
                            let factor = CGFloat(power)
                            let width = min(1, area.size.width / (port.fitted.width * factor))
                            let height = min(1, area.size.height / (port.fitted.height * factor))
                            let crop = CGRect(x: min(1 - width, max(0, session.point.x - width / 2)),
                                              y: min(1 - height, max(0, session.point.y - height / 2)),
                                              width: width, height: height)
                            PrintView(frame: session.frame, stock: session.stock, edit: session.live, crop: crop)
                                .aspectRatio(width * port.aspect / height, contentMode: .fit)
                                .frame(width: area.size.width, height: area.size.height)
                                .accessibilityLabel("Linked detail at \(power) times fit")
                        }
                        HStack(spacing: 0) {
                            Label("Detail", systemImage: "viewfinder").foregroundStyle(Color.silver)
                            Spacer()
                            ForEach([2, 3, 5], id: \.self) { level in
                                Button { power = level } label: {
                                    Text("\(level)×").foregroundStyle(level == power ? Color.marker : .silver)
                                        .frame(width: 48, height: 44).contentShape(Rectangle())
                                }.accessibilityAddTraits(level == power ? .isSelected : [])
                            }
                            Rectangle().fill(Color.rule).frame(width: 1, height: 17).padding(.horizontal, 7)
                            Button { showDetail = false } label: {
                                Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                            }.accessibilityLabel("Hide detail")
                        }.font(.system(size: 15, weight: .medium)).padding(.top, 4)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if space != .none && !showDetail {
                    Button { showDetail = true } label: {
                        Label("Detail", systemImage: "viewfinder").padding(12).contentShape(Rectangle())
                    }.foregroundStyle(Color.silver)
                }
            }
        }
    }
}

private struct Brackets: View {
    let crop: CGRect
    var body: some View {
        Canvas { context, size in
            let rect = crop.applying(.init(scaleX: size.width, y: size.height)).insetBy(dx: 1, dy: 1)
            let arm = min(12, min(rect.width, rect.height) / 4)
            var corners = Path()
            for x in [rect.minX, rect.maxX] {
                for y in [rect.minY, rect.maxY] {
                    corners.move(to: CGPoint(x: x, y: y + (y == rect.minY ? arm : -arm)))
                    corners.addLine(to: CGPoint(x: x, y: y))
                    corners.addLine(to: CGPoint(x: x + (x == rect.minX ? arm : -arm), y: y))
                }
            }
            context.stroke(corners, with: .color(.black.opacity(0.42)), lineWidth: 3)
            context.stroke(corners, with: .color(.white), lineWidth: 1.8)
        }.accessibilityHidden(true)
    }
}

struct Photograph: View {
    let session: Session
    let tileAspect: CGFloat
    let immersive: Bool
    @Binding var zoom: Zoom
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var motion: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        GeometryReader { proxy in
            let print = session.printView(native: zoom.showingPixels || zoom.factor > 1 || immersive)
            let port = Viewport(size: proxy.size, aspect: print.aspect)
            let offset = CGSize(width: zoom.offset.width + motion.width, height: zoom.offset.height + motion.height)
            let rect = port.area(pinch == 1 ? zoom.factor : min(6, max(1, zoom.factor * pinch)), offset: offset)
            let crop = port.crop(point: session.point, tileAspect: tileAspect)
            ZStack(alignment: .topLeading) {
                print.overlay {
                    if !immersive {
                        Brackets(crop: crop)
                        if let box = session.edit.subject, session.edit.assisted {
                            Rectangle().stroke(Color.marker, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: rect.width * box[2], height: rect.height * box[3])
                                .position(x: rect.width * (box[0] + box[2]/2), y: rect.height * (box[1] + box[3]/2))
                        }
                    }
                }
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped().contentShape(Rectangle())
            .gesture(MagnifyGesture().updating($pinch) { value, state, _ in
                state = value.magnification
            }.onEnded { gesture in
                zoom.showingPixels = false
                zoom.factor = min(6, max(1, zoom.factor * gesture.magnification))
                zoom.settle(in: port)
            }.exclusively(before: DragGesture(minimumDistance: 0).updating($motion) { value, state, _ in
                if zoom.factor > 1 { state = value.translation }
            }.onChanged { value in
                guard zoom.factor <= 1, !immersive, rect.contains(value.startLocation) else { return }
                session.point = normalized(value.location, rect)
            }.onEnded { value in
                if zoom.factor > 1 {
                    if !immersive && hypot(value.translation.width, value.translation.height) < 5 {
                        session.point = normalized(value.location, rect)
                    }
                    zoom.offset.width += value.translation.width
                    zoom.offset.height += value.translation.height
                    zoom.settle(in: port)
                }
            }))
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                guard rect.contains(tap.location) else { return }
                withAnimation(reduce ? nil : .easeOut(duration: 0.18)) {
                    zoom.center(normalized(tap.location, rect), in: port, factor: zoom.factor != 1 ? 1 : 2)
                }
            })
            .onChange(of: proxy.size) { _, _ in zoom.settle(in: port) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("photo")
        .accessibilityValue(String(format: "%.2f", zoom.factor))
        .accessibilityLabel(session.frame.name)
        .accessibilityHint("Drag to move the five crops. Pinch to zoom, then drag to pan.")
    }

    func normalized(_ p: CGPoint, _ rect: CGRect) -> CGPoint {
        CGPoint(x: min(1, max(0, (p.x - rect.minX) / rect.width)),
                y: min(1, max(0, (p.y - rect.minY) / rect.height)))
    }
}
