import Foundation
import Vision
import CoreGraphics
import CoreML

// Accept an 8-bit sRGB RGB buffer over stdin. No original leaves this computer.
let args = CommandLine.arguments
guard args.count == 3, let w = Int(args[1]), let h = Int(args[2]),
      w > 1, h > 1, w <= 4096, h <= 4096 else { exit(64) }
let data = FileHandle.standardInput.readDataToEndOfFile()
guard data.count == w*h*3, let source = CGDataProvider(data: data as CFData),
      let cs = CGColorSpace(name: CGColorSpace.sRGB),
      let frame = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: 3*w,
                          space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                          provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
else { exit(65) }
do {
    let request = VNDetectFaceRectanglesRequest()
    if #available(macOS 14.0, *), let cpu = MLComputeDevice.allComputeDevices.first(where: {
        if case .cpu = $0 { return true }
        return false
    }) { request.setComputeDevice(cpu, for: .main) }
    try VNImageRequestHandler(cgImage: frame, orientation: .up, options: [:]).perform([request])
    let boxes = (request.results ?? []).map { obs -> [Double] in
        let b = obs.boundingBox
        return [Double(b.minX), Double(1-b.maxY), Double(b.width), Double(b.height), Double(obs.confidence)]
    }
    FileHandle.standardOutput.write(try JSONEncoder().encode(boxes))
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(70)
}
