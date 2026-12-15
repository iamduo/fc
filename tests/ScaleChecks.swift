import AppKit
import SwiftUI

@main struct ScaleChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let studio = Studio(), scale = VisualScale()
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let view = NSHostingView(rootView: Desktop(m: studio, scale: scale, titleInset: 24))
        let size = NSRect(x: 0, y: 0, width: 1536, height: 1024)
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.frame = size

        func settle(_ name: String, capture: Bool = false) throws {
            let end = Date().addingTimeInterval(60)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.06))
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                if !studio.error.isEmpty { throw Problem(studio.error) }
                if !scale.problem.isEmpty { throw Problem(scale.problem) }
                if Date() > end { throw Problem("Timeout " + name) }
            } while studio.waiting || scale.rendered != scale.key(studio) ||
                        (["current", "unassisted"].contains(studio.mode) && !studio.settled)
            print(name, studio.mode, scale.selected, studio.status, studio.viewport)
            if capture {
                let pixels = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: pixels)
                try pixels.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".work/scale-" + name + ".png"))
            }
        }
        studio.load(url)
        try settle("open")
        precondition(scale.items.count == 5 && !studio.canUndo)
        let original = studio.edit
        let first = scale.items[0].image
        studio.placeScale(CGPoint(x: 0.666, y: 0.715))
        scale.hover = 3
        try settle("hover", capture: true)
        precondition(scale.audition(studio)?.id == 3 && first === scale.items[0].image)
        precondition(studio.edit == original && !studio.canUndo)
        scale.adopt(3, on: studio)
        precondition(studio.edit.manual["film_ev"] == 0.5 && scale.audition(studio) == nil)
        scale.adopt(3, on: studio)
        precondition(studio.edit.manual["film_ev"] == 0.5)
        studio.undo()
        precondition(studio.edit == original && studio.canRedo)
        studio.undo(true)
        precondition(studio.edit.manual["film_ev"] == 0.5)
        studio.groupDrag(true)
        for step in [0.41, 0.36, 0.3] { Adjustment.film.set(step, on: studio) }
        studio.groupDrag(false)
        studio.undo()
        precondition(studio.edit.manual["film_ev"] == 0.5)
        studio.undo(true)
        precondition(studio.edit.manual["film_ev"] == 0.3)
        Adjustment.warmth.set(-0.02, on: studio)
        try settle("develop", capture: true)
        let active = studio.edit
        scale.selected = .paper
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        scale.selected = .film
        try settle("quick return")
        precondition(scale.items.count == 5 && scale.rendered?.axis == .film)
        for axis in [Adjustment.tint, .warmth, .paper] {
            scale.selected = axis
            try settle(axis.title)
            precondition(scale.items.count == 5 && studio.edit == active)
        }
        window.setContentSize(NSSize(width: 1000, height: 680))
        studio.edit.slide_stock = "ektachrome100"
        studio.select("reversal")
        try settle("compact", capture: true)
        precondition(scale.selected == .film && !Adjustment.paper.available(studio.edit))
        studio.magnify(1)
        try settle("detail")
        precondition(studio.presentation.region != nil)
        studio.fitPhoto()
        studio.setMode("compare")
        try settle("compare", capture: true)
        precondition(studio.presentation.items.count == 4)
        studio.setMode("strips")
        try settle("strips", capture: true)
        precondition(studio.presentation.items.count == 3)
        studio.select("negative")
        studio.edit.assist = false
        studio.changed()
        try settle("manual", capture: true)
        precondition(studio.values["film_ev"] == studio.edit.manual["film_ev"])
        let edit = studio.edit
        studio.lock("film_ev")
        try settle("locked")
        precondition(studio.edit.locks == ["film_ev"])
        studio.undo()
        precondition(studio.edit == edit)
        studio.load(url)
        try settle("reload")
        precondition(!studio.canUndo && !studio.canRedo && studio.edit == original)
        for point in [CGPoint.zero, CGPoint(x: 1, y: 1)] {
            let crop = linkedRegion(at: point, image: studio.nativeSize, aspect: 2)
            precondition(crop.minX >= 0 && crop.minY >= 0 && crop.maxX <= 1 && crop.maxY <= 1)
        }
        print("Visual Scale passed.")
    }
}
