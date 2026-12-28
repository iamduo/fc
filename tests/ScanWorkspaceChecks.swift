import AppKit
import SwiftUI

/// Exercise the real Mac workspace, renderer and draft lifetime without opening a user library.
/// Pass a rendered image or RAW. Captures stay in the ignored work directory.
@main struct ScanWorkspaceChecks {
    @MainActor static func main() throws {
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
        try capture("develop", size: standard)
        window.contentView = nil
        studio.openScan()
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
        studio.undo()
        try wait("undo") { studio.settled && !studio.waiting }
        precondition(studio.edit == original)
        print("Mac Scan workspace, native inspection, proofs, per-output draft and undo checks passed.")
    }
}
