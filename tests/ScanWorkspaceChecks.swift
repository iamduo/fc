import AppKit
import SwiftUI

/// Exercise the real Mac workspace, renderer and draft lifetime without opening a user library.
/// Pass a rendered image or RAW. Captures stay in the ignored work directory.
@main struct ScanWorkspaceChecks {
    private static func checkMeter() {
        var scrub = MeterTurn(value: 0, domain: -3...3, start: CGPoint(x: 100, y: 100), diameter: 200)
        precondition(scrub.move(to: CGPoint(x: 140, y: 100), translation: CGSize(width: 40, height: 0), diameter: 200) == 0.75)
        precondition(scrub.move(to: CGPoint(x: 300, y: 100), translation: CGSize(width: 200, height: 0), diameter: 200) == 3)
        // atan2 wraps at nine o'clock. Crossing it in either direction must be continuous.
        var ring = MeterTurn(value: 0, domain: -3...3, start: CGPoint(x: 10, y: 101), diameter: 200)
        let next = ring.move(to: CGPoint(x: 10, y: 99), translation: .zero, diameter: 200)
        precondition(next > 0 && next < 0.05)
        precondition(ring.move(to: CGPoint(x: 10, y: 101), translation: .zero, diameter: 200) == 0)
    }

    @MainActor static func main() throws {
        checkMeter()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let studio = Studio()
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let folder = URL(fileURLWithPath: ".work/scan-ui", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let standard = CGSize(width: 1280, height: 840)
        let minimum = CGSize(width: 1000, height: 680)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: standard), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        func tick(_ time: Double = 0.05) {
            RunLoop.main.run(until: Date().addingTimeInterval(time))
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
        }
        func wait(_ label: String, _ session: ScanSession? = nil, until: () -> Bool) throws {
            let deadline = Date().addingTimeInterval(60)
            repeat {
                tick()
                if !studio.error.isEmpty { throw Problem("\(label) · \(studio.error)") }
                if let session, !session.error.isEmpty { throw Problem("\(label) · \(session.error)") }
                if Date() > deadline { throw Problem("Timeout waiting for \(label)") }
            } while !until()
        }
        func capture(_ name: String, size: CGSize) throws {
            window.setContentSize(size)
            tick(0.25)
            let view = window.contentView!
            precondition(view.bounds.size == size, "Unexpected layout at \(size)")
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }

        studio.load(source)
        try wait("load") { studio.settled && !studio.waiting }
        studio.edit.setStock("negative")
        studio.changed()
        try wait("Develop") { studio.settled && !studio.waiting }
        let original = studio.edit
        let scale = VisualScale()
        window.contentView = NSHostingView(rootView: Desktop(m: studio, scale: scale))
        try wait("Develop strip") { !scale.items.isEmpty }
        precondition(studio.stageControls == [.film])
        let priorUndo = studio.canUndo
        try capture("develop", size: standard)
        let developViewport = studio.viewport
        try capture("compact-develop", size: minimum)
        studio.selectStage(.output)
        try wait("Output strip") { scale.rendered == scale.key(studio) && scale.rendered?.axis == .paper }
        precondition(studio.stageControls == [.paper, .warmth, .tint])
        precondition(studio.edit == original && studio.canUndo == priorUndo)
        try capture("output", size: standard)
        precondition(studio.viewport == developViewport)
        try capture("compact-output", size: minimum)
        for (id, title) in [("lab_scan_m", "Scan Balance"), ("kodak_2383", "Printer Exposure"),
                            ("crystal_archive", "Print Exposure"), ("endura", "Print Exposure")] {
            studio.selectPrintOutput(id)
            precondition(Adjustment.paper.title(for: studio.edit) == title)
            precondition(studio.edit.manual == original.manual && studio.edit.scanOutputID == id)
        }
        try wait("return to initial output") { studio.settled && !studio.waiting }
        precondition(studio.edit == original)
        window.contentView = nil
        studio.selectStage(.finish)
        let s = ScanSession(studio: studio)
        precondition(studio.inScan && s.isNegative)
        studio.placeScale(CGPoint(x: 0.45, y: 0.535))
        window.contentView = NSHostingView(rootView: ScanStudio(m: studio, titleInset: 87, session: s))
        tick()
        // An edit before the original finishes must not cancel the comparison baseline.
        s.setValue(-0.5)
        try wait("exposure", s) { s.originalImage != nil && s.mainImage != nil && s.stripReady && !s.busy }
        let firstBaseline = s.originalImage
        try capture("tone", size: standard)
        s.secondaryPoint = CGPoint(x: 0.305, y: 0.153)
        s.showAdvancedTone = true
        try capture("compact-tone", size: minimum)
        s.showGrid()
        try wait("all four papers", s) { s.outputImages.count == 4 && !s.busy }
        try capture("compact-grid", size: minimum)
        try capture("outputs", size: standard)
        s.selectNegativeOutput("crystal_archive", studio: studio)
        try wait("new baseline", s) {
            s.originalImage != nil && s.originalImage !== firstBaseline && studio.canCommitScan(outputPaper: s.draftOutputCode)
        }
        precondition(s.draft.isIdentity && !s.canUndo)
        s.setValue(15, for: .midtones)
        s.undo()
        precondition(s.draft.isIdentity)
        s.redo()
        s.selectNegativeOutput("endura", studio: studio)
        precondition(s.draft.exposure == -0.5 && s.canUndo)
        s.showFrame()
        s.tab = .color
        s.setValue(18, for: .shadows)
        s.setValue(-0.06, for: .warmth)
        try wait("color", s) { s.activeControl == .warmth && s.originalImage != nil && s.stripReady && !s.busy }
        try capture("color", size: standard)
        s.showFrame(.wipe)
        try capture("wipe", size: standard)
        s.showFrame()
        s.tab = .detail
        s.applyDetailPreset(.gentle)
        try wait("detail", s) { s.activeControl == .sharpenAmount && s.stripReady && !s.busy }
        try capture("detail", size: standard)
        s.toggleDetail()
        try wait("native tile", s) { s.detailImage != nil && !s.detailBypassed }
        s.bypassHeld = true
        try wait("native bypass", s) { s.detailBypassed }
        s.bypassHeld = false
        s.showFrame(.original)
        precondition(s.showsFrame && s.comparison == .original)
        s.showFrame()
        s.tab = .inspect
        s.loupePoint = CGPoint(x: 0.45, y: 0.535)
        s.loupeActive = true
        try wait("inspection", s) { s.scopesData != nil && s.loupeImage != nil && !s.busy }
        try capture("inspect", size: standard)
        try capture("compact-inspect", size: minimum)
        s.showGrid()
        precondition(!s.loupeActive && !s.inspecting1to1)
        s.showFrame()
        s.selectNegativeOutput("crystal_archive", studio: studio)
        try wait("paper proof", s) { s.originalImage != nil && s.mainImage != nil && !s.busy }
        guard let proof = studio.saveNamedProof(name: "Working proof", scanDraft: s.draft,
                                                outputPaper: s.draftOutputCode, outputDrafts: s.resolvedOutputDrafts)
        else { throw Problem("Draft proof unavailable") }
        let proofEdit = try JSONDecoder().decode(Edit.self, from: proof.editData)
        precondition(proofEdit.scanOutputID == "crystal_archive" && proofEdit.activeScan?.midtones == 15)
        precondition(studio.edit == original)
        studio.pinNamedProof(proof)
        try wait("pin", s) { s.showPinnedComparison && studio.pinnedProofImage != nil }
        try capture("compact-pin", size: minimum)
        s.showFrame(.wipe)
        precondition(!s.showPinnedComparison && !s.inspecting1to1 && !s.showOutputsGrid)
        studio.unpinProof()
        window.contentView = nil
        s.cancelTasks()
        studio.applyScanDraft(s.draft, outputPaper: s.draftOutputCode, outputDrafts: s.resolvedOutputDrafts)
        try wait("apply") { studio.settled && !studio.waiting }
        precondition(studio.edit == proofEdit)
        let reopened = ScanSession(studio: studio)
        precondition(reopened.resolvedOutputDrafts["endura"]?.warmth == -0.06)
        // Output picks move between the committed finishes without copying
        // either correction to the other output, even when undone.
        studio.selectPrintOutput("endura")
        precondition(studio.edit.activeScan?.warmth == -0.06 && studio.edit.paper == nil)
        studio.undo()
        try wait("restore output") { studio.settled && !studio.waiting }
        precondition(studio.edit == proofEdit)
        studio.undo()
        try wait("undo") { studio.settled && !studio.waiting }
        precondition(studio.edit == original)

        // Comparing outputs must show the saved pictures, even when a new
        // Finish draft normally opens with a personal default.
        let preset = try studio.createFinishPreset(name: "New draft", from: ScanFinish(exposure: 0.25),
                                                   groups: [.tone]).preset
        studio.setPersonalDefaultPreset(id: preset.id)
        precondition(ScanSession(studio: studio).draft.exposure == 0.25)
        studio.openScan(compareOutputs: true)
        let grid = ScanSession(studio: studio, initialGrid: studio.compareOutputsOnOpen)
        precondition(grid.showOutputsGrid && grid.outputCompareMode == .saved)
        precondition(grid.draft.isIdentity && !grid.isDirty && grid.activePreset == nil)
        window.contentView = NSHostingView(rootView: ScanStudio(m: studio, titleInset: 87, session: grid))
        try wait("compare outputs on entry", grid) { grid.outputImages.count == 4 && !grid.busy }
        try capture("compare-outputs", size: standard)
        grid.selectNegativeOutput("lab_scan_m", studio: studio)
        precondition(grid.isDirty && studio.edit == original)
        window.contentView = nil
        grid.cancelTasks()
        studio.cancelScanDraft()
        precondition(!studio.inScan && studio.edit == original)
        precondition(studio.editingStage == .output)
        studio.edit.setStock("ektachrome100")
        studio.changed()
        try wait("slide") { studio.settled && !studio.waiting }
        let slide = studio.edit
        window.contentView = NSHostingView(rootView: Desktop(m: studio, scale: scale))
        precondition(studio.stageControls.isEmpty && slide.effectiveSlideView == "lightbox")
        tick(1)
        try capture("slide-output", size: standard)
        studio.applySlideView("lab_scan")
        studio.selectStage(.develop)
        try wait("slide controls") { studio.settled && !studio.waiting && scale.rendered == scale.key(studio) }
        precondition(studio.stageControls == [.film])
        studio.undo()
        try wait("undo slide view") { studio.settled && !studio.waiting }
        precondition(studio.edit == slide)
        try wait("slide exposure") { scale.rendered == scale.key(studio) }
        try capture("slide-develop", size: standard)
        let viewport = studio.viewport
        studio.selectStage(.develop, filmCalibration: true)
        try wait("open calibration") { scale.rendered == scale.key(studio) }
        precondition(studio.stageControls == [.warmth, .tint] && scale.rendered?.axis == .warmth)
        precondition(studio.edit == slide && studio.viewport == viewport)
        try capture("calibration", size: standard)
        try capture("compact-calibration", size: minimum)
        Adjustment.warmth.set(0.12, on: studio)
        try wait("calibrate warmth") { studio.settled && !studio.waiting }
        scale.select(.tint, on: studio)
        Adjustment.tint.set(-0.06, on: studio)
        try wait("calibrate tint") { studio.settled && !studio.waiting && scale.rendered == scale.key(studio) }
        let calibrated = studio.edit
        precondition(calibrated.manual["warmth"] == 0.12 && calibrated.manual["tint"] == -0.06)
        try capture("calibration-tint", size: standard)
        studio.selectStage(.develop)
        try wait("back to film") { scale.rendered == scale.key(studio) }
        precondition(scale.rendered?.axis == .film && studio.edit == calibrated)
        try capture("calibration-saved", size: standard)
        studio.selectStage(.output)
        precondition(studio.stageControls.isEmpty && studio.edit == calibrated)
        studio.selectStage(.develop, filmCalibration: true)
        scale.select(.tint, on: studio)
        precondition(scale.key(studio).axis == .tint)
        studio.undo()
        try wait("undo tint only") { studio.settled && !studio.waiting }
        precondition(studio.edit.manual["warmth"] == 0.12 && studio.edit.manual["tint"] == slide.manual["tint"])
        studio.undo()
        try wait("undo warmth") { studio.settled && !studio.waiting }
        precondition(studio.edit == slide)
        studio.edit.setStock("negative")
        studio.changed()
        precondition(!studio.filmCalibrationOpen && studio.stageControls == [.film])
        studio.selectStage(.output)
        precondition(studio.stageControls == [.paper, .warmth, .tint])
        print("Mac Finish workspace, output comparison, native inspection, proofs, per-output draft and undo checks passed.")
    }
}
