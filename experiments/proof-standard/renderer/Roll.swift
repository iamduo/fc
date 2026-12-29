import Foundation
import ImageIO
import UniformTypeIdentifiers

// swift Roll.swift roll.jpg .work/render
// Sample the nine 3:2 frames in reading order. Each has an inset to exclude seams.
guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: swift Roll.swift roll.jpg output-directory")
}
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let files = FileManager.default
try files.createDirectory(at: output, withIntermediateDirectories: true)
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let sheet = CGImageSourceCreateImageAtIndex(source, 0, nil),
      sheet.width == 1536, sheet.height == 1024 else {
    fatalError("Expected a 1536 × 1024 sheet.")
}
for index in 0..<9 {
    let rect = CGRect(x: (index % 3) * 512 + 7, y: (index / 3) * 341 + 5, width: 498, height: 332)
    let url = output.appendingPathComponent("\(index + 1).png")
    let buffer = NSMutableData()
    guard let image = sheet.cropping(to: rect),
          let dest = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Cannot sample frame \(index + 1).")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("PNG encoding failed.") }
    if files.fileExists(atPath: url.path) {
        guard try Data(contentsOf: url) == buffer as Data else {
            fatalError("Different source already present at \(url.lastPathComponent)")
        }
    } else {
        try (buffer as Data).write(to: url, options: .withoutOverwriting)
    }
    print(url.lastPathComponent, rect)
}
