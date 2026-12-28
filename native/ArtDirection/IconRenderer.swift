import AppKit
import CoreGraphics
import Foundation

// Renders crisp 1024x1024 macOS app icons for Nothing FC (1) and Teenage Engineering OP-FC.
@main struct ArtIconRenderer {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            fputs("Usage: ArtIconRenderer <output.png> <--nothing|--te>\n", stderr)
            exit(1)
        }
        let dest = URL(fileURLWithPath: args[1])
        let mode = args[2]
        let size = 1024
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { exit(2) }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: 1, y: -1)

        if mode == "--nothing" {
            drawNothingIcon(in: ctx, size: CGFloat(size), cs: cs)
        } else {
            drawTEIcon(in: ctx, size: CGFloat(size), cs: cs)
        }

        guard let cg = ctx.makeImage() else { exit(3) }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { exit(4) }
        try data.write(to: dest)
    }

    static func col(_ cs: CGColorSpace, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: cs, components: [r, g, b, a])!
    }

    static func drawNothingIcon(in ctx: CGContext, size: CGFloat, cs: CGColorSpace) {
        let inset: CGFloat = 100
        let tile = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
        let path = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

        // Drop shadow
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 34, color: col(cs, 0, 0, 0, 0.45))
        ctx.addPath(path)
        ctx.setFillColor(col(cs, 0.045, 0.047, 0.052))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        // Subtle exposed substrate gradient
        let grad = CGGradient(colorsSpace: cs, colors: [
            col(cs, 0.095, 0.098, 0.106),
            col(cs, 0.032, 0.034, 0.038)
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: tile.minX, y: tile.minY),
                               end: CGPoint(x: tile.maxX, y: tile.maxY), options: [])

        // Exposed Glyph-inspired concentric optical ring traces
        ctx.setStrokeColor(col(cs, 1, 1, 1, 0.075))
        ctx.setLineWidth(4)
        ctx.strokeEllipse(in: CGRect(x: tile.midX - 310, y: tile.midY - 310, width: 620, height: 620))
        ctx.setStrokeColor(col(cs, 1, 1, 1, 0.05))
        ctx.setLineWidth(2.5)
        ctx.strokeEllipse(in: CGRect(x: tile.midX - 245, y: tile.midY - 245, width: 490, height: 490))

        // Background subtle dot-matrix substrate (18x18)
        let cols = 17
        let pitch: CGFloat = 38
        let ox = tile.midX - CGFloat(cols - 1) * pitch / 2
        let oy = tile.midY - CGFloat(cols - 1) * pitch / 2
        ctx.setFillColor(col(cs, 1, 1, 1, 0.08))
        for r in 0..<cols {
            for c in 0..<cols {
                let x = ox + CGFloat(c) * pitch
                let y = oy + CGFloat(r) * pitch
                ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
            }
        }

        // Dot-Matrix 5-Ray Film Computer Mark on exact crisp 1:2 parallel dot-matrix diagonals (zero double-dots!)
        let rays: [(Int, Int, Int, Bool)] = [
            (2, 14, 10, false),
            (5, 14, 9, false),
            (8, 14, 7, false),
            (11, 14, 5, false),
            (14, 14, 3, true)
        ]
        for (startCol, startRow, length, red) in rays {
            for s in 0..<length {
                let gx = startCol + (s / 3)
                let gy = startRow - s
                let x = ox + CGFloat(gx) * pitch
                let y = oy + CGFloat(gy) * pitch
                if red {
                    ctx.setFillColor(col(cs, 0.94, 0.14, 0.17))
                } else {
                    ctx.setFillColor(col(cs, 0.96, 0.96, 0.95))
                }
                ctx.fillEllipse(in: CGRect(x: x - 13.5, y: y - 13.5, width: 27, height: 27))
            }
        }

        // Signature Nothing Red glowing top-right optical recording dot
        let recCenter = CGPoint(x: ox + 14 * pitch, y: oy + 2 * pitch)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 28, color: col(cs, 0.843, 0.098, 0.129, 0.85))
        ctx.setFillColor(col(cs, 0.843, 0.098, 0.129))
        ctx.fillEllipse(in: CGRect(x: recCenter.x - 26, y: recCenter.y - 26, width: 52, height: 52))
        ctx.restoreGState()

        // Crisp chamfered inner bezel
        ctx.addPath(path)
        ctx.setStrokeColor(col(cs, 1, 1, 1, 0.18))
        ctx.setLineWidth(4)
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawTEIcon(in ctx: CGContext, size: CGFloat, cs: CGColorSpace) {
        let inset: CGFloat = 100
        let tile = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
        let path = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

        // Soft studio shadow
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 34, color: col(cs, 0, 0, 0, 0.34))
        ctx.addPath(path)
        ctx.setFillColor(col(cs, 0.894, 0.890, 0.874))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        // Anodized CNC Field Aluminum gradient
        let grad = CGGradient(colorsSpace: cs, colors: [
            col(cs, 0.935, 0.932, 0.918),
            col(cs, 0.875, 0.871, 0.854),
            col(cs, 0.820, 0.816, 0.798)
        ] as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: tile.minX, y: tile.minY),
                               end: CGPoint(x: tile.maxX, y: tile.maxY), options: [])

        // Recessed Black OLED Window (upper half)
        let oled = CGRect(x: tile.minX + 76, y: tile.minY + 92, width: tile.width - 152, height: 320)
        let oledPath = CGPath(roundedRect: oled, cornerWidth: 36, cornerHeight: 36, transform: nil)
        ctx.setFillColor(col(cs, 0.045, 0.048, 0.055))
        ctx.addPath(oledPath)
        ctx.fillPath()
        ctx.setStrokeColor(col(cs, 0, 0, 0, 0.55))
        ctx.setLineWidth(4)
        ctx.addPath(oledPath)
        ctx.strokePath()

        // Inside OLED: crisp TE color-coded H&D curves!
        ctx.saveGState()
        ctx.addPath(oledPath)
        ctx.clip()
        // Subtle OLED grid
        ctx.setStrokeColor(col(cs, 1, 1, 1, 0.09))
        ctx.setLineWidth(2)
        for i in 1..<6 {
            let x = oled.minX + oled.width * CGFloat(i) / 6
            ctx.move(to: CGPoint(x: x, y: oled.minY + 24))
            ctx.addLine(to: CGPoint(x: x, y: oled.maxY - 24))
        }
        ctx.strokePath()

        // 3 S-curves (Orange, Blue, Green)
        let curves: [(CGColor, CGFloat)] = [
            (col(cs, 0.24, 0.60, 0.84), -18),
            (col(cs, 0.42, 0.72, 0.43), 0),
            (col(cs, 0.95, 0.33, 0.13), 18)
        ]
        for (c, shift) in curves {
            ctx.setStrokeColor(c)
            ctx.setLineWidth(9)
            ctx.setLineCap(.round)
            for step in 0...40 {
                let t = CGFloat(step) / 40.0
                let x = oled.minX + 54 + t * (oled.width - 108)
                let s = 1.0 / (1.0 + exp(-7.5 * (t - 0.5 + shift / 260.0)))
                let y = oled.maxY - 56 - s * (oled.height - 112)
                if step == 0 { ctx.move(to: CGPoint(x: x, y: y)) }
                else { ctx.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.strokePath()
        }
        ctx.restoreGState()

        // 4 Iconic OP-1 Color-Coded Rotary Encoders (lower half, inset cleanly from squircle radius)
        let encoderColors: [(CGColor, CGFloat)] = [
            (col(cs, 0.24, 0.60, 0.84), -0.6), // Blue
            (col(cs, 0.42, 0.72, 0.43), 0.15), // Green
            (col(cs, 0.92, 0.91, 0.88), -0.2), // Bone White
            (col(cs, 0.95, 0.33, 0.13), 0.55)  // Signal Orange
        ]
        let radius: CGFloat = 58
        let span = tile.width - 236
        let cy = tile.maxY - 205
        for (idx, (cap, angle)) in encoderColors.enumerated() {
            let cx = tile.minX + 118 + span * CGFloat(idx) / 3.0
            // Recessed shadow well
            ctx.setFillColor(col(cs, 0.68, 0.67, 0.65))
            ctx.fillEllipse(in: CGRect(x: cx - radius - 8, y: cy - radius - 8, width: (radius + 8) * 2, height: (radius + 8) * 2))
            // Outer machined shaft
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 16, color: col(cs, 0, 0, 0, 0.28))
            ctx.setFillColor(cap)
            ctx.fillEllipse(in: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2))
            ctx.restoreGState()
            // Top highlight rim
            ctx.setStrokeColor(col(cs, 1, 1, 1, 0.55))
            ctx.setLineWidth(3)
            ctx.strokeEllipse(in: CGRect(x: cx - radius + 2, y: cy - radius + 2, width: (radius - 2) * 2, height: (radius - 2) * 2))
            // Inner recessed center dot + indicator notch
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.rotate(by: angle)
            ctx.setFillColor(col(cs, 0.08, 0.08, 0.09, 0.65))
            ctx.fill(CGRect(x: -5, y: -radius + 12, width: 10, height: 26))
            ctx.restoreGState()
        }

        // Outer top chamfer highlight
        ctx.addPath(path)
        ctx.setStrokeColor(col(cs, 1, 1, 1, 0.72))
        ctx.setLineWidth(5)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
