import AppKit
import SwiftUI

@main struct FieldChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        for axis in AxisControl.allCases {
            var edit = Edit()
            axis.write(-20, to: &edit)
            precondition(axis.read(edit) == axis.range.lowerBound)
            axis.write(20, to: &edit)
            precondition(axis.read(edit) == axis.range.upperBound)
            axis.write(0.144, to: &edit)
            precondition(axis.read(edit) == 0.14)
            axis.write(axis.read(Edit()), to: &edit)
            precondition(edit == Edit())
        }
        precondition(!AxisControl.paper.available("reversal"))
        precondition(!AxisControl.grain.available("neutral"))
        precondition(Set(Stock.all.filter { $0.material == "reversal" }.map(\.id)) == Set(slideStocks.map(\.0)))

        func capture(_ host: NSView, _ name: String) throws {
            guard let raster = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Problem("Missing image") }
            host.cacheDisplay(in: host.bounds, to: raster)
            try raster.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".work/field-" + name + ".png"))
        }
        for system in [true, false] {
            let guide = NSHostingView(rootView: InstrumentGuide(system: system))
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: guide.fittingSize),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
            panel.contentView = guide
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guide.layoutSubtreeIfNeeded()
            try capture(guide, system ? "system" : "guide")
        }
        // Keep a clean checkout testable without a public sample or a private photograph.
        func testFrame() throws -> URL {
            let url = URL(fileURLWithPath: ".work/field-ramp.png")
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 740, pixelsHigh: 960,
                                       bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 24)!
            for y in 0..<rep.pixelsHigh {
                let row = rep.bitmapData!.advanced(by: rep.bytesPerRow * y)
                for x in 0..<rep.pixelsWide {
                    row[x * 3] = UInt8(255 * y / rep.pixelsHigh)
                    row[x * 3 + 1] = UInt8(255 * x / rep.pixelsWide)
                    row[x * 3 + 2] = 255 - row[x * 3]
                }
            }
            try rep.representation(using: .png, properties: [:])!.write(to: url)
            return url
        }
        let m = Studio()
        let file = try CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : testFrame()
        m.load(file)
        let host = NSHostingView(rootView: FieldCamera(m: m, titleInset: 26))
        let frame = NSRect(x: 0, y: 0, width: 1344, height: 912)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = frame
        func settle(_ name: String) throws {
            let deadline = Date().addingTimeInterval(80)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                if !m.error.isEmpty { throw Problem(m.error) }
                if Date() > deadline { throw Problem("Timeout " + name) }
            } while m.waiting || (["current", "unassisted"].contains(m.mode) && !m.settled)
            print(name, m.mode, m.status, m.viewport, m.meta)
            try capture(host, name)
        }
        try settle("develop")
        precondition(m.hasImage && m.viewport.width > 800)
        let fresh = Edit(for: file)
        precondition(m.edit == fresh && !fresh.autoExposure && fresh.assist == !m.isRaw)
        func dial(in view: NSView) -> WheelInput.Wheel? {
            if let wheel = view as? WheelInput.Wheel { return wheel }
            for child in view.subviews { if let match = dial(in: child) { return match } }
            return nil
        }
        guard let wheel = dial(in: host) else { throw Problem("Missing wheel") }
        let center = wheel.convert(CGPoint(x: wheel.bounds.midX, y: wheel.bounds.midY), to: nil)
        precondition(window.contentView?.hitTest(center) === wheel)
        func mouse(_ kind: NSEvent.EventType, dx: Double = 0, count: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: kind, location: .init(x: center.x + dx, y: center.y),
                               modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: count, pressure: 1)!
        }
        wheel.mouseDown(with: mouse(.leftMouseDown))
        wheel.mouseDragged(with: mouse(.leftMouseDragged, dx: 65))
        wheel.mouseUp(with: mouse(.leftMouseUp))
        precondition(m.edit.manual["film_ev"] == 1)
        wheel.mouseDown(with: mouse(.leftMouseDown, count: 2))
        wheel.mouseUp(with: mouse(.leftMouseUp))
        precondition(m.edit == fresh)
        let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                             wheel1: 65, wheel2: 0, wheel3: 0)!
        wheel.scrollWheel(with: NSEvent(cgEvent: scroll)!)
        precondition(m.edit.manual["film_ev"] == 0.6)
        wheel.input.reset()
        precondition(m.edit == fresh)
        m.setMode("unassisted")
        try settle("manual")
        precondition(m.edit == fresh)
        m.setMode("proof")
        try settle("proof")
        precondition(m.edit == fresh)
        m.setMode("compare")
        try settle("compare")
        precondition(m.presentation.items.count == 4)
        m.setMode("strips")
        try settle("strips")
        precondition(m.presentation.items.count == 3)
        window.setContentSize(NSSize(width: 1000, height: 672))
        m.edit.manual["film_ev"] = 0.4
        m.select("reversal")
        try settle("small")
        precondition(m.edit.manual["film_ev"] == 0.4)
        m.lock("film_ev")
        let pinned = m.edit.manual["film_ev"]
        m.edit.slide_stock = "velvia100"
        m.edit.filter_81c = true
        m.changed()
        try settle("filtered")
        precondition(m.values["film_ev"] == pinned)
        m.magnify(1)
        try settle("detail")
        precondition(m.presentation.region != nil)
        m.fitPhoto()
        m.select("neutral")
        try settle("neutral")
        precondition(m.mode == "current")
        print("Field controls and proof surfaces passed.")
    }
}
