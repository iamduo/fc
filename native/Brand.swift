import SwiftUI

enum FilmIdentity {
    // Original artwork from Through the Emulsion, in a 30 × 26 box.
    private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func ink(_ hex: Int) -> CGColor {
        let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
        return CGColor(colorSpace: rgb, components: components + [1])!
    }

    private static let coral = ink(0xff815d)
    static let signal = Color(cgColor: coral)
    private static let rays: [(CGFloat, CGFloat, CGFloat, CGColor)] = [
        (1, 14, 2, ink(0x9e89ff)),
        (7, 18, 5, ink(0x5ebdff)),
        (13, 21, 10, ink(0x74e7bf)),
        (19, 24, 15, ink(0xffcf7a)),
        (25, 27, 20, coral)
    ]

    // Both app icons and in-app marks use the same top-left origin.
    static func drawMark(in context: CGContext, rect: CGRect, monochrome: Bool = false) {
        let scale = min(rect.width / 30, rect.height / 26)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX - 14 * scale, y: rect.midY - 13 * scale)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineWidth(2.7)
        let printInk = monochrome ? ink(0x1a1a1a) : nil
        for (base, x, y, color) in rays {
            context.setStrokeColor(printInk ?? color)
            context.move(to: CGPoint(x: base, y: 24))
            context.addLine(to: CGPoint(x: x, y: y))
            context.strokePath()
        }
    }

    // Only the handle leans. The hairline stays exactly on the measured value.
    static func drawIndex(in context: inout GraphicsContext, x: CGFloat) {
        let ink = GraphicsContext.Shading.color(signal)
        context.fill(Path(CGRect(x: x - 0.5, y: 12, width: 1, height: 6)), with: ink)
        var ray = Path()
        ray.move(to: CGPoint(x: x, y: 12))
        ray.addLine(to: CGPoint(x: x + 5.8, y: 1.8))
        context.stroke(ray, with: ink, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
    }
}

struct FilmMark: View {
    var width: CGFloat = 30
    var monochrome = false

    var body: some View {
        Canvas { context, size in
            context.withCGContext {
                FilmIdentity.drawMark(in: $0, rect: CGRect(origin: .zero, size: size), monochrome: monochrome)
            }
        }
        .frame(width: width, height: width * 26 / 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Film Computer")
    }
}

struct NavigationRule: View {
    var body: some View {
        Capsule().fill(.white.opacity(0.9)).frame(height: 2)
    }
}

struct StockRule: View {
    var diverged = false

    var body: some View {
        Capsule().fill(diverged ? FilmIdentity.signal : .white.opacity(0.55)).frame(width: 3)
    }
}

// The light and dark edges keep the selection legible on snow and in shadows.
struct ProofOutline: View {
    var preview = false

    var body: some View {
        ZStack {
            Rectangle().strokeBorder(.black.opacity(0.75), lineWidth: preview ? 2 : 2.5)
            Rectangle().strokeBorder(.white.opacity(preview ? 0.72 : 1), lineWidth: preview ? 1 : 1.5)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
