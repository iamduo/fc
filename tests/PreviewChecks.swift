import SwiftUI
import AppKit
import Combine

// Run against an offscreen editor with a real worker. Measures image delivery
// to the view model, including queueing and transport, before screen scanout.
@main struct PreviewChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let studio = Studio(), scale = VisualScale()
        let view = NSHostingView(rootView: Desktop(m: studio, scale: scale, titleInset: 24))
        let size = NSRect(x: 0, y: 0, width: 1536, height: 1024)
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.frame = size
        var count = 0
        let sub = studio.$presentation.sink { if !$0.items.isEmpty { count += 1 } }
        func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
        func wait(_ test: () -> Bool) throws {
            let timeout = now() + 60000
            while !test() {
                RunLoop.main.run(until: Date().addingTimeInterval(0.001))
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                if !studio.error.isEmpty { throw Problem(studio.error) }
                if !scale.problem.isEmpty { throw Problem(scale.problem) }
                if now() > timeout { throw Problem("Preview timeout") }
            }
        }
        func pause(_ ms: Double) throws {
            let until = now() + ms
            try wait { now() >= until }
        }
        func idle() throws {
            try wait { studio.settled && !studio.waiting && scale.rendered == scale.key(studio) }
        }
        func change(_ ev: Double, _ name: String) throws {
            let prior = count, start = now()
            Adjustment.film.set(ev, on: studio)
            try wait { count > prior && !studio.waiting }
            print(String(format: "%@ %.1f ms", name, now() - start))
        }
        let opened = now()
        studio.load(URL(fileURLWithPath: CommandLine.arguments[1]))
        try wait { studio.hasImage }
        print(String(format: "First image %.1f ms", now() - opened))
        try idle()
        for i in 1...3 {
            try change(Double(i) * 0.1, "Single edit")
            if i < 3 { try pause(70) }
        }
        try wait { studio.refining }
        try pause(100)
        let overlapping = studio.refining
        try change(0.45, overlapping ? "During refinement" : "After fast refinement")
        try idle()
        let before = count, start = now()
        studio.groupDrag(true)
        for i in 1...36 {
            let next = start + Double(i - 1) * 1000 / 60
            try wait { now() >= next }
            Adjustment.film.set(0.45 + Double(i) * 0.01, on: studio)
        }
        let frames = count - before
        print(String(format: "Drag delivered %d images in %.1f ms", frames, now() - start))
        precondition(frames > 1, "A drag must update the photo before release")
        studio.groupDrag(false)
        let released = now()
        try wait { !studio.waiting }
        print(String(format: "Release %.1f ms", now() - released))
        try idle()
        print(String(format: "Settled %.1f ms from release", now() - released))
        precondition(studio.edit.manual["film_ev"] == 0.81)
        let sizeAfterDrag = studio.presentation.items[0].image.size
        precondition(max(sizeAfterDrag.width, sizeAfterDrag.height) ==
                     min(1160, max(studio.nativeSize.width, studio.nativeSize.height)))
        studio.undo()
        precondition(studio.edit.manual["film_ev"] == 0.45)
        try idle()
        withExtendedLifetime((window, sub)) {}
    }
}
