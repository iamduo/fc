import SwiftUI
import UIKit

private struct RenderedSurface: Equatable {
    let base: CGImage
    let tileRect: CGRect?
    let tile: CGImage?
    static func == (lhs: RenderedSurface, rhs: RenderedSurface) -> Bool {
        lhs.base === rhs.base && lhs.tile === rhs.tile && lhs.tileRect == rhs.tileRect
    }
}

struct NativeRequest: Hashable {
    let key: PrintKey
    private static let grid: CGFloat = 4096
    private let x, y, w, h, sourceEdge: Int
    var region: CGRect {
        CGRect(x: CGFloat(x) / Self.grid, y: CGFloat(y) / Self.grid,
               width: CGFloat(w) / Self.grid, height: CGFloat(h) / Self.grid)
    }

    init(key: PrintKey, visible: CGRect, pixels: CGSize) {
        self.key = key
        // Keep a pan margin only where it fits at native resolution. A
        // zoomed-out view already exceeds the tile budget without overscan.
        let grid = Self.grid
        let edge = max(1, max(visible.width * pixels.width, visible.height * pixels.height))
        let rounding = 2 * (1 + max(pixels.width, pixels.height) / grid)
        let margin = min(0.15, max(0, ((CGFloat(Darkroom.nativeTileEdge) - rounding) / edge - 1) / 2))
        let expanded = visible.insetBy(dx: -visible.width * margin, dy: -visible.height * margin)
        x = Int(floor(max(0, expanded.minX) * grid))
        y = Int(floor(max(0, expanded.minY) * grid))
        w = Int(ceil(min(1, expanded.maxX) * grid)) - x
        h = Int(ceil(min(1, expanded.maxY) * grid)) - y
        sourceEdge = Int(ceil(max(CGFloat(w) * pixels.width, CGFloat(h) * pixels.height) / grid))
    }

    func canReuse(_ previous: NativeRequest, coverage: CGRect, tileEdge: Int, visible: CGRect) -> Bool {
        guard previous.key == key, coverage.insetBy(dx: -0.000001, dy: -0.000001).contains(visible) else { return false }
        // A reduced whole-frame image may cover a closer view without
        // containing enough detail. Keep it visible while the sharper tile loads.
        return previous.sourceEdge <= tileEdge || sourceEdge >= previous.sourceEdge
    }
}

struct PrintView: View {
    enum Pane: Int32 { case main, detail }

    let frame: Frame
    var edit: Edit
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    var destRect: CGRect? = nil
    var resolution: Resolution = .proof
    var secondary = false
    var revealLens = false
    var pane: Pane?
    var moving = false
    private enum OverlayMode: Equatable {
        case none
        case clipping
        case tonalMask(zone: String, shadowEnd: Double, highlightStart: Double, feather: Double)
    }

    var clippingOverlay = false
    var tonalMaskZone: String? = nil
    var tonalMaskFinish: ScanFinish = .identity
    @State private var image: CGImage?
    @State private var nativeTile: (NativeRequest, CGRect, CGImage)?
    @State private var overlayBase: (CGImage, OverlayMode, CGImage)?
    @State private var overlayTile: (CGImage, OverlayMode, CGImage)?
    @State private var paused = false
    @State private var error: String?
    @State private var refining = false
    var aspect: CGFloat {
        let size = Framing(edit.crop).pixels(frame.size, geometry: edit.geometry).size
        return size.width / size.height
    }
    private func surface(_ rendered: RenderedSurface) -> some View {
        let isHDR = edit.activeOutputSpace?.isHDR == true
        return Canvas(colorMode: isHDR ? .extendedLinear : .nonLinear) { context, size in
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
        }
        .allowedDynamicRange(isHDR ? .high : .standard)
        .clipped()
    }

    var key: PrintKey { PrintKey(frame, edit, resolution) }
    private var proofKey: PrintKey {
        PrintKey(frame, edit, resolution == .interactive ? .interactive : .proof)
    }
    private var nativeKey: PrintKey { PrintKey(frame, edit, .native) }
    private var warmKey: PrintKey? {
        guard pane == .main, resolution == .proof, !moving, !paused,
              image != nil, !Session.testing else { return nil }
        return proofKey
    }

    private var nativeRequest: NativeRequest? {
        guard resolution == .native, !moving, !paused, let image,
              frame.width > image.width || frame.height > image.height else { return nil }
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let clamped = crop.intersection(unit)
        let base = clamped.isEmpty ? unit : clamped
        let request = NativeRequest(key: nativeKey, visible: base, pixels: Framing(edit.crop).pixels(frame.size, geometry: edit.geometry).size)
        if let tile = nativeTile, request.canReuse(tile.0, coverage: tile.1,
             tileEdge: max(tile.2.width, tile.2.height), visible: base) { return nil }
        return request
    }

    private var overlayMode: OverlayMode {
        if clippingOverlay { return .clipping }
        if let zone = tonalMaskZone {
            return .tonalMask(zone: zone,
                              shadowEnd: tonalMaskFinish.shadow_end,
                              highlightStart: tonalMaskFinish.highlight_start,
                              feather: tonalMaskFinish.feather)
        }
        return .none
    }

    var body: some View {
        let pending = nativeRequest
        let warm = warmKey
        let activeOverlay = overlayMode
        ZStack {
            if let image {
                let tile = (resolution == .native && nativeTile?.0.key == nativeKey) ? nativeTile : nil
                let shownBase = (activeOverlay != .none && overlayBase?.0 === image && overlayBase?.1 == activeOverlay)
                    ? (overlayBase?.2 ?? image) : image
                let shownTile = (activeOverlay != .none && tile != nil && overlayTile?.0 === tile?.2 && overlayTile?.1 == activeOverlay)
                    ? (overlayTile?.2 ?? tile?.2) : tile?.2
                let rendered = RenderedSurface(base: shownBase, tileRect: tile?.1, tile: shownTile)
                if revealLens {
                    LensReveal(image: rendered, edit: edit, source: frame.id) { surface($0) }
                } else {
                    surface(rendered)
                }
            }
            if let error {
                Text(error).font(.caption).padding().background(.black.opacity(0.8))
            } else if image == nil {
                ProgressView().tint(FilmIdentity.signal).controlSize(.small)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if refining { ProgressView().controlSize(.small).padding(10) }
            else if paused && resolution == .native && image != nil {
                Text("Preview").font(.caption).padding(6).background(.black.opacity(0.7))
                    .accessibilityLabel("Showing preview to conserve memory")
            }
        }
        .task(id: proofKey, priority: secondary ? .utility : .userInitiated) {
            error = nil
            do {
                let first: Resolution = resolution == .interactive ? .interactive : .proof
                if secondary, let hit = await Darkroom.shared.cachedProof(frame, edit, resolution: first) {
                    try Task.checkCancellation()
                    image = hit
                    if nativeTile?.0.key != nativeKey { nativeTile = nil }
                    return
                }
                // Leave the queue open for the active picture during loads and edits.
                if secondary { try await Task.sleep(for: .milliseconds(65)) }
                let proof = try await Darkroom.shared.develop(frame, edit, resolution: first)
                try Task.checkCancellation()
                image = proof
                if nativeTile?.0.key != nativeKey { nativeTile = nil }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; refining = false }
            }
        }
        // Fit and zoom share the same proof, but only the idle main canvas
        // should prewarm a native negative. Zoom cancels this wait.
        .task(id: warm, priority: .utility) {
            guard warm != nil else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            guard !Task.isCancelled, !paused else { return }
            await Darkroom.shared.warmNative(frame, edit)
        }
        .task(id: pending, priority: .userInitiated) {
            refining = false
            guard let request = pending, let pane else { return }
            do {
                error = nil
                // Wait past the zoom transition and rapid zoom-in/out bounces before
                // starting a native RAW decode or tiled GPU render.
                try await Task.sleep(for: .milliseconds(260))
                try Task.checkCancellation()
                if let tile = nativeTile, !tile.1.intersects(crop) { nativeTile = nil }
                refining = true
                let token = pad_zoom_begin(pane.rawValue)
                let (covered, tile) = try await withTaskCancellationHandler {
                    try await Darkroom.shared.developRegion(frame, edit, visible: request.region, cancelToken: token)
                } onCancel: {
                    pad_zoom_cancel_token(token)
                }
                try Task.checkCancellation()
                guard !paused else { return }
                nativeTile = (request, covered, tile)
                refining = false
            } catch is RawMemoryFailure {
                // Keep the current proof and wait for a new view. Retrying
                // the same allocation immediately adds more pressure.
                if !Task.isCancelled { pauseRefinement() }
            } catch is CancellationError {
                if !Task.isCancelled { refining = false }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; refining = false }
            }
        }
        .onChange(of: key) { old, next in
            if paused { paused = false }
            if nativeTile?.0.key != nativeKey { nativeTile = nil }
            // A covered tile and Fit both have a nil pending request. Release
            // scratch on the actual transition, even when the task ID is unchanged.
            if old.resolution == .native && next.resolution != .native {
                nativeTile = nil
                error = nil
                refining = false
                Task { await Darkroom.shared.trimNativeScratch() }
            }
        }
        .onChange(of: crop) { if paused { paused = false } }
        .onChange(of: overlayMode, initial: true) { _, _ in refreshOverlay() }
        .onChange(of: image.map(ObjectIdentifier.init)) { _, _ in refreshOverlay() }
        .onChange(of: nativeTile.map { ObjectIdentifier($0.2) }) { _, _ in refreshOverlay() }
        .onDisappear {
            let hadTile = nativeTile != nil
            nativeTile = nil
            overlayBase = nil
            overlayTile = nil
            error = nil
            image = nil
            if pane != nil && (hadTile || resolution == .native) {
                Task { await Darkroom.shared.trimNativeScratch() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            guard pane != nil else { return }
            // Clearing the tile alone makes the same region eligible again.
            // Wait for new framing or an edit before requesting native pixels.
            pauseRefinement()
        }
    }

    private func refreshOverlay() {
        let mode = overlayMode
        guard mode != .none else {
            overlayBase = nil
            overlayTile = nil
            return
        }
        func makeOverlay(_ src: CGImage) -> CGImage? {
            switch mode {
            case .none:
                return nil
            case .clipping:
                return ScanClippingOverlay.apply(to: src)
            case .tonalMask(let zone, _, _, _):
                return ScanTonalMaskOverlay.apply(to: src, finish: tonalMaskFinish, zone: zone)
            }
        }
        if let image {
            if overlayBase?.0 !== image || overlayBase?.1 != mode {
                overlayBase = makeOverlay(image).map { (image, mode, $0) }
            }
        } else {
            overlayBase = nil
        }
        if let tile = nativeTile?.2, resolution == .native && nativeTile?.0.key == nativeKey {
            if overlayTile?.0 !== tile || overlayTile?.1 != mode {
                overlayTile = makeOverlay(tile).map { (tile, mode, $0) }
            }
        } else {
            overlayTile = nil
        }
    }

    private func pauseRefinement() {
        paused = true
        refining = false
        nativeTile = nil
    }
}

extension Session {
    func printView(edit custom: Edit? = nil, stock alternate: Stock? = nil, native: Bool = false,
                   revealLens: Bool = false, crop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                   destRect: CGRect? = nil, pane: PrintView.Pane? = nil, moving: Bool = false) -> PrintView {
        var value = custom ?? live
        if let alternate, let index = frame.stocks.firstIndex(where: { $0.id == alternate.id }), index != value.index || value.virtual != nil {
            value.virtual = nil
            value.selectStock(index)
            value.paper = nil
            value.frozen = nil
        }
        return PrintView(frame: frame, edit: value, crop: crop, destRect: destRect,
                         resolution: audition != nil ? .interactive : (native && !adjusting ? .native : .proof),
                         revealLens: revealLens, pane: pane, moving: moving || adjusting)
    }
    func variant(_ value: Double, axis: Control) -> PrintView {
        var trial = edit
        if let finishPreview { trial.finish = finishPreview }
        trial.manual[axis] = value
        if trial.pins.contains(axis), value != edit.offset(axis) { trial.frozen = nil }
        return printView(edit: trial)
    }
    var baseline: PrintView {
        let baselineStock = frame.stocks.first { $0.id == "natural" }
            ?? frame.stocks.first { $0.id == "neutral" }
            ?? stock
        return printView(edit: Edit(crop: edit.crop, autoExposure: edit.autoExposure,
                                    rawExposure: edit.rawExposure, rawProfileVersion: edit.rawProfileVersion,
                                    rawChromaClean: edit.rawChromaClean, rawNoiseVersion: edit.rawNoiseVersion,
                                    rawBradford: edit.rawBradford, lensShading: edit.lensShading,
                                    replayAnchor: edit.replayAnchor,
                                    assisted: false), stock: baselineStock)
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
                    .overlay {
                        if !immersive {
                            OpticalPhotoFiducials()
                                .padding(2)
                        }
                    }
                if space != .none {
                    DetailView(session: session, main: main, power: $power)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if layout.compact && !immersive && space == .none && port.split(true) != .none {
                    Button { session.detailVisible = true } label: {
                        Label("Detail", systemImage: "viewfinder")
                            .foregroundStyle(.white)
                            .padding(12).contentShape(Rectangle())
                    }.background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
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
                session.printView(native: power > 3, crop: crop, pane: .detail, moving: dragging || pinch != 1)
                    .aspectRatio(crop.width * main.aspect / max(0.0001, crop.height), contentMode: .fit)
                    .frame(width: size.width, height: size.height)
                    .clipped().contentShape(Rectangle())
                    .overlay { OpticalPhotoFiducials().padding(2) }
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
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.white.opacity(0.68))
                .fixedSize()
            Spacer(minLength: 8)
            ForEach(stops, id: \.self) { stop in
                let selected = abs(level - CGFloat(stop)) < 0.05
                Button { power = CGFloat(stop) } label: {
                    Text("\(stop)×").foregroundStyle(selected ? FilmIdentity.signal : Color.white.opacity(0.68))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("detail-\(stop)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 17).padding(.horizontal, 6)
            Button { session.detailVisible = false } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Hide detail")
        }.font(.system(size: 14, weight: .medium, design: .monospaced))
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
    let moving: Bool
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
        session.printView(native: native, revealLens: true, crop: region, destRect: rect, pane: .main, moving: moving)
            .frame(width: port.size.width, height: port.size.height)
            .overlay(alignment: .topLeading) {
                if !immersive && !visible.isEmpty {
                    ZStack(alignment: .topLeading) {
                        Brackets(crop: crop.relative(to: region))
                        if let box = Framing(session.edit.crop).visible(session.edit.subject, sourceSize: session.frame.size, geometry: session.edit.geometry), session.edit.assisted {
                            let subject = box.relative(to: region)
                            Rectangle().stroke(FilmIdentity.signal, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: visible.width * subject.width, height: visible.height * subject.height)
                                .position(x: visible.width * subject.midX, y: visible.height * subject.midY)
                        }
                    }
                    .frame(width: visible.width, height: visible.height)
                    .clipped()
                    .offset(x: visible.minX, y: visible.minY)
                }
            }
            .overlay(alignment: .topLeading) {
                if !immersive && session.showBurnGuides, let burn = session.live.activeEnlargerBurn {
                    EnlargerBurnOverlay(
                        burn: burn,
                        onChange: { next in
                            session.update(historyLabel: "Enlarger Burn", coalesceKey: "burn-canvas") {
                                $0.enlargerBurn = next.isActive ? next : nil
                            }
                        },
                        onDragStateChange: { active in
                            if active { session.beginDrag(coalesceKey: "burn-canvas") }
                            else { session.endDrag() }
                        }
                    )
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .clipped()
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
                           moving: pinch != nil || motion != .zero,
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
        .accessibilityActivationPoint(.center)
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
