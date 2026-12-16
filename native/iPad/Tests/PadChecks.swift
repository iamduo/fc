import SwiftUI
import XCTest
@testable import FilmComputerPad

@MainActor final class PadChecks: XCTestCase {
    private func fixture() async throws -> Frame {
        if let frame = try Frame.load().first { return frame }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let chart = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 90)).pngData { ctx in
            for i in 0..<12 {
                UIColor(red: CGFloat(i)/12, green: 0.5, blue: CGFloat(12-i)/12, alpha: 1).setFill()
                ctx.fill(CGRect(x: i*10, y: 0, width: 10, height: 90))
            }
        }
        try chart.write(to: url)
        return try await Darkroom.shared.importPhoto(url)
    }

    func testRealStockRender() async throws {
        let frame = try await fixture()
        XCTAssertEqual(frame.stocks.count, 7)
        var results: Set<Data> = []
        for i in frame.stocks.indices {
            let edit = Edit(index: i)
            let decision = try await Darkroom.shared.resolve(frame, edit)
            XCTAssertEqual(decision.delta.count, 4)
            let image = try await Darkroom.shared.develop(frame, edit)
            XCTAssertEqual(image.bitsPerComponent, 16)
            XCTAssertLessThanOrEqual(max(image.width, image.height), 1440)
            results.insert(try XCTUnwrap(image.dataProvider?.data) as Data)
        }
        XCTAssertEqual(results.count, 7)
    }

    func testReferenceRAW() async throws {
        guard let folder = Bundle(for: Self.self).url(forResource: "Reference", withExtension: nil)
        else { throw XCTSkip("Run verify.py --raw to include a local reference.") }
        let source = try Data(contentsOf: folder.appendingPathComponent("reference.film.json"))
        let recipe = try JSONDecoder().decode(Recipe.self, from: source)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(files.filter { Catalog.shared.raw.contains($0.pathExtension.lowercased()) }
            .first { try Raster.digest($0) == recipe.source_sha256 })
        let room = Darkroom.shared
        let frame = try await room.importPhoto(file)
        defer { if !frame.example && Session.testing { try? FileManager.default.removeItem(at: frame.folder) } }
        XCTAssertEqual(frame.anchor, recipe.anchor_ev, accuracy: 1e-7)
        XCTAssertTrue(frame.raw)
        let proof = try await room.develop(frame, Edit(assisted: false))
        XCTAssertEqual(max(proof.width, proof.height), min(1440, max(frame.width, frame.height)))
        XCTAssertTrue(try Frame.load().contains {
            $0.id == frame.id && $0.width == frame.width && $0.height == frame.height
        })
        let saved = try recipe.replay(on: frame)
        var fresh = saved
        fresh.frozen = nil
        let d = try await room.resolve(frame, fresh)
        XCTAssertEqual(d.reason, recipe.evidence.decision.reason)
        for c in Control.allCases {
            XCTAssertEqual(d.delta[c.id] ?? 0, recipe.suggested[c.id] ?? 0, accuracy: 0.003)
        }
        let urls = try await room.export(frame, saved, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 16)
        XCTAssertEqual(image.width, frame.width)
        XCTAssertEqual(image.height, frame.height)
        let data = try XCTUnwrap(image.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(data))
        let samples = try JSONDecoder().decode([[Int]].self, from: Data(contentsOf: folder.appendingPathComponent("samples.json")))
        for sample in samples {
            let offset = image.bytesPerRow * sample[1] + image.bitsPerPixel / 8 * sample[0]
            for c in 0..<3 {
                let p = offset + c*2
                let lo = Int(pixels[p]), hi = Int(pixels[p+1])
                let value = image.bitmapInfo.contains(.byteOrder16Little) ? lo+256*hi : hi+256*lo
                XCTAssertEqual(value, sample[c+2], accuracy: 32)
            }
        }
        let attachment = XCTAttachment(data: try Data(contentsOf: urls[1]), uniformTypeIdentifier: "public.json")
        attachment.name = "Replay"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testFilesRoundTrip() async throws {
        let room = Darkroom.shared
        let frame = try await fixture()
        var edit = Edit(intent: .portrait, subject: [0.2,0.3,0.35,0.3], filter: true, index: 1)
        edit.manual[.exposure] = 0.3
        edit.pins.insert(.exposure)
        let decision = try await room.resolve(frame, edit)
        XCTAssertEqual(decision.source, "user")
        XCTAssertEqual(decision.delta["film_ev"], 0)
        var off = edit
        off.filter = false
        let same = try await room.resolve(frame, off)
        XCTAssertEqual(same, decision)
        for type in Format.allCases {
            let urls = try await room.export(frame, edit, format: type, sidecar: true)
            defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
            XCTAssertEqual(image.width, frame.width)
            XCTAssertEqual(image.height, frame.height)
            XCTAssertEqual(image.bitsPerComponent, type == .jpeg ? 8 : 16)
            let replay = try await room.readRecipe(urls[1], for: frame)
            XCTAssertEqual(replay.frozen, decision)
            XCTAssertTrue(replay.filter)
            XCTAssertEqual(replay.pins, edit.pins)
            XCTAssertEqual(replay.offset(.exposure), 0.3)
            if type == .png {
                let copy = try await room.importPhoto(urls[0])
                defer { if !copy.example && Session.testing { try? FileManager.default.removeItem(at: copy.folder) } }
                XCTAssertNotEqual(copy.id, frame.id)
                XCTAssertEqual(copy.width, image.width)
                XCTAssertTrue(try Frame.load().contains { $0.id == copy.id })
                do {
                    _ = try await room.readRecipe(urls[1], for: copy)
                    XCTFail("Allowed replay against another original")
                } catch is Failure {}
            }
        }
    }

    func testPreviewAndHistory() async throws {
        let s = Session(try await fixture())
        s.preview(0.5)
        XCTAssertEqual(s.live.offset(.exposure), 0.5)
        XCTAssertEqual(s.current, 0)
        s.preview(nil)
        XCTAssertFalse(s.canUndo)
        s.preview(0.5)
        s.preview(-0.5)
        s.apply()
        XCTAssertEqual(s.current, -0.5)
        s.undo()
        XCTAssertFalse(s.canUndo)
        s.redo()
        s.activate(.paper)
        s.nudge(0.24)
        let total = s.edit.total(.exposure, s.stock)
        s.pin(.exposure)
        s.update { $0.index = 1 }
        XCTAssertEqual(s.axis, .exposure)
        XCTAssertEqual(s.current, total, accuracy: 0.00001)
        XCTAssertFalse(s.stock.controls.contains(.paper))
        s.update { $0.assisted = false }
        XCTAssertEqual(s.edit.total(.exposure, s.stock), total, accuracy: 0.00001)
        s.update { $0.index = 0 }
        XCTAssertEqual(s.edit.offset(.paper), 0.24)
    }

    func testEdges() {
        for control in Control.allCases {
            for base in [-control.limit - 0.08, -control.limit, -0.03, 0, control.limit - 0.01, control.limit] {
                let choices = control.steps(at: base)
                XCTAssertTrue(choices.contains(base))
                XCTAssertEqual(Set(choices).count, 5)
                XCTAssertGreaterThanOrEqual(choices[0], min(base, -control.limit) - 1e-7)
                XCTAssertLessThanOrEqual(choices[4], max(base, control.limit) + 1e-7)
            }
        }
        for size in [CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210),
                     CGSize(width: 375, height: 810), CGSize(width: 1376, height: 1032)] {
            let layout = Layout(size: size)
            XCTAssertGreaterThanOrEqual(layout.tileWidth, 44)
            for aspect in [0.8, 1.85, 3.4] {
                let port = Viewport(size: size, aspect: aspect)
                for point in [CGPoint.zero, CGPoint(x: 1, y: 1)] {
                    let crop = port.crop(point: point, tileAspect: layout.tileAspect)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(crop))
                    XCTAssertEqual(crop.width * aspect / crop.height, layout.tileAspect, accuracy: 0.00001)
                }
            }
        }
    }

    func testLinkedInspection() {
        let wide = Viewport(size: CGSize(width: 1160, height: 550), aspect: 0.8)
        let upright = Viewport(size: CGSize(width: 786, height: 810), aspect: 1.85)
        XCTAssertEqual(wide.detailSpace, .trailing)
        XCTAssertEqual(upright.detailSpace, .below)
        XCTAssertEqual(Viewport(size: wide.size, aspect: 1.85).detailSpace, .none)
        for pixels: CGFloat in [640, 1700] {
            var zoom = Zoom()
            zoom.actual(.zero, port: upright, pixels: pixels, scale: 2)
            let rect = upright.area(zoom.factor, offset: zoom.offset)
            XCTAssertEqual(rect.width * 2, pixels, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(rect.minX, 0)
        }
    }

    func testLayouts() {
        for (w, h) in [(1210,834), (834,1210), (1376,1032), (375,810), (1133,744)] {
            let layout = Layout(size: CGSize(width: w, height: h))
            XCTAssertGreaterThan(layout.stripWidth, 220)
            XCTAssertGreaterThan(layout.tileWidth, 44)
        }
    }
}
