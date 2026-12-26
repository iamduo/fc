import SwiftUI
import UIKit

extension Color {
    static let surround = Color(white: 0.062)
    static let marker = Color(red: 1, green: 0.422, blue: 0.08)
    static let silver = Color(white: 0.76)
    static let rule = Color.white.opacity(0.21)
}

private struct RenderedSurface: Equatable {
    let base: CGImage
    let tileRect: CGRect?
    let tile: CGImage?
    static func == (lhs: RenderedSurface, rhs: RenderedSurface) -> Bool {
        lhs.base === rhs.base && lhs.tile === rhs.tile && lhs.tileRect == rhs.tileRect
    }
}

private struct NativeRequest: Hashable {
    let key: PrintKey
    let x: Int
    let y: Int
    let w: Int
    let h: Int
    var region: CGRect {
        CGRect(x: CGFloat(x) / 64, y: CGFloat(y) / 64, width: CGFloat(w) / 64, height: CGFloat(h) / 64)
    }
}

struct PrintView: View {
    let frame: Frame
    var edit: Edit
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var destRect: CGRect? = nil
    var resolution: Resolution = .proof
    var secondary = false
    var revealLens = false
    @State private var image: CGImage?
    @State private var nativeTile: (PrintKey, CGRect, CGImage)?
    @State private var error: String?
    @State private var refining = false
    var aspect: CGFloat {
        let size = Framing(edit.crop).pixels(frame.size).size
        return size.width / size.height
    }
    private func surface(_ rendered: RenderedSurface) -> some View {
        Canvas { context, size in
            let full: CGRect
            if let dest = destRect {
                full = dest
            } else {
                let w = size.width / crop.width, h = size.height / crop.height
                full = CGRect(x: -crop.minX * w, y: -crop.minY * h, width: w, height: h)
            }
            context.draw(Image(decorative: rendered.base, scale: 1), in: full)
            if let rect = rendered.tileRect, let hi = rendered.tile {
                context.draw(Image(decorative: hi, scale: 1),
                             in: CGRect(x: full.minX + rect.minX * full.width,
                                        y: full.minY + rect.minY * full.height,
                                        width: rect.width * full.width,
                                        height: rect.height * full.height))
            }
        }.clipped()
    }

    var key: PrintKey { PrintKey(frame, edit, resolution) }
    private var proofKey: PrintKey {
        PrintKey(frame, edit, resolution == .interactive ? .interactive : .proof)
    }
    private var nativeKey: PrintKey { PrintKey(frame, edit, .native) }

    private var nativeRequest: NativeRequest? {
        guard resolution == .native, let image,
              frame.width > image.width || frame.height > image.height else { return nil }
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clamped = crop.intersection(unit)
        let base = clamped.isEmpty ? unit : clamped
        if let tile = nativeTile, tile.0 == nativeKey,
           tile.1.insetBy(dx: -0.001, dy: -0.001).contains(base) {
            return nil
        }
        let expanded = base.insetBy(dx: -base.width * 0.15, dy: -base.height * 0.15).intersection(unit)
        let x0 = max(0, min(63, Int(floor(expanded.minX * 64))))
        let y0 = max(0, min(63, Int(floor(expanded.minY * 64))))
        let x1 = max(x0 + 1, min(64, Int(ceil(expanded.maxX * 64))))
        let y1 = max(y0 + 1, min(64, Int(ceil(expanded.maxY * 64))))
        return NativeRequest(key: nativeKey, x: x0, y: y0, w: x1 - x0, h: y1 - y0)
    }

    var body: some View {
        ZStack {
            if let image {
                let tile = (resolution == .native && nativeTile?.0 == nativeKey) ? nativeTile : nil
                let rendered = RenderedSurface(base: image, tileRect: tile?.1, tile: tile?.2)
                if revealLens {
                    LensReveal(image: rendered, edit: edit, source: frame.id) { surface($0) }
                } else {
                    surface(rendered)
                }
            }
            if let error {
                Text(error).font(.caption).padding().background(.black.opacity(0.8))
            } else if image == nil {
                ProgressView().tint(.marker).controlSize(.small)
            }
        }
        .overlay(alignment: .topTrailing) {
            if refining { ProgressView().controlSize(.small).padding(10) }
        }
        .task(id: proofKey, priority: secondary ? .utility : .userInitiated) {
            error = nil
            do {
                let first: Resolution = resolution == .interactive ? .interactive : .proof
                if secondary, let hit = await Darkroom.shared.cachedProof(frame, edit, resolution: first) {
                    try Task.checkCancellation()
                    image = hit
                    if nativeTile?.0 != nativeKey { nativeTile = nil }
                    return
                }
                // Leave the queue open for the active picture during loads and edits.
                if secondary { try await Task.sleep(for: .milliseconds(65)) }
                let proof = try await Darkroom.shared.develop(frame, edit, resolution: first)
                try Task.checkCancellation()
                image = proof
                if nativeTile?.0 != nativeKey { nativeTile = nil }
                if !secondary && resolution == .proof && !Session.testing {
                    try await Task.sleep(for: .milliseconds(700))
                    try Task.checkCancellation()
                    await Darkroom.shared.warmNative(frame, edit)
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; refining = false }
            }
        }
        .task(id: nativeRequest, priority: .userInitiated) {
            guard let request = nativeRequest else {
                refining = false
                if resolution != .native {
                    if !secondary { pad_zoom_cancel() }
                    nativeTile = nil
                    if !secondary { await Darkroom.shared.trimNativeScratch() }
                }
                return
            }
            do {
                error = nil
                // Wait past the zoom transition and rapid zoom-in/out bounces before
                // starting a native RAW decode or tiled GPU render.
                try await Task.sleep(for: .milliseconds(260))
                try Task.checkCancellation()
                refining = true
                let token = secondary ? 0 : pad_zoom_cancel_begin()
                let (covered, tile) = try await withTaskCancellationHandler {
                    try await Darkroom.shared.developRegion(frame, edit, visible: request.region, cancelToken: token)
                } onCancel: {
                    if !secondary { pad_zoom_cancel() }
                }
                try Task.checkCancellation()
                nativeTile = (request.key, covered, tile)
                refining = false
            } catch is CancellationError {
                refining = false
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; refining = false }
            }
        }
        .onChange(of: resolution) { old, next in
            if next != .native {
                if !secondary { pad_zoom_cancel() }
                nativeTile = nil
                if old == .native { error = nil }
                refining = false
            }
        }
        .onDisappear {
            let hadTile = nativeTile != nil
            nativeTile = nil
            error = nil
            image = nil
            if !secondary && (hadTile || resolution == .native) {
                pad_zoom_cancel()
                Task { await Darkroom.shared.trimNativeScratch() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            nativeTile = nil
        }
    }
}

extension Session {
    func printView(edit custom: Edit? = nil, stock alternate: Stock? = nil, native: Bool = false,
                   revealLens: Bool = false, crop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                   destRect: CGRect? = nil) -> PrintView {
        var value = custom ?? live
        if let alternate, let index = frame.stocks.firstIndex(where: { $0.id == alternate.id }), index != value.index || value.virtual != nil {
            value.virtual = nil
            value.selectStock(index)
            value.paper = nil
            value.frozen = nil
        }
        return PrintView(frame: frame, edit: value, crop: crop, destRect: destRect,
                         resolution: audition != nil ? .interactive : (native && !adjusting ? .native : .proof), revealLens: revealLens)
    }
    func variant(_ value: Double, axis: Control) -> PrintView {
        var trial = edit
        if let finishPreview { trial.finish = finishPreview }
        trial.manual[axis] = value
        if trial.pins.contains(axis), value != edit.offset(axis) { trial.frozen = nil }
        return printView(edit: trial)
    }
    var baseline: PrintView {
        let neutral = frame.stocks.first { $0.id == "neutral" } ?? stock
        return printView(edit: Edit(crop: edit.crop, autoExposure: edit.autoExposure,
                                    replayAnchor: edit.replayAnchor, assisted: false), stock: neutral)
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
    func split(_ preference: Bool?) -> Space {
        guard preference == true else { return .none }
        if detailSpace != .none { return detailSpace }
        if size.width >= 660 && size.width > size.height { return .trailing }
        if size.height >= 380 { return .below }
        return .none
    }

    func primary(_ split: Space) -> Viewport {
        var main = size
        if split == .trailing {
            main.width = min(fitted.width, (size.width - 16) * 0.60)
        } else if split == .below {
            main.height = min(fitted.height, (size.height - 16) * 0.58)
        }
        return Viewport(size: main, aspect: aspect)
    }

    func detailCrop(_ point: CGPoint, size: CGSize, power: CGFloat, drag: CGSize = .zero) -> CGRect {
        let w = max(1, fitted.width * power), h = max(1, fitted.height * power)
        let width = min(1, size.width / w), height = min(1, size.height / h)
        func origin(_ position: CGFloat, _ length: CGFloat, _ shift: CGFloat) -> CGFloat {
            let start = min(1 - length, max(0, position - length / 2))
            return min(1 - length, max(0, start - shift))
        }
        return CGRect(x: origin(point.x, width, drag.width / w),
                      y: origin(point.y, height, drag.height / h), width: width, height: height)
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
    static let maximum: CGFloat = 32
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
        factor = max(1, min(Self.maximum, newValue))
        offset = CGSize(width: (0.5 - p.x) * frame.fitted.width * factor,
                        height: (0.5 - p.y) * frame.fitted.height * factor)
        settle(in: frame)
    }
    mutating func settle(in frame: Viewport) {
        let r = frame.area(factor, offset: offset)
        offset = CGSize(width: r.midX - frame.size.width / 2, height: r.midY - frame.size.height / 2)
    }
    func pinched(_ gesture: MagnifyGesture.Value?, in port: Viewport) -> Zoom {
        guard let gesture else { return self }
        let anchor = gesture.startLocation
        let rect = port.area(factor, offset: offset)
        let next = min(Self.maximum, max(1, factor * gesture.magnification))
        let ratio = next / factor
        // Preserve the point between the fingers as the magnification changes.
        var result = Zoom(factor: next, offset: CGSize(
            width: anchor.x + (rect.midX - anchor.x) * ratio - port.size.width / 2,
            height: anchor.y + (rect.midY - anchor.y) * ratio - port.size.height / 2))
        result.settle(in: port)
        return result
    }
}

struct LightTable: View {
    let session: Session
    let layout: Layout
    let immersive: Bool
    @Binding var zoom: Zoom
    @State private var power: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let port = Viewport(size: geo.size, aspect: session.aspect)
            let space = immersive ? Viewport.Space.none : port.split(session.detailVisible)
            let main = port.primary(space)
            let direction = space == .below ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(spacing: 16))
            direction {
                Photograph(session: session, tileAspect: layout.tileAspect, immersive: immersive, zoom: $zoom)
                    .frame(width: main.size.width, height: main.size.height)
                if space != .none {
                    DetailView(session: session, main: main, power: $power)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if layout.compact && !immersive && space == .none && port.split(true) != .none {
                    Button { session.detailVisible = true } label: {
                        Label("Detail", systemImage: "viewfinder").padding(12).contentShape(Rectangle())
                    }.background(.black.opacity(0.7))
                }
            }
        }
    }
}

private struct DetailView: View {
    let session: Session
    let main: Viewport
    @Binding var power: CGFloat
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var dragging = false
    @State private var origin: CGPoint?

    var level: CGFloat { min(Zoom.maximum, max(1, power * pinch)) }

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { area in
                let size = area.size
                let crop = main.detailCrop(session.point, size: size, power: level)
                session.printView(native: power > 3, crop: crop)
                    .aspectRatio(crop.width * main.aspect / max(0.0001, crop.height), contentMode: .fit)
                    .frame(width: size.width, height: size.height)
                    .clipped().contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 3)
                        .updating($dragging) { _, active, _ in active = true }
                        .onChanged { gesture in
                            guard pinch == 1 else { return }
                            let start = origin ?? session.point
                            if origin == nil { origin = start }
                            let next = main.detailCrop(start, size: size, power: level, drag: gesture.translation)
                            session.point = CGPoint(x: next.midX, y: next.midY)
                        })
                    .onChange(of: dragging) { _, active in if !active { origin = nil } }
                    .simultaneousGesture(MagnifyGesture()
                        .updating($pinch) { gesture, state, _ in state = gesture.magnification }
                        .onEnded { gesture in power = min(Zoom.maximum, max(1, power * gesture.magnification)) })
                    .simultaneousGesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
                        .onEnded { tap in
                            switch tap {
                            case .first:
                                power = power >= Zoom.maximum ? 3 : min(Zoom.maximum, power * 2)
                            case .second(let value):
                                let dx = (value.location.x - size.width / 2) / max(1, main.fitted.width * level)
                                let dy = (value.location.y - size.height / 2) / max(1, main.fitted.height * level)
                                session.point = CGPoint(x: min(1, max(0, crop.midX + dx)),
                                                        y: min(1, max(0, crop.midY + dy)))
                            }
                        })
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("detail")
                    .accessibilityLabel("Linked detail")
                    .accessibilityValue(String(format: "%.2f", power))
                    .accessibilityHint("Drag to move the linked crops. Pinch or double-tap to magnify.")
            }
            ViewThatFits(in: .horizontal) {
                controls([2, 3, 5, 8, 12, 16, 32])
                controls([2, 3, 5, 8, 16, 32])
                controls([2, 5, 8, 16, 32])
                controls([2, 8, 16, 32])
            }
        }
    }

    func controls(_ stops: [Int]) -> some View {
        HStack(spacing: 0) {
            Text(String(format: "%.1f×", level))
                .font(.system(size: 14, design: .monospaced)).foregroundStyle(Color.silver)
                .fixedSize()
            Spacer(minLength: 8)
            ForEach(stops, id: \.self) { stop in
                let selected = abs(level - CGFloat(stop)) < 0.05
                Button { power = CGFloat(stop) } label: {
                    Text("\(stop)×").foregroundStyle(selected ? Color.marker : .silver)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("detail-\(stop)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Rectangle().fill(Color.rule).frame(width: 1, height: 17).padding(.horizontal, 6)
            Button { session.detailVisible = false } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Hide detail")
        }.font(.system(size: 15, weight: .medium))
    }
}

struct Brackets: View {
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

private extension CGRect {
    func relative(to rect: CGRect) -> CGRect {
        CGRect(x: (minX - rect.minX) / rect.width, y: (minY - rect.minY) / rect.height,
               width: width / rect.width, height: height / rect.height)
    }
}

// Interpolate zoom factor and offset together so the visible frame and the
// cropped Canvas region stay locked to the photograph's aspect ratio on every
// frame of a double-tap or Fit/1:1 transition, while bounding the backing store.
private struct ZoomCanvas: View, Animatable {
    let session: Session
    let port: Viewport
    let crop: CGRect
    let immersive: Bool
    let native: Bool
    var factor: CGFloat
    var offsetX: CGFloat
    var offsetY: CGFloat

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(factor, AnimatablePair(offsetX, offsetY)) }
        set {
            factor = max(0.01, newValue.first)
            offsetX = newValue.second.first
            offsetY = newValue.second.second
        }
    }

    var body: some View {
        let rect = port.area(factor, offset: CGSize(width: offsetX, height: offsetY))
        let visible = rect.intersection(CGRect(origin: .zero, size: port.size))
        let region = visible.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : visible.relative(to: rect)
        // Keep the PrintView Canvas fixed at the viewport size and draw directly into
        // `rect` so CoreAnimation never stretches a stale backing store during zoom.
        session.printView(native: native, revealLens: true, crop: region, destRect: rect)
            .frame(width: port.size.width, height: port.size.height)
            .overlay(alignment: .topLeading) {
                if !immersive && !visible.isEmpty {
                    ZStack(alignment: .topLeading) {
                        Brackets(crop: crop.relative(to: region))
                        if let box = Framing(session.edit.crop).visible(session.edit.subject), session.edit.assisted {
                            let subject = box.relative(to: region)
                            Rectangle().stroke(Color.marker, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: visible.width * subject.width, height: visible.height * subject.height)
                                .position(x: visible.width * subject.midX, y: visible.height * subject.midY)
                        }
                    }
                    .frame(width: visible.width, height: visible.height)
                    .clipped()
                    .offset(x: visible.minX, y: visible.minY)
                }
            }
            .clipped()
            .transaction { $0.animation = nil }
    }
}

struct Photograph: View {
    @Environment(PhotoLibrary.self) private var library
    let session: Session
    let tileAspect: CGFloat
    let immersive: Bool
    @Binding var zoom: Zoom
    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var motion: CGSize = .zero
    @State private var detailDragStart: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { proxy in
            let port = Viewport(size: proxy.size, aspect: session.aspect)
            let current = zoom.pinched(pinch, in: port)
            let offset = CGSize(width: current.offset.width + motion.width, height: current.offset.height + motion.height)
            let rect = port.area(current.factor, offset: offset)
            let visible = rect.intersection(CGRect(origin: .zero, size: proxy.size))
            let crop = port.crop(point: session.point, tileAspect: tileAspect)
            // Bound the canvas to the physical viewport even at 32×. The
            // source rectangle changes during a pan, not the developed image.
            if !visible.isEmpty {
                ZoomCanvas(session: session, port: port, crop: crop, immersive: immersive,
                           native: zoom.showingPixels || zoom.factor > 1 || immersive,
                           factor: current.factor, offsetX: offset.width, offsetY: offset.height)
                    .contentShape(Rectangle())
                    .gesture(MagnifyGesture().updating($pinch) { value, state, _ in
                        state = value
                    }.onEnded { gesture in
                        zoom = zoom.pinched(gesture, in: port)
                    })
                    .simultaneousGesture(DragGesture(minimumDistance: 3).updating($motion) { value, state, _ in
                        if zoom.factor > 1 && pinch == nil { state = value.translation }
                    }.onChanged { value in
                        guard pinch == nil, zoom.factor <= 1, !immersive, rect.contains(value.startLocation) else { return }
                        // Drags starting inside the brackets always move the detail.
                        if browsing(value, rect: rect, crop: crop) { return }
                        detailDragStart = value.startLocation
                        session.point = normalized(value.location, rect)
                    }.onEnded { value in
                        defer { detailDragStart = nil }
                        if pinch == nil && zoom.factor > 1 {
                            zoom.offset.width += value.translation.width
                            zoom.offset.height += value.translation.height
                            zoom.settle(in: port)
                        } else if pinch == nil && browsing(value, rect: rect, crop: crop) {
                            let dx = value.translation.width
                            if abs(dx) > 56 && abs(dx) > 2 * abs(value.translation.height),
                               let roll = library.editorRoll, let i = roll.frames.firstIndex(of: session.id) {
                                let n = i + (dx < 0 ? 1 : -1)
                                if roll.frames.indices.contains(n), let next = library.byID[roll.frames[n]] {
                                    library.open(next)
                                }
                            } else if !immersive && rect.contains(value.location) {
                                session.point = normalized(value.location, rect)
                            }
                        }
                    })
                    .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                        guard rect.contains(tap.location) else { return }
                        withAnimation(reduce ? nil : .easeOut(duration: 0.22)) {
                            zoom.center(normalized(tap.location, rect), in: port, factor: zoom.factor != 1 ? 1 : 2)
                        }
                    })
                    .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                        if !immersive && rect.contains(tap.location) { session.point = normalized(tap.location, rect) }
                    })
                    .onChange(of: proxy.size) { _, _ in
                        if zoom.showingPixels {
                            zoom.actual(session.point, port: port, pixels: session.printSize.width, scale: scale)
                        } else {
                            zoom.settle(in: port)
                        }
                    }
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("photo")
        .accessibilityValue(String(format: "%.2f", zoom.factor))
        .accessibilityLabel(session.frame.name)
        .accessibilityHint("Drag to move the five crops. Pinch to zoom, then drag to pan.")
    }

    private func browsing(_ value: DragGesture.Value, rect: CGRect, crop: CGRect) -> Bool {
        guard library.editorRoll != nil, detailDragStart != value.startLocation else { return false }
        if immersive { return true }
        return !crop.insetBy(dx: -16 / rect.width, dy: -16 / rect.height)
            .contains(normalized(value.startLocation, rect))
    }

    func normalized(_ p: CGPoint, _ rect: CGRect) -> CGPoint {
        CGPoint(x: min(1, max(0, (p.x - rect.minX) / rect.width)),
                y: min(1, max(0, (p.y - rect.minY) / rect.height)))
    }
}
