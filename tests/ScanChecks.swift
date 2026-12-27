import AppKit
import SwiftUI

@main struct ScanChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let studio = Studio()
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let size = NSRect(x: 0, y: 0, width: 1440, height: 920)
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)

        func pump(_ seconds: Double = 0.08) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }

        func waitStudio(_ label: String) throws {
            let deadline = Date().addingTimeInterval(45)
            repeat {
                pump(0.05)
                if !studio.error.isEmpty { throw Problem(studio.error) }
                if Date() > deadline { throw Problem("Timeout " + label) }
            } while studio.waiting || (["current", "unassisted"].contains(studio.mode) && !studio.settled)
        }

        // 1. Open photograph, select E100 (starts on Lightbox)
        studio.load(url)
        try waitStudio("open")
        studio.edit.setStock("ektachrome100")
        studio.changed()
        try waitStudio("e100-lightbox")
        precondition(studio.edit.material == "reversal" && studio.edit.effectiveSlideView == "lightbox")
        precondition(studio.edit.activeScan == nil)

        // 2. Open Scan workspace, render offscreen, adjust Exposure & Midtones, pin 2nd detail, capture PNG
        let scanSession = ScanSession(studio: studio)
        studio.openScan()
        precondition(studio.inScan)
        studio.placeScale(CGPoint(x: 0.44, y: 0.30))
        scanSession.secondaryPoint = CGPoint(x: 0.56, y: 0.62)
        scanSession.setValue(0.35, for: .exposure)
        scanSession.activeControl = .midtones
        scanSession.setValue(32.0, for: .midtones)

        // Test draft undo/redo without touching committed Studio state
        precondition(scanSession.canUndo)
        precondition(studio.edit.activeScan == nil)
        scanSession.undo()
        precondition(scanSession.draft.midtones == 0.0)
        scanSession.redo()
        precondition(scanSession.draft.midtones == 32.0)

        // Render live ScanStudio view offscreen with M2 controls, dual-detail pinned, and Advanced Tone open!
        let m2Draft = ScanFinish(exposure: 1.4, midtones: 45.0, contrast: 14.0, shadows: 30.0, highlights: -25.0,
                                 black_clip: 1.5, white_clip: 100.0, blacks: 2.0, whites: 96.0,
                                 shadow_rolloff: 22.0, highlight_rolloff: 35.0)
        // Verify Tone Profile 0% restores entry exactly & Fade/Glow resolves underlying fields
        let profSession = ScanSession(studio: studio, initialDraft: m2Draft)
        profSession.selectToneProfile(.cinematicRich)
        precondition(profSession.draft != m2Draft)
        profSession.setProfileStrength(0.0)
        precondition(profSession.draft == m2Draft)
        profSession.resetToneProfile()
        let faded = ScanFinish.resolvingFadeGlow(from: .identity, fade: 50, glow: 40)
        precondition(faded.blacks > 0 && faded.shadow_rolloff > 0 && faded.whites < 100 && faded.highlight_rolloff > 0)
        // Verify ScanMath Swift curve preserves 18% pivot for Contrast and endpoints for Midtones
        precondition(abs(ScanMath.evalToneCurve(0.18, ScanFinish(contrast: 65)) - 0.18) < 1e-12)
        precondition(ScanMath.evalToneCurve(0.0, ScanFinish(midtones: 60)) == 0.0)
        precondition(ScanMath.evalToneCurve(1.0, ScanFinish(midtones: 60)) == 1.0)

        let host = NSHostingView(rootView: ScanStudio(
            m: studio, titleInset: 24,
            initialDraft: m2Draft,
            initialSecondary: CGPoint(x: 0.42, y: 0.72),
            initialAdvanced: true
        ))
        window.contentView = host
        host.frame = size
        for _ in 0..<25 {
            pump(0.08)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: ".work/scan-m2-mac.png"))

        // Milestone 3 visual & model check: Color tab with 3-way tonal color & treatment strength
        let colorDraft = ScanFinish(exposure: 1.5, midtones: 35.0, warmth: 0.08, tint: -0.02,
                                    saturation: 112.0, shadows_warmth: 0.25, shadows_tint: 0.06,
                                    highlights_warmth: -0.08)
        let colorSess = ScanSession(studio: studio, initialDraft: colorDraft)
        colorSess.selectColorTreatment(.warmPortrait)
        precondition(colorSess.draft != colorDraft)
        colorSess.setColorStrength(0.0)
        precondition(colorSess.draft == colorDraft)
        colorSess.resetColorTreatment()
        let tw = ScanMath.tonalWeights(y: 0.25, colorDraft)
        precondition(abs(tw.shadows + tw.midtones + tw.highlights - 1.0) < 1e-12)

        let colorHost = NSHostingView(rootView: ScanStudio(
            m: studio, titleInset: 24,
            initialDraft: colorDraft,
            initialTab: .color
        ))
        window.contentView = colorHost
        colorHost.frame = size
        for _ in 0..<25 {
            pump(0.08)
            colorHost.layoutSubtreeIfNeeded()
            colorHost.displayIfNeeded()
        }
        let crep = colorHost.bitmapImageRepForCachingDisplay(in: colorHost.bounds)!
        colorHost.cacheDisplay(in: colorHost.bounds, to: crep)
        try crep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: ".work/scan-m3-mac.png"))

        // Milestone 5 visual check: Detail + Inspect Scopes drawer rendered cleanly offscreen
        let detailDraft = ScanFinish(exposure: 1.4, midtones: 30.0, contrast: 12.0,
                                     sharpen_amount: 35.0, sharpen_radius: 1.2, sharpen_threshold: 0.02,
                                     grain_smooth: 18.0, chroma_smooth: 22.0)
        let detHost = NSHostingView(rootView: ScanStudio(
            m: studio, titleInset: 24,
            initialDraft: detailDraft,
            initialTab: .detail,
            initialScopes: true
        ))
        window.contentView = detHost
        detHost.frame = size
        for _ in 0..<25 {
            pump(0.08)
            detHost.layoutSubtreeIfNeeded()
            detHost.displayIfNeeded()
        }
        let drep = detHost.bitmapImageRepForCachingDisplay(in: detHost.bounds)!
        detHost.cacheDisplay(in: detHost.bounds, to: drep)
        try drep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: ".work/scan-m5-mac.png"))

        // 3. Test Cancel restores entry state untouched
        let beforeCancel = studio.edit
        let canUndoBefore = studio.canUndo
        studio.cancelScanDraft()
        precondition(!studio.inScan && studio.edit == beforeCancel && studio.canUndo == canUndoBefore)

        // 4. Test Apply commits ONE undoable edit and selects Lab Scan
        studio.openScan()
        let finish = ScanFinish(exposure: 0.40, midtones: 35.0)
        studio.applyScanDraft(finish)
        try waitStudio("after-apply")
        precondition(!studio.inScan)
        precondition(studio.edit.effectiveSlideView == "lab_scan")
        precondition(studio.edit.activeScan == finish)
        precondition(studio.canUndo)

        // 5. Switch to Lightbox (activeScan becomes nil) and back to Lab Scan (exact finish restored!)
        studio.applySlideView("lightbox")
        try waitStudio("lightbox-dormant")
        precondition(studio.edit.activeScan == nil)
        studio.applySlideView("lab_scan")
        try waitStudio("labscan-restored")
        precondition(studio.edit.activeScan == finish)

        // 6. Switch to Provia 100F (starts unchanged), apply a different finish, return to E100 (exact restore!)
        studio.edit.setStock("provia100f")
        studio.changed()
        try waitStudio("provia-fresh")
        precondition(studio.edit.activeScan == nil)
        let proviaFinish = ScanFinish(exposure: -0.25, midtones: 20.0)
        studio.applyScanDraft(proviaFinish)
        try waitStudio("provia-applied")
        precondition(studio.edit.activeScan == proviaFinish)

        // Return to E100 -> Lab Scan -> restores E100's finish!
        studio.edit.setStock("ektachrome100")
        studio.changed()
        try waitStudio("e100-return")
        studio.applySlideView("lab_scan")
        try waitStudio("e100-restored")
        precondition(studio.edit.activeScan == finish)

        // 7. Export filmcomputer.photo.2 via worker and reload cleanly
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-scan-m1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let outFile = tmpDir.appendingPathComponent("e100_scan.png")
        let sidecar = tmpDir.appendingPathComponent("e100_scan.png.film.json")
        let engine = PipeEngine()
        _ = try engine.call([
            "source": url.path,
            "settings": studio.edit.json,
            "mode": "export",
            "target": outFile.path,
            "accelerated": true,
            "sidecar": true,
        ])
        let recipeJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: sidecar)) as! [String: Any]
        precondition(recipeJSON["schema"] as? String == "filmcomputer.photo.2")
        let scanObj = recipeJSON["scan"] as! [String: Any]
        let toneObj = scanObj["tone"] as! [String: Double]
        precondition(toneObj["exposure"] == 0.40 && toneObj["midtones"] == 35.0)

        let (loaded, _) = try engine.call([
            "source": url.path,
            "mode": "load",
            "recipe": sidecar.path,
        ])
        let loadedSettings = try JSONSerialization.data(withJSONObject: loaded["settings"]!)
        let decoded = try JSONDecoder().decode(Edit.self, from: loadedSettings)
        precondition(decoded.activeScan == finish)

        // 8. Undo restores previous stock & finish; redo restores E100 finish
        studio.undo()
        try waitStudio("undo")
        precondition(studio.edit.stockID == "provia100f" && studio.edit.activeScan == proviaFinish)
        studio.undo(true)
        try waitStudio("redo")
        precondition(studio.edit.stockID == "ektachrome100" && studio.edit.activeScan == finish)

        // 9. Neutral/Original/Instant disable Scan cleanly
        for unsupported in ["neutral", "original", "instant"] {
            precondition(!ScanSupport.canOpenScanWorkspace(material: unsupported))
            precondition(!ScanSupport.disabledReason(material: unsupported).isEmpty)
        }

        print("Mac Scan Milestone 1 checks passed · E100, Provia, Lightbox dormancy, undo/redo, v2 export & reload.")
    }
}
