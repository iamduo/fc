import SwiftUI
import XCTest
@testable import FilmComputerPad

@MainActor final class PadChecks: XCTestCase {
    func testPreparedRoll() throws {
        for frame in try Frame.load() {
            XCTAssertEqual(frame.stocks.count, 7)
            for stock in frame.stocks {
                let manual = try XCTUnwrap(frame.printImage(stock, assisted: false))
                let lab = try XCTUnwrap(frame.printImage(stock, assisted: true))
                XCTAssertEqual(manual.size, lab.size)
                XCTAssertEqual(stock.lab.count, 4)
            }
        }
    }

    func testPreviewAndHistory() throws {
        let s = Session(try XCTUnwrap(Frame.load().first))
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

    func testLayouts() throws {
        let sessions = try Frame.load().map(Session.init)
        let last = sessions.count - 1
        func capture(_ name: String, _ w: CGFloat, _ h: CGFloat, _ i: Int, _ mode: Mode) throws {
            let scene = Studio(sessions: sessions, index: i, mode: mode)
                .frame(width: w, height: h).environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: scene)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size, CGSize(width: w, height: h))
            let attachment = XCTAttachment(image: image, quality: .original)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        sessions[0].nudge(0.2)
        try capture("Develop", 1210, 834, 0, .develop)
        try capture("Portrait", 834, 1210, last, .develop)
        try capture("Side", 1210, 834, last, .develop)
        try capture("Below", 834, 1210, 0, .develop)
        try capture("Compare", 1210, 834, 0, .compare)
        try capture("Strips", 1376, 1032, last, .strips)
        try capture("Narrow", 375, 810, last, .develop)
        try capture("Mini", 1133, 744, 0, .develop)
    }
}
