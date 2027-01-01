import AppKit
import SwiftUI

@main struct ScaleChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let studio = Studio(), scale = VisualScale()
        precondition(scale.key(studio).stops == [-1, -0.5, 0, 0.5, 1])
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
        precondition(scale.items.compactMap { $0.metadata["value"] } == [-1, -0.5, 0, 0.5, 1])
        let active = studio.edit
        studio.selectStage(.output)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        studio.selectStage(.develop)
        try settle("quick return")
        precondition(scale.items.count == 5 && scale.rendered?.axis == .film)
        studio.selectStage(.output)
        try settle("Output")
        for axis in [Adjustment.tint, .warmth, .paper] {
            scale.select(axis, on: studio)
            try settle(axis.title)
            precondition(scale.items.count == 5 && studio.edit == active)
            studio.selectStage(.develop)
            try settle("Develop")
            precondition(scale.rendered?.axis == .film)
            studio.selectStage(.output)
            try settle("Restore output control")
            precondition(scale.rendered?.axis == axis && studio.edit == active)
        }
        // A remembered color adjustment must never replace the B&W print scale.
        scale.select(.tint, on: studio)
        studio.select("bw")
        studio.selectStage(.output)
        precondition(scale.key(studio).axis == .paper && Adjustment.paper.available(studio.edit))
        let filmExposure = Adjustment.film.read(studio.edit)
        Adjustment.paper.set(0.25, on: studio)
        precondition(Adjustment.paper.read(studio.edit) == 0.25 && Adjustment.film.read(studio.edit) == filmExposure)
        try settle("bw-print")
        studio.selectStage(.develop)
        window.setContentSize(NSSize(width: 1000, height: 680))
        studio.edit.slide_stock = "ektachrome100"
        studio.select("reversal")
        try settle("compact", capture: true)
        precondition(scale.selected == .film && !Adjustment.paper.available(studio.edit))
        studio.splitDetail = true
        try settle("split", capture: true)
        studio.splitDetail = false
        studio.magnify(1)
        try settle("detail")
        precondition(studio.presentation.region != nil)
        if studio.isRaw {
            let unmetered = studio.edit
            precondition(studio.cameraEV != nil)
            precondition(unmetered.raw_profile_version == RAWExposure.currentProfileVersion)
            precondition(unmetered.raw_exposure == .camera && !unmetered.autoExposure && !unmetered.assist)
            studio.setRAWExposure(.linear)
            try settle("linear RAW detail")
            precondition(studio.presentation.region != nil && studio.edit.raw_exposure == .linear)
            let linear = studio.edit
            studio.setAutoExposure(true)
            try settle("auto exposure detail")
            precondition(studio.presentation.region != nil && studio.edit.autoExposure && !studio.edit.assist)
            studio.undo()
            try settle("restore linear RAW")
            precondition(studio.edit == linear)
            studio.undo()
            try settle("restore camera exposure")
            precondition(studio.edit == unmetered)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            let target = folder.appendingPathComponent("slide.jpg").path
            studio.update(extra: ["target": target, "accelerated": true, "sidecar": true], command: "export")
            try settle("export slide")
            studio.update(extra: ["recipe": target + ".film.json"], command: "load")
            try settle("reload slide")
            var restored = studio.edit
            precondition(restored.raw_profile_version == unmetered.raw_profile_version)
            precondition(restored.raw_exposure == .camera && !restored.autoExposure && !restored.assist)
            restored.setStock("negative")
            precondition(restored.raw_exposure == .camera && !restored.autoExposure && !restored.assist)
            studio.edit.lens = .warmLight
            studio.changed()
            try settle("filter on reloaded slide")
            studio.undo()
            try settle("restore reloaded slide")
        }
        studio.fitPhoto()
        studio.setMode("compare")
        try settle("compare", capture: true)
        precondition(studio.presentation.items.count == 4)
        studio.interval = 1.0
        studio.setMode("strips")
        try settle("strips", capture: true)
        precondition(studio.presentation.items.count == 3)
        precondition(studio.presentation.items.first?.metadata["delta"] == -1)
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
        // Clicking the outer edge crop reveals the next fine stop beyond it.
        scale.adopt(4, on: studio)
        try settle("edge-reveal", capture: true)
        precondition(studio.edit.manual["film_ev"] == 1.0)
        precondition(scale.items.compactMap { $0.metadata["value"] } == [-0.5, 0, 0.5, 1, 1.5])
        // Jumping across the full range recenters the fine window at the destination.
        Adjustment.film.set(3.0, on: studio)
        scale.recenter(.film, around: 3.0, document: studio.document)
        try settle("limit", capture: true)
        precondition(scale.items.compactMap { $0.metadata["value"] } == [1, 1.5, 2, 2.5, 3])
        scale.adopt(4, on: studio)
        precondition(scale.key(studio).stops == [1, 1.5, 2, 2.5, 3])
        // Check Tint narrow fine window inside its wider full range.
        studio.selectStage(.output)
        try settle("Output tint")
        scale.select(.tint, on: studio)
        try settle("tint", capture: true)
        precondition(scale.items.compactMap { $0.metadata["value"] } == [-0.1, -0.05, 0, 0.05, 0.1])
        studio.selectStage(.develop)
        let catalog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: catalog) }
        let library = Studio(libraryURL: catalog)
        let second = URL(fileURLWithPath: CommandLine.arguments[2])
        library.intake([url, second, url])
        let deadline = Date().addingTimeInterval(30)
        while library.importing && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        precondition(!library.importing && library.libraryIssue.isEmpty)
        let a = url.standardizedFileURL.path, b = second.standardizedFileURL.path
        precondition(library.browsing && library.sheet?.frames == [a,b])
        let (metadata, _) = try PipeEngine().call(["mode": "framing", "sources": [a,b]])
        let sizes = metadata["framing"] as! [String: [Int]]
        for id in [a,b] {
            precondition(library.library.frames[id]?.edit.crop == sizes[id].flatMap(Framing.cameraCrop))
        }
        var copy = library.library
        copy.frames[a]?.edit.crop = nil
        copy.frames[b]?.edit.crop = [0,0,0.5,0.5]
        precondition(copy.add([url,second], framing: sizes).isEmpty)
        precondition(copy.frames[a]?.edit.crop == nil && copy.frames[b]?.edit.crop == [0,0,0.5,0.5])
        library.pickFrames([a])
        let gallery = NSHostingView(rootView: Desktop(m: library, scale: VisualScale(), titleInset: 24))
        window.contentView = gallery
        gallery.frame = NSRect(x: 0, y: 0, width: 1000, height: 680)
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        gallery.layoutSubtreeIfNeeded()
        let contact = gallery.bitmapImageRepForCachingDisplay(in: gallery.bounds)!
        gallery.cacheDisplay(in: gallery.bounds, to: contact)
        try contact.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".work/scale-gallery.png"))
        window.contentView = view
        library.setFilm("provia100f", ids: [b])
        library.setDefault("original", roll: library.sheet!)
        library.develop(a)
        precondition(library.edit.stockID == "original")
        Adjustment.film.set(0.8, on: library)
        library.advance(1)
        precondition(library.edit.stockID == "provia100f")
        library.advance(-1)
        precondition(library.edit.manual["film_ev"] == 0.8)
        library.undo()
        precondition(library.edit.manual["film_ev"] == 0)
        library.undo(true)
        let reopened = Studio(libraryURL: catalog)
        precondition(reopened.library.index.picks == [a])
        precondition(reopened.library.frames[a]?.edit == library.edit)
        precondition(reopened.library.frames[b]?.individual == true)
        reopened.move([a,b], to: nil)
        precondition(reopened.library.index.rolls.isEmpty && reopened.library.frames.count == 2)
        reopened.forget([b])
        precondition(reopened.library.order == [a] && FileManager.default.fileExists(atPath: b))
        let end = Date().addingTimeInterval(20)
        while library.waiting && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.06)) }
        precondition(library.error.isEmpty && !library.waiting)
        print("Visual Scale and Library passed.")
    }
}
