import SwiftUI

/// Interactive on-canvas Optical Instrument v3 handles for Enlarger-Space Optical Dodge & Burn.
/// Geometry matches `OpticalLabCore.hpp::evalEnlargerBurnEV` and `Preview.metal::evalEnlargerBurnEV`
/// identically in normalized `[0, 1] x [0, 1]` photograph coordinates.
struct EnlargerBurnOverlay: View {
    let burn: EnlargerBurn
    let onChange: (EnlargerBurn) -> Void
    var onDragStateChange: ((Bool) -> Void)? = nil

    @State private var dragStart: EnlargerBurn? = nil

    private var handleHit: CGFloat {
        #if os(iOS)
        return 44
        #else
        return 28
        #endif
    }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(hi, max(lo, v))
    }

    private func gradCenterUV(_ b: EnlargerBurn) -> CGPoint {
        let ang = b.grad_angle * .pi / 180.0
        let delta = b.grad_y - 0.5
        return CGPoint(x: 0.5 - delta * sin(ang), y: 0.5 + delta * cos(ang))
    }

    private func gradLineEndpoints(t: Double, angleDeg: Double, size: CGSize) -> (CGPoint, CGPoint) {
        let ang = angleDeg * .pi / 180.0
        let nx = -sin(ang), ny = cos(ang)
        let dx = cos(ang), dy = sin(ang)
        let delta = t - 0.5
        let cx = 0.5 + delta * nx
        let cy = 0.5 + delta * ny
        let span = 1.6
        let p0 = CGPoint(x: (cx - span * dx) * size.width, y: (cy - span * dy) * size.height)
        let p1 = CGPoint(x: (cx + span * dx) * size.width, y: (cy + span * dy) * size.height)
        return (p0, p1)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let showGrad = abs(burn.grad_ev) > 1e-4
            let showRad = abs(burn.rad_ev) > 1e-4

            ZStack {
                // Vector guide lines & ellipses (non-hit-testing)
                Canvas { ctx, size in
                    if showGrad {
                        let (m0, m1) = gradLineEndpoints(t: burn.grad_y, angleDeg: burn.grad_angle, size: size)
                        var mid = Path(); mid.move(to: m0); mid.addLine(to: m1)
                        ctx.stroke(mid, with: .color(.black.opacity(0.55)), lineWidth: 3.0)
                        ctx.stroke(mid, with: .color(FilmIdentity.signal), lineWidth: 1.5)

                        let f = max(burn.grad_feather, 0.05)
                        for offset in [-0.5 * f, 0.5 * f] {
                            let (a, b) = gradLineEndpoints(t: burn.grad_y + offset, angleDeg: burn.grad_angle, size: size)
                            var edge = Path(); edge.move(to: a); edge.addLine(to: b)
                            ctx.stroke(edge, with: .color(.black.opacity(0.42)),
                                       style: StrokeStyle(lineWidth: 2.2, dash: [5, 4]))
                            ctx.stroke(edge, with: .color(FilmIdentity.signal.opacity(0.80)),
                                       style: StrokeStyle(lineWidth: 1.1, dash: [5, 4]))
                        }
                    }

                    if showRad {
                        let cx = burn.rad_x * size.width
                        let cy = burn.rad_y * size.height
                        let rx = burn.rad_radius * size.width
                        let ry = burn.rad_radius * size.height
                        let mainRect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
                        let mainPath = Path(ellipseIn: mainRect)
                        ctx.stroke(mainPath, with: .color(.black.opacity(0.55)), lineWidth: 3.0)
                        ctx.stroke(mainPath, with: .color(FilmIdentity.signal), lineWidth: 1.5)

                        let f = max(burn.rad_feather, 0.05)
                        for rOff in [-0.5 * f, 0.5 * f] {
                            let rr = burn.rad_radius + rOff
                            if rr > 0.01 {
                                let ex = rr * size.width, ey = rr * size.height
                                let p = Path(ellipseIn: CGRect(x: cx - ex, y: cy - ey, width: ex * 2, height: ey * 2))
                                ctx.stroke(p, with: .color(.black.opacity(0.40)),
                                           style: StrokeStyle(lineWidth: 2.0, dash: [5, 4]))
                                ctx.stroke(p, with: .color(FilmIdentity.signal.opacity(0.75)),
                                           style: StrokeStyle(lineWidth: 1.0, dash: [5, 4]))
                            }
                        }
                    }
                }
                .allowsHitTesting(false)

                // Graduated handles
                if showGrad {
                    let cUV = gradCenterUV(burn)
                    let cx = clamp(cUV.x, 0.06, 0.94) * w
                    let cy = clamp(cUV.y, 0.06, 0.94) * h
                    let ang = burn.grad_angle * .pi / 180.0
                    let dirX = cos(ang), dirY = sin(ang)
                    let nX = -sin(ang), nY = cos(ang)

                    // Center horizon drag handle + readout pill
                    let rotX = cx + min(w * 0.22, 74) * dirX
                    let rotY = cy + min(h * 0.22, 74) * dirY
                    let featherDist = max(24, 0.5 * burn.grad_feather * min(w, h))
                    let fX = clamp((cUV.x + 0.5 * burn.grad_feather * nX) * w, 18, w - 18)
                    let fY = clamp((cUV.y + 0.5 * burn.grad_feather * nY) * h, 18, h - 18)
                    let _ = featherDist

                    // Horizon center handle
                    handleDot(icon: "line.3.horizontal", primary: true)
                        .position(x: cx, y: cy)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { g in
                                    if dragStart == nil { dragStart = burn; onDragStateChange?(true) }
                                    let u = g.location.x / w
                                    let v = g.location.y / h
                                    let base = dragStart ?? burn
                                    let a = base.grad_angle * .pi / 180.0
                                    let t = (v - 0.5) * cos(a) - (u - 0.5) * sin(a) + 0.5
                                    var next = base
                                    next.grad_y = clamp((t * 1000).rounded() / 1000, 0.0, 1.0)
                                    onChange(next)
                                }
                                .onEnded { _ in dragStart = nil; onDragStateChange?(false) }
                        )

                    // Rotation handle along horizon
                    if rotX > 16 && rotX < w - 16 && rotY > 16 && rotY < h - 16 {
                        handleDot(icon: "arrow.triangle.2.circlepath", primary: false)
                            .position(x: rotX, y: rotY)
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { g in
                                        if dragStart == nil { dragStart = burn; onDragStateChange?(true) }
                                        let base = dragStart ?? burn
                                        let c = gradCenterUV(base)
                                        let du = (g.location.x / w) - c.x
                                        let dv = (g.location.y / h) - c.y
                                        var deg = atan2(dv, du) * 180.0 / .pi
                                        // Gentle snap near cardinal angles
                                        for cardinal in [-180.0, -90.0, 0.0, 90.0, 180.0] {
                                            if abs(deg - cardinal) < 2.2 { deg = cardinal; break }
                                        }
                                        var next = base
                                        next.grad_angle = clamp((deg * 10).rounded() / 10, -180.0, 180.0)
                                        onChange(next)
                                    }
                                    .onEnded { _ in dragStart = nil; onDragStateChange?(false) }
                            )
                    }

                    // Feather handle on lower transition band
                    handleDot(icon: "arrow.up.and.down", primary: false)
                        .position(x: fX, y: fY)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { g in
                                    if dragStart == nil { dragStart = burn; onDragStateChange?(true) }
                                    let base = dragStart ?? burn
                                    let u = g.location.x / w
                                    let v = g.location.y / h
                                    let a = base.grad_angle * .pi / 180.0
                                    let t = (v - 0.5) * cos(a) - (u - 0.5) * sin(a) + 0.5
                                    let feather = clamp(abs(t - base.grad_y) * 2.0, 0.05, 0.80)
                                    var next = base
                                    next.grad_feather = (feather * 1000).rounded() / 1000
                                    onChange(next)
                                }
                                .onEnded { _ in dragStart = nil; onDragStateChange?(false) }
                        )

                    // Graduated EV pill
                    evPill(String(format: "GRAD %+.2f EV", burn.grad_ev))
                        .position(x: clamp(cx, 62, w - 62), y: max(20, cy - 26))
                        .allowsHitTesting(false)
                }

                // Radial handles
                if showRad {
                    let rx = clamp(burn.rad_x, 0.02, 0.98) * w
                    let ry = clamp(burn.rad_y, 0.02, 0.98) * h
                    let edgeX = clamp((burn.rad_x + burn.rad_radius) * w, 16, w - 16)
                    let edgeY = ry
                    let fY = clamp((burn.rad_y + burn.rad_radius + 0.5 * burn.rad_feather) * h, 16, h - 16)

                    // Center position handle
                    handleDot(icon: "plus", primary: true)
                        .position(x: rx, y: ry)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { g in
                                    if dragStart == nil { dragStart = burn; onDragStateChange?(true) }
                                    var next = dragStart ?? burn
                                    next.rad_x = clamp((Double(g.location.x / w) * 1000).rounded() / 1000, 0.0, 1.0)
                                    next.rad_y = clamp((Double(g.location.y / h) * 1000).rounded() / 1000, 0.0, 1.0)
                                    onChange(next)
                                }
                                .onEnded { _ in dragStart = nil; onDragStateChange?(false) }
                        )

                    // Radius resize handle
                    handleDot(icon: "arrow.left.and.right", primary: false)
                        .position(x: edgeX, y: edgeY)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { g in
                                    if dragStart == nil { dragStart = burn; onDragStateChange?(true) }
                                    let base = dragStart ?? burn
                                    let du = Double(g.location.x / w) - base.rad_x
                                    let dv = Double(g.location.y / h) - base.rad_y
                                    let r = clamp(hypot(du, dv), 0.05, 1.0)
                                    var next = base
                                    next.rad_radius = (r * 1000).rounded() / 1000
                                    onChange(next)
                                }
                                .onEnded { _ in dragStart = nil; onDragStateChange?(false) }
                        )

                    // Radial feather handle
                    handleDot(icon: "arrow.up.and.down", primary: false)
                        .position(x: rx, y: fY)
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { g in
                                    if dragStart == nil { dragStart = burn; onDragStateChange?(true) }
                                    let base = dragStart ?? burn
                                    let du = Double(g.location.x / w) - base.rad_x
                                    let dv = Double(g.location.y / h) - base.rad_y
                                    let dist = hypot(du, dv)
                                    let f = clamp(abs(dist - base.rad_radius) * 2.0, 0.05, 0.80)
                                    var next = base
                                    next.rad_feather = (f * 1000).rounded() / 1000
                                    onChange(next)
                                }
                                .onEnded { _ in dragStart = nil; onDragStateChange?(false) }
                        )

                    // Radial EV pill
                    evPill(String(format: "%@ %+.2f EV", burn.rad_invert ? "EDGE" : "RAD", burn.rad_ev))
                        .position(x: clamp(rx, 62, w - 62), y: max(20, ry - 26))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }

    private func handleDot(icon: String, primary: Bool) -> some View {
        let dotSize: CGFloat = primary ? 22 : 18
        return ZStack {
            Circle()
                .fill(Color.black.opacity(0.78))
                .frame(width: dotSize, height: dotSize)
                .overlay(Circle().strokeBorder(FilmIdentity.signal, lineWidth: primary ? 1.8 : 1.3))
                .shadow(color: .black.opacity(0.45), radius: 3)
            Image(systemName: icon)
                .font(.system(size: primary ? 9.5 : 8.5, weight: .semibold))
                .foregroundStyle(FilmIdentity.signal)
        }
        .frame(width: handleHit, height: handleHit)
        .contentShape(Circle())
    }

    private func evPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(FilmIdentity.signal)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.76), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(FilmIdentity.signal.opacity(0.45), lineWidth: 0.8))
    }
}
