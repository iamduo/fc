import SwiftUI

struct CropEditor: View {
    let size: CGSize
    let current: [Double]?
    let currentGeometry: CropGeometry?
    let load: () async throws -> (CGImage, CGRect?)
    let apply: ([Double]?, CropGeometry?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var camera: CGRect?
    @State private var failure: String?
    @State private var box = Framing.full
    @State private var baseBox = Framing.full
    @State private var geometry = CropGeometry.identity
    @State private var start: CGRect?
    @State private var ratio: CGFloat?
    @State private var title = "Free"
    @State private var straightening = false

    init(size: CGSize, current: [Double]?, currentGeometry: CropGeometry? = nil,
         load: @escaping () async throws -> (CGImage, CGRect?),
         apply: @escaping ([Double]?, CropGeometry?) -> Void) {
        self.size = size
        self.current = current
        self.currentGeometry = currentGeometry
        self.load = load
        self.apply = apply
    }

    private let presets = [(1,1), (5,4), (4,3), (3,2), (16,9), (2,1), (65,24)]
    private var orientedSize: CGSize { geometry.orientedSize(size) }
    private var aspect: CGFloat { orientedSize.width / max(1, orientedSize.height) }
    private var rawAspect: CGFloat { size.width / max(1, size.height) }
    private var value: [Double]? {
        let isFull = abs(box.minX) < 1e-6 && abs(box.minY) < 1e-6 && abs(box.width - 1) < 1e-6 && abs(box.height - 1) < 1e-6
        return isFull ? nil : [box.minX, box.minY, box.width, box.height]
    }
    private var canonicalGeometry: CropGeometry? { geometry.canonical }
    private var isIdentity: Bool { value == nil && canonicalGeometry == nil }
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
                Text("Crop & Straighten").font(.headline)
                Spacer()
                Button("Apply") { apply(value, canonicalGeometry); dismiss() }
                    .fontWeight(.semibold)
                    .foregroundStyle(image == nil ? FilmIdentity.silver.opacity(0.4) : FilmIdentity.signal)
                    .frame(minHeight: 36)
                    .keyboardShortcut(.defaultAction)
                    .disabled(image == nil)
            }
            Hairline()
            GeometryReader { proxy in
                let w = min(proxy.size.width, proxy.size.height * aspect)
                let h = w / max(1e-4, aspect)
                let quarterSwapped = geometry.rotate == 90 || geometry.rotate == 270
                let imgW = quarterSwapped ? h : w
                let imgH = quarterSwapped ? w : h
                ZStack {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: imgW, height: imgH)
                            .rotationEffect(.degrees(Double(geometry.rotate)))
                            .scaleEffect(x: geometry.flip_h ? -1 : 1, y: geometry.flip_v ? -1 : 1)
                            .rotationEffect(.degrees(geometry.angle))
                            .frame(width: w, height: h)
                            .clipped()
                        overlay(w, h)
                    } else if let failure {
                        Text(failure).foregroundStyle(FilmIdentity.signal)
                    } else {
                        ProgressView().tint(FilmIdentity.signal)
                    }
                }
                .frame(width: w, height: h)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }.padding(.horizontal, 12).padding(.vertical, 6)
            .accessibilityHint("Drag a corner or edge to resize, drag inside to move, or straighten below.")

            // Straighten Vernier dial (-45° to +45°)
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Text("Straighten")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(FilmIdentity.silver)
                    Spacer()
                    Button {
                        setStraightenAngle(0)
                    } label: {
                        HStack(spacing: 4) {
                            if abs(geometry.angle) >= 0.05 {
                                Image(systemName: "arrow.counterclockwise").font(.caption2)
                            }
                            Text(String(format: "%+.1f°", abs(geometry.angle) < 0.05 ? 0.0 : geometry.angle))
                                .font(.caption.monospacedDigit())
                        }
                        .foregroundStyle(abs(geometry.angle) >= 0.05 ? FilmIdentity.signal : FilmIdentity.silver)
                    }
                    .buttonStyle(.plain)
                    .disabled(abs(geometry.angle) < 0.05)
                    .accessibilityLabel("Reset straighten angle")
                    .accessibilityIdentifier("crop-straighten-reset")
                }
                StraightenDial(
                    angle: geometry.angle,
                    onChange: { next in
                        straightening = true
                        setStraightenAngle(next)
                    },
                    onEnd: {
                        straightening = false
                    }
                )
            }
            .padding(.horizontal, 4)

            // Orientation & aspect controls
            HStack(spacing: 12) {
                Menu {
                    Button("Free") { title = "Free"; ratio = nil }
                    Button("Lock current ratio") {
                        ratio = box.width / box.height
                        title = "Locked"
                    }
                    Button("Original ratio") { select("Original", aspect) }
                    if let camera, canonicalGeometry == nil {
                        Button("As shot · RAW") {
                            box = camera
                            baseBox = camera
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
                    }.frame(minWidth: 64, minHeight: 38).contentShape(Rectangle())
                }.fixedSize()

                Button {
                    let target = box.height / (box.width * aspect)
                    let label = matchedPresetLabel(for: target) ?? String(format: "%.2f:1", target)
                    select(label, target)
                } label: {
                    Image(systemName: "arrow.left.arrow.right.square")
                        .foregroundStyle(isSquare ? FilmIdentity.silver.opacity(0.35) : .white)
                        .frame(width: 36, height: 38).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSquare)
                .help("Swap width and height")
                .accessibilityLabel("Swap width and height")

                Hairline(vertical: true).frame(height: 20)

                HStack(spacing: 4) {
                    Button { rotateCCW() } label: {
                        Image(systemName: "rotate.left")
                            .frame(width: 36, height: 38).contentShape(Rectangle())
                    }
                    .help("Rotate 90° left").accessibilityLabel("Rotate 90 degrees counter-clockwise")
                    .accessibilityIdentifier("crop-rotate-ccw")

                    Button { rotateCW() } label: {
                        Image(systemName: "rotate.right")
                            .frame(width: 36, height: 38).contentShape(Rectangle())
                    }
                    .help("Rotate 90° right").accessibilityLabel("Rotate 90 degrees clockwise")
                    .accessibilityIdentifier("crop-rotate-cw")

                    Button { flipH() } label: {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            .foregroundStyle(geometry.flip_h ? FilmIdentity.signal : .white)
                            .frame(width: 36, height: 38).contentShape(Rectangle())
                    }
                    .help("Flip horizontal").accessibilityLabel("Flip horizontal")
                    .accessibilityIdentifier("crop-flip-h")

                    Button { flipV() } label: {
                        Image(systemName: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                            .foregroundStyle(geometry.flip_v ? FilmIdentity.signal : .white)
                            .frame(width: 36, height: 38).contentShape(Rectangle())
                    }
                    .help("Flip vertical").accessibilityLabel("Flip vertical")
                    .accessibilityIdentifier("crop-flip-v")
                }
                .buttonStyle(.plain)

                Spacer()
                Button("Reset") {
                    box = Framing.full
                    baseBox = Framing.full
                    geometry = .identity
                    ratio = nil
                    title = "Free"
                }
                .foregroundStyle(isIdentity ? FilmIdentity.silver.opacity(0.4) : FilmIdentity.signal)
                .disabled(isIdentity)
                .frame(minHeight: 38)
            }
            let pixels = Framing(value).pixels(size, geometry: canonicalGeometry)
            HStack(spacing: 14) {
                OpticalReticleView(mode: .horizon(degrees: geometry.angle), size: 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text("OPTICAL GATE TELEMETRY")
                        .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(FilmIdentity.silver)
                    Text(summaryLine(pixels: pixels))
                        .font(.system(size: 12, weight: .medium, design: .monospaced).monospacedDigit())
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("crop-size")
                }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(FilmIdentity.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FilmIdentity.rule, lineWidth: 0.75))
        }
        .padding(22)
        .background(FilmIdentity.surround)
        .foregroundStyle(.white)
        .tint(FilmIdentity.signal)
        .preferredColorScheme(.dark)
        .task {
            geometry = currentGeometry?.canonical ?? .identity
            box = Framing(current).rect
            baseBox = box
            do { (image, camera) = try await load() }
            catch { failure = error.localizedDescription }
        }
    }

    private func summaryLine(pixels: CGRect) -> String {
        var parts = ["\(Int(pixels.width)) × \(Int(pixels.height)) px"]
        if geometry.rotate != 0 { parts.append("\(geometry.rotate)°") }
        if geometry.flip_h { parts.append("Flip H") }
        if geometry.flip_v { parts.append("Flip V") }
        if abs(geometry.angle) >= 0.05 { parts.append(String(format: "%+.1f°", geometry.angle)) }
        return parts.joined(separator: "  ·  ")
    }

    private func setStraightenAngle(_ next: Double) {
        let clamped = min(45.0, max(-45.0, (next * 10).rounded() / 10))
        geometry.angle = abs(clamped) < 0.05 ? 0.0 : clamped
        box = Framing.inscribed(baseBox, aspect: aspect, angle: geometry.angle)
    }

    private func rotateCW() {
        geometry = geometry.rotatedCW()
        box = Framing.rotateRectCW(box)
        baseBox = Framing.rotateRectCW(baseBox)
        if let r = ratio { ratio = 1 / r }
        box = Framing.inscribed(box, aspect: aspect, angle: geometry.angle)
    }

    private func rotateCCW() {
        geometry = geometry.rotatedCCW()
        box = Framing.rotateRectCCW(box)
        baseBox = Framing.rotateRectCCW(baseBox)
        if let r = ratio { ratio = 1 / r }
        box = Framing.inscribed(box, aspect: aspect, angle: geometry.angle)
    }

    private func flipH() {
        geometry = geometry.flippedHorizontal()
        box = Framing.flipRectH(box)
        baseBox = Framing.flipRectH(baseBox)
        box = Framing.inscribed(box, aspect: aspect, angle: geometry.angle)
    }

    private func flipV() {
        geometry = geometry.flippedVertical()
        box = Framing.flipRectV(box)
        baseBox = Framing.flipRectV(baseBox)
        box = Framing.inscribed(box, aspect: aspect, angle: geometry.angle)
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
        let normRatio = target / aspect
        ratio = normRatio
        baseBox = Framing.fitted(normRatio)
        box = Framing.fitted(normRatio, aspect: aspect, angle: geometry.angle)
    }

    private func overlay(_ w: CGFloat, _ h: CGFloat) -> some View {
        let r = CGRect(x: box.minX * w, y: box.minY * h, width: box.width * w, height: box.height * h)
        let edgeW = max(12, min(28, r.width * 0.35))
        let edgeH = max(12, min(28, r.height * 0.35))
        let divisions = straightening ? 9 : 3
        return ZStack(alignment: .topLeading) {
            Path { p in
                p.addRect(CGRect(x: 0, y: 0, width: w, height: h))
                p.addRect(r)
            }.fill(.black.opacity(0.62), style: FillStyle(eoFill: true))
            Path { p in
                p.addRect(r)
                for i in 1..<divisions {
                    let frac = CGFloat(i) / CGFloat(divisions)
                    let x = r.minX + frac * r.width, y = r.minY + frac * r.height
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }.stroke(.white.opacity(straightening ? 0.55 : 0.82), lineWidth: straightening ? 0.6 : 1)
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
            let candidate: CGRect
            switch handle {
            case .move:
                let moved = CGRect(x: b.minX + dx, y: b.minY + dy, width: b.width, height: b.height)
                box = Framing.clampMove(moved, aspect: aspect, angle: geometry.angle)
                baseBox = box
                return
            case .corner(let corner):
                let left = corner % 2 == 0, top = corner < 2
                let limitX = left ? b.maxX : 1 - b.minX, limitY = top ? b.maxY : 1 - b.minY
                var x = min(limitX, max(0.04, b.width + (left ? -dx : dx)))
                var y = min(limitY, max(0.04, b.height + (top ? -dy : dy)))
                if let ratio {
                    x = min(limitX, limitY * ratio, abs(dx * w) >= abs(dy * h) ? x : y * ratio)
                    y = x / ratio
                }
                candidate = CGRect(x: left ? max(0, b.maxX - x) : b.minX,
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
                candidate = CGRect(x: max(0, b.maxX - x), y: originY, width: x, height: y)
            case .right:
                var x = min(1 - b.minX, max(0.04, b.width + dx))
                var y = b.height, originY = b.minY
                if let ratio {
                    x = min(x, ratio)
                    y = min(1, max(0.04, x / ratio))
                    x = y * ratio
                    originY = min(1 - y, max(0, b.midY - y / 2))
                }
                candidate = CGRect(x: b.minX, y: originY, width: x, height: y)
            case .top:
                var y = min(b.maxY, max(0.04, b.height - dy))
                var x = b.width, originX = b.minX
                if let ratio {
                    y = min(y, 1 / ratio)
                    x = min(1, max(0.04, y * ratio))
                    y = x / ratio
                    originX = min(1 - x, max(0, b.midX - x / 2))
                }
                candidate = CGRect(x: originX, y: max(0, b.maxY - y), width: x, height: y)
            case .bottom:
                var y = min(1 - b.minY, max(0.04, b.height + dy))
                var x = b.width, originX = b.minX
                if let ratio {
                    y = min(y, 1 / ratio)
                    x = min(1, max(0.04, y * ratio))
                    y = x / ratio
                    originX = min(1 - x, max(0, b.midX - x / 2))
                }
                candidate = CGRect(x: originX, y: b.minY, width: x, height: y)
            }
            if Framing.isInsideRotated(candidate, aspect: aspect, angle: geometry.angle) {
                box = candidate
                baseBox = candidate
            } else {
                // Binary search along segment from previous valid box to candidate
                var lo: CGFloat = 0, hi: CGFloat = 1
                var best = box
                for _ in 0..<12 {
                    let mid = (lo + hi) * 0.5
                    let interp = CGRect(
                        x: b.minX + (candidate.minX - b.minX) * mid,
                        y: b.minY + (candidate.minY - b.minY) * mid,
                        width: b.width + (candidate.width - b.width) * mid,
                        height: b.height + (candidate.height - b.height) * mid
                    )
                    if Framing.isInsideRotated(interp, aspect: aspect, angle: geometry.angle) {
                        best = interp
                        lo = mid
                    } else {
                        hi = mid
                    }
                }
                box = best
                baseBox = best
            }
        }.onEnded { _ in start = nil }
    }
}

private struct StraightenDial: View {
    let angle: Double
    let onChange: (Double) -> Void
    let onEnd: () -> Void
    @State private var dragStartAngle: Double?

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height
            let midX = w * 0.5
            let pxPerDeg: CGFloat = max(7, w / 44)
            ZStack {
                Canvas { ctx, size in
                    let minDeg = Int(floor(angle - Double(size.width * 0.5 / pxPerDeg)))
                    let maxDeg = Int(ceil(angle + Double(size.width * 0.5 / pxPerDeg)))
                    for deg in max(-45, minDeg)...min(45, maxDeg) {
                        let x = midX + CGFloat(Double(deg) - angle) * pxPerDeg
                        guard x >= 4 && x <= size.width - 4 else { continue }
                        let major = deg % 5 == 0
                        let zero = deg == 0
                        let tickH: CGFloat = zero ? 16 : (major ? 12 : 7)
                        let rect = CGRect(x: x - (major ? 0.75 : 0.5), y: size.height - tickH - 4,
                                          width: major ? 1.5 : 1.0, height: tickH)
                        ctx.fill(Path(rect), with: .color(zero ? .white : (major ? .white.opacity(0.65) : FilmIdentity.silver.opacity(0.45))))
                    }
                    // Symmetric Optical Coral chevron & hairline index needle
                    FilmIdentity.drawIndex(in: &ctx, x: midX, top: 2, height: size.height - 4)
                }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = dragStartAngle ?? angle
                        dragStartAngle = start
                        let delta = -Double(value.translation.width / pxPerDeg)
                        var next = min(45.0, max(-45.0, start + delta))
                        if abs(next) < 0.25 { next = 0 }
                        onChange(next)
                    }
                    .onEnded { _ in
                        dragStartAngle = nil
                        onEnd()
                    }
            )
            .onTapGesture(count: 2) {
                onChange(0)
                onEnd()
            }
        }
        .frame(height: 30)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(FilmIdentity.rule, lineWidth: 0.5))
        .accessibilityLabel("Straighten angle")
        .accessibilityValue(String(format: "%+.1f degrees", angle))
    }
}
