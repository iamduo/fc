// Shared Film Computer mark. iPadOS supplies its own mask. The Mac
// icon includes the inset and silhouette required by the desktop.
import CoreGraphics
import Foundation
import ImageIO

let desktop = CommandLine.arguments.contains("--mac")
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let face = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                     bytesPerRow: 4096, space: rgb, bitmapInfo: (desktop ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
func ink(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    let values = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: values + [alpha])!
}
func wash(_ inks: [CGColor], _ from: CGPoint, _ to: CGPoint) {
    let fill = CGGradient(colorsSpace: rgb, colors: inks as CFArray, locations: nil)!
    face.drawLinearGradient(fill, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

if desktop {
    let path = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 186, cornerHeight: 186, transform: nil)
    face.saveGState()
    face.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: ink(0x000000, 0.44))
    face.addPath(path)
    face.fillPath()
    face.restoreGState()
    face.addPath(path)
    face.clip()
    face.translateBy(x: 100, y: 100)
    face.scaleBy(x: 824.0/1024, y: 824.0/1024)
}

wash([ink(0x323336), ink(0x18191c), ink(0x08090b)], .init(x: 300, y: 1100), .init(x: 720, y: 50))
for i in 0..<3 {
    face.saveGState()
    face.translateBy(x: 137 + 194 * CGFloat(i), y: 268)
    let plate = CGMutablePath()
    plate.move(to: .init(x: 0, y: 0))
    plate.addLine(to: .init(x: 216, y: 488))
    plate.addLine(to: .init(x: 362, y: 488))
    plate.addLine(to: .init(x: 146, y: 0))
    plate.closeSubpath()
    let accent = i == 2
    face.saveGState()
    face.setShadow(offset: .init(width: 0, height: -14), blur: 22, color: ink(0x000000, 0.82))
    face.addPath(plate)
    face.setFillColor(ink(accent ? 0xb43106 : 0x77787a))
    face.fillPath()
    face.restoreGState()
    face.translateBy(x: 0, y: 6)
    face.addPath(plate)
    face.clip()
    let colors = accent ? [0xffa344, 0xff6713, 0xff4605] : [0xffffff, 0xf4f3ee, 0xb9babc]
    wash(colors.map { ink($0) }, .init(x: 95, y: 465), .init(x: 246, y: 20))
    face.addPath(plate)
    face.setLineWidth(5)
    face.setStrokeColor(ink(0xffffff, accent ? 0.27 : 0.65))
    face.strokePath()
    face.restoreGState()
}

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let png = CGImageDestinationCreateWithURL(destination as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(png, face.makeImage()!, nil)
precondition(CGImageDestinationFinalize(png))
