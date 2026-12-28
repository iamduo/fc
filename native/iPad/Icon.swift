// Shared Film Computer mark. iPadOS supplies its own mask. The Mac
// icon includes the inset and silhouette required by the desktop.
import CoreGraphics
import Foundation
import ImageIO

@main
struct AppIcon {
    static func main() {
        let field = CommandLine.arguments.contains("--field")
        let desktop = field || CommandLine.arguments.contains("--mac")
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

        let shell = field ? [0xececec, 0xd1d1cf, 0xb5b5b5] : [0xfafaf8, 0xeaeae7, 0xccccca]
        wash(shell.map { ink($0) }, .init(x: 300, y: 1100), .init(x: 720, y: 50))
        face.translateBy(x: 0, y: 1024)
        face.scaleBy(x: 1, y: -1)
        face.setShadow(offset: CGSize(width: 0, height: -10), blur: 16, color: ink(0x000000, 0.36))
        if !field {
            face.setFillColor(ink(0x121212))
            face.fillEllipse(in: CGRect(x: 84, y: 84, width: 856, height: 856))
            face.setShadow(offset: .zero, blur: 0, color: nil)
        }
        FilmIdentity.drawMark(in: face, rect: CGRect(x: 128, y: 128, width: 768, height: 768),
                              monochrome: field)

        let destination = URL(fileURLWithPath: CommandLine.arguments[1])
        let png = CGImageDestinationCreateWithURL(destination as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(png, face.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(png))
    }
}
