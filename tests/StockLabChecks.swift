import SwiftUI
import AppKit

@main struct StockLabChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let studio = Studio()
        let session = LabSession([:])
        let point = CGPoint(x: 0.49,y: 0.24)
        func wait(_ message: String, until done: () -> Bool) throws {
            let limit = Date().addingTimeInterval(60)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                if !studio.error.isEmpty { throw Problem(studio.error) }
                if !session.error.isEmpty { throw Problem(session.error) }
                if Date() > limit { throw Problem("Timeout "+message) }
            } while !done()
        }
        studio.load(URL(fileURLWithPath: CommandLine.arguments[1]))
        try wait("loading") { studio.settled }
        let edit = studio.edit, balance = studio.values
        studio.placeScale(point)
        studio.inStockLab = true
        let lightTable = UserDefaults.standard.bool(forKey: "opticalLightTable")
        let root = StockLab(m: studio, titleInset: 22, session: session)
            .environment(\.opticalLightTable, lightTable)
            .preferredColorScheme(lightTable ? .light : .dark)
        let host = NSHostingView(rootView: root)
        let bounds = NSRect(x: 0,y: 0,width: 1280,height: 850)
        let window = NSWindow(contentRect: bounds,styleMask: [.borderless],backing: .buffered,defer: false)
        window.contentView = host
        host.frame = bounds
        func check(_ name: String) throws {
            try wait(name) { session.ready }
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            if CommandLine.arguments.contains("--capture") {
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds,to: rep)
                try rep.representation(using: .png,properties: [:])!.write(to: URL(fileURLWithPath: ".work/stock-lab-"+name+".png"))
            }
            precondition(studio.edit == edit && studio.scalePoint == point && !studio.canUndo)
            print(name,session.key,session.current)
        }
        try check("layers")
        window.setContentSize(NSSize(width: 1000,height: 680))
        session.tab = 2
        session.parameter = 1
        try check("compact")
        session.parameter = 0
        session.tab = 0
        window.setContentSize(bounds.size)
        try check("restored")
        precondition(session.axis?.origin == 545 && session.proof?.frames.count == 5)
        session.drag = session.request
        session.set(5)
        session.set(15)
        session.endDrag()
        try check("shift")
        precondition(session.past.count == 1)
        session.undo()
        try check("undo")
        precondition(session.changes.isEmpty)
        session.undo(true)
        session.tab = 3
        try check("interaction")
        session.hover = 0
        precondition(session.profile(session.proof!).interaction != 0.34)
        session.hover = nil
        precondition(session.profile(session.proof!).interaction == 0.34)
        session.set(-0.34)
        session.view = 1
        try check("photo")
        precondition(session.profile(session.proof!).interaction == 0)
        session.view = 2
        try check("data")
        session.view = 3
        try check("compare")
        let suite = "StockLabTests."+UUID().uuidString
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        let snapshot = session.proof!.frozen
        window.contentView = nil
        studio.inStockLab = false
        precondition(studio.edit == edit && !studio.canUndo)
        studio.inStockLab = true
        try studio.applyVariation(snapshot,name: "Stock Lab Study",save: true,storage: storage)
        try wait("applying") { studio.settled }
        let saved = VirtualStock.library(storage).last!
        precondition(studio.edit.virtual == saved && saved.changes == session.changes)
        precondition(studio.values == balance && studio.canUndo)
        studio.undo()
        try wait("undoing stock") { studio.settled }
        precondition(studio.edit == edit && !studio.canUndo)
        studio.undo(true)
        try wait("redoing stock") { studio.settled }
        precondition(studio.edit.virtual == saved)
        studio.select("neutral")
        try wait("neutral") { studio.settled }
        precondition(studio.edit.virtual == nil)
        studio.useStock(saved)
        try wait("reopening stock") { studio.settled }
        precondition(studio.edit.virtual == saved)

        studio.edit.setStock("ektachrome100")
        studio.edit.manual["film_ev"] = -0.24
        studio.edit.locks = ["film_ev"]
        studio.changed()
        try wait("slide") { studio.settled }
        let originalSlide = studio.edit, slideBalance = studio.values
        precondition(!originalSlide.assist && originalSlide.effectiveSlideView == "lightbox")
        studio.inStockLab = true
        let draft = LabSession([:])
        window.contentView = NSHostingView(rootView: StockLab(m: studio, titleInset: 22, session: draft)
            .environment(\.opticalLightTable, lightTable)
            .preferredColorScheme(lightTable ? .light : .dark))
        func waitForSlide() throws {
            try wait("slide draft") { draft.ready || !draft.error.isEmpty }
            if !draft.error.isEmpty { throw Problem(draft.error) }
            precondition(studio.edit == originalSlide && studio.values == slideBalance)
        }
        try waitForSlide()
        let lightbox = draft.proof!.source
        draft.chooseView("lab_scan")
        try waitForSlide()
        precondition(draft.proof!.source !== lightbox && draft.modified)
        draft.undo()
        try waitForSlide()
        precondition(!draft.modified && draft.slideView == nil)
        draft.undo(true)
        draft.set(5)
        try waitForSlide()
        let slideDraft = draft.proof!.frozen
        window.contentView = nil
        try studio.applyVariation(slideDraft, name: "Reversal draft", save: false)
        try wait("slide variation") { studio.settled }
        precondition(studio.edit.virtual != nil && studio.edit.effectiveSlideView == "lab_scan")
        precondition(studio.values == slideBalance && studio.edit.manual == originalSlide.manual)
        studio.applySlideView("lightbox")
        try wait("slide viewer") { studio.settled }
        precondition(studio.edit.virtual != nil && studio.edit.effectiveSlideView == "lightbox")
        precondition(studio.values == slideBalance && studio.edit.manual == originalSlide.manual)
        studio.undo()
        try wait("restore scanner") { studio.settled }
        precondition(studio.edit.effectiveSlideView == "lab_scan" && studio.edit.virtual != nil)
        studio.undo()
        try wait("restore slide") { studio.settled }
        precondition(studio.edit == originalSlide && studio.values == slideBalance)
        print("Stock Lab passed")
    }
}
