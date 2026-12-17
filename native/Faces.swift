import Foundation
import Vision
import CoreGraphics
import CoreML

private let cs = CGColorSpace(name: CGColorSpace.sRGB)!
private let cpuDevice: MLComputeDevice? = {
    if #available(macOS 14.0, *) {
        return MLComputeDevice.allComputeDevices.first {
            if case .cpu = $0 { return true }
            return false
        }
    }
    return nil
}()

private func detectFaces(width w: Int, height h: Int, data: Data) throws -> Data {
    guard w > 1, h > 1, w <= 4096, h <= 4096, data.count == w * h * 3,
          let source = CGDataProvider(data: data as CFData),
          let frame = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: 3 * w,
                              space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else { exit(65) }
    let request = VNDetectFaceRectanglesRequest()
    if #available(macOS 14.0, *), let cpu = cpuDevice {
        request.setComputeDevice(cpu, for: .main)
    }
    try VNImageRequestHandler(cgImage: frame, orientation: .up, options: [:]).perform([request])
    let boxes = (request.results ?? []).map { obs -> [Double] in
        let b = obs.boundingBox
        return [Double(b.minX), Double(1 - b.maxY), Double(b.width), Double(b.height), Double(obs.confidence)]
    }
    return try JSONEncoder().encode(boxes)
}

private func readExact(_ count: Int, from handle: FileHandle) -> Data? {
    var result = Data()
    result.reserveCapacity(count)
    while result.count < count {
        guard let chunk = try? handle.read(upToCount: count - result.count), !chunk.isEmpty else {
            return nil
        }
        result.append(chunk)
    }
    return result
}

// Accept an 8-bit sRGB RGB buffer over stdin. No original leaves this computer.
let args = CommandLine.arguments
if args.count == 2 && args[1] == "--daemon" {
    let stdin = FileHandle.standardInput
    let stdout = FileHandle.standardOutput
    while let header = readExact(8, from: stdin) {
        let w = Int(header.withUnsafeBytes { $0.load(fromByteOffset: 0, as: UInt32.self).littleEndian })
        let h = Int(header.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).littleEndian })
        guard w > 1, h > 1, w <= 4096, h <= 4096,
              let pixels = readExact(w * h * 3, from: stdin) else { exit(65) }
        do {
            var encoded = try autoreleasepool { try detectFaces(width: w, height: h, data: pixels) }
            encoded.append(10)
            stdout.write(encoded)
        } catch {
            FileHandle.standardError.write(Data(error.localizedDescription.utf8))
            exit(70)
        }
    }
    exit(0)
}

guard args.count == 3, let w = Int(args[1]), let h = Int(args[2]),
      w > 1, h > 1, w <= 4096, h <= 4096 else { exit(64) }
let data = FileHandle.standardInput.readDataToEndOfFile()
do {
    FileHandle.standardOutput.write(try detectFaces(width: w, height: h, data: data))
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(70)
}
