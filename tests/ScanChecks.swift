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
        precondition(studio.inScan && scanSession.draftOutputCode == "lab_scan")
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
        let profileCheck = ScanSession(studio: studio)
        profileCheck.selectToneProfile(.cinematicRich)
        profileCheck.setValue(1, for: .exposure)
        profileCheck.setValue(0.1, for: .warmth)
        profileCheck.setProfileStrength(0, grouped: false)
        precondition(profileCheck.draft.exposure == 1 && profileCheck.draft.warmth == 0.1)
        profileCheck.setValue(0.4, for: .highlightStart)
        profileCheck.activeControl = .shadowEnd
        profileCheck.recenterWindow(for: .shadowEnd, around: 0.6)
        precondition(profileCheck.activeStops.count == 5 && profileCheck.activeStops.last! <= 0.350001)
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

        // 10. Milestone 6: Persistent history, Named Proofs, Pin & Compare, Reusable Finish Presets
        let m6Dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-scan-m6-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: m6Dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: m6Dir) }
        let histURL = m6Dir.appendingPathComponent("history.json")
        let presetURL = m6Dir.appendingPathComponent("presets.json")

        let m6Studio = Studio(libraryURL: nil, proofHistoryURL: histURL, presetLibraryURL: presetURL)
        m6Studio.load(url)
        do {
            let deadline = Date().addingTimeInterval(45)
            repeat {
                pump(0.05)
                if !m6Studio.error.isEmpty { throw Problem(m6Studio.error) }
                if Date() > deadline { throw Problem("Timeout m6-open") }
            } while m6Studio.waiting || !m6Studio.settled
        }

        // Create a tone-only Finish Preset, export .fcpreset.json, and check strict validation
        let toneSrc = ScanFinish(exposure: 0.60, midtones: 16.0, contrast: 24.0, shadows: 12.0, highlights: -10.0,
                                 warmth: 0.22, sharpen_amount: 45.0)
        let (tonePreset, wasRenamed) = try m6Studio.createFinishPreset(
            name: "Portrait Tone", group: "Portraits", from: toneSrc, groups: [.tone]
        )
        precondition(!wasRenamed)
        let exportedPresetData = try tonePreset.exportJSON()
        let exportedObj = try JSONSerialization.jsonObject(with: exportedPresetData) as! [String: Any]
        precondition(exportedObj["schema"] as? String == FinishPreset.currentSchema)
        precondition(exportedObj["source"] == nil && exportedObj["crop"] == nil && exportedObj["seed"] == nil)

        // Duplicate import creates a renamed copy; unsupported/polluted files fail cleanly
        let (dupPreset, dupRenamed) = try m6Studio.importFinishPreset(from: exportedPresetData)
        precondition(dupRenamed && dupPreset.name == "Portrait Tone (2)")
        let badSchemaData = "{\"schema\":\"filmcomputer.preset.99\",\"name\":\"Future\",\"fields\":[\"exposure\"],\"values\":{\"exposure\":0.2},\"compatible_outputs\":[\"lab_scan\"],\"scan_version\":1}".data(using: .utf8)!
        var rejectedUnsupported = false
        do { _ = try m6Studio.importFinishPreset(from: badSchemaData) } catch { rejectedUnsupported = true }
        precondition(rejectedUnsupported)

        // Apply tone-only preset at 50% over existing non-zero color + detail (non-cumulative)
        m6Studio.edit.setStock("ektachrome100")
        m6Studio.changed()
        let baseFinish = ScanFinish(exposure: 0.0, contrast: 0.0, warmth: 0.12, sharpen_amount: 30.0)
        m6Studio.applyScanDraft(baseFinish)
        let m6Scan = ScanSession(studio: m6Studio)
        m6Scan.selectFinishPreset(tonePreset, studio: m6Studio)
        m6Scan.setPresetStrength(1.0, grouped: false)
        m6Scan.setPresetStrength(0.25, grouped: false)
        m6Scan.setPresetStrength(0.5, grouped: false)
        precondition(abs(m6Scan.draft.exposure - 0.30) < 1e-4)
        precondition(abs(m6Scan.draft.contrast - 12.0) < 1e-4)
        precondition(abs(m6Scan.draft.warmth - 0.12) < 1e-6)
        precondition(abs(m6Scan.draft.sharpen_amount - 30.0) < 1e-6)
        m6Studio.applyScanDraft(m6Scan.draft)

        // Save Named Proof, pin it, change stock/output, delete preset, and simulate restart
        let savedProof = m6Studio.saveNamedProof(name: "Warm Portrait")!
        m6Studio.pinNamedProof(savedProof)
        do {
            let deadline = Date().addingTimeInterval(30)
            while m6Studio.pinnedProofImage == nil && m6Studio.pinnedProofError == nil && Date() < deadline {
                pump(0.05)
            }
        }
        precondition(m6Studio.pinnedProofImage != nil && m6Studio.pinnedProofError == nil)
        let pinnedRefBeforeEdit = m6Studio.pinnedProof

        // Delete preset; change working stock to Portra 400 Endura
        m6Studio.deleteFinishPreset(id: tonePreset.id)
        m6Studio.edit.setStock("negative")
        m6Studio.changed()
        precondition(m6Studio.pinnedProof == pinnedRefBeforeEdit) // Pinned proof never overwritten!
        let interveningStock = m6Studio.edit.stockID
        precondition(interveningStock == "negative")

        // Visual capture of Pinned Comparison + Scan Presets bar
        let pinView = PinnedComparisonStage(m: m6Studio,
                                            workingImage: m6Studio.pinnedProofImage!,
                                            pinnedRef: savedProof.id.isEmpty ? pinnedRefBeforeEdit! : pinnedRefBeforeEdit!)
            .padding(16).background(graphite).foregroundStyle(.white).preferredColorScheme(.dark)
            .frame(width: 1280, height: 760)
        let pinHost = NSHostingView(rootView: pinView)
        pinHost.frame = NSRect(x: 0, y: 0, width: 1280, height: 760)
        window.contentView = pinHost
        window.setContentSize(NSSize(width: 1280, height: 760))
        pump(0.25)
        if let rep = pinHost.bitmapImageRepForCachingDisplay(in: pinHost.bounds) {
            pinHost.cacheDisplay(in: pinHost.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.work/scan-m6-mac.png"))
            }
        }

        // Simulate restart: reload ProofHistoryStore from disk
        let restarted = Studio(libraryURL: nil, proofHistoryURL: histURL, presetLibraryURL: presetURL)
        restarted.load(url)
        do {
            let deadline = Date().addingTimeInterval(45)
            repeat {
                pump(0.05)
                if !restarted.error.isEmpty { throw Problem(restarted.error) }
                if Date() > deadline { throw Problem("Timeout m6-restart") }
            } while restarted.waiting || !restarted.settled
        }
        let reloadedProof = restarted.currentHistoryRecord.proofs.first(where: { $0.id == savedProof.id })!
        precondition(restarted.availability(for: reloadedProof).isAvailable)
        // Change working stock to Portra 400, then restore saved E100 proof as a NEW undoable edit
        restarted.edit.setStock("negative")
        restarted.changed()
        try restarted.restoreNamedProof(reloadedProof)
        precondition(restarted.edit.stockID == "ektachrome100")
        precondition(abs((restarted.edit.activeScan?.exposure ?? 0) - 0.30) < 1e-4)
        precondition(abs((restarted.edit.activeScan?.warmth ?? 0) - 0.12) < 1e-6)
        // Undo brings back the intervening Portra 400 edit!
        restarted.undo()
        precondition(restarted.edit.stockID == "negative")
        // Unavailable proof check (missing original path)
        precondition(!restarted.availability(for: reloadedProof, framePath: "/nonexistent/missing.raf").isAvailable)

        // 11. Milestone 7: 12-frame mixed-roll Contact Sheet editing, Sync, Relative Adjust, Reference Match & Group Undo
        let m7Dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-scan-m7-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: m7Dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: m7Dir) }
        let m7Studio = Studio(
            libraryURL: m7Dir.appendingPathComponent("lib.json"),
            proofHistoryURL: m7Dir.appendingPathComponent("hist.json"),
            presetLibraryURL: m7Dir.appendingPathComponent("presets.json")
        )
        let names = [
            "day_1.raf", "day_2.raf", "day_3.raf", "day_4.raf",
            "in_ref.raf", "in_2.raf", "in_3.raf",
            "sunset.raf", "silhouette.raf", "preserve.raf", "custom.raf", "locked.raf"
        ]
        var frameIDs: [String] = []
        for nm in names {
            let link = m7Dir.appendingPathComponent(nm)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            let added = m7Studio.library.add([link], framing: [:])
            frameIDs.append(added[0])
        }
        m7Studio.createRoll(frameIDs, name: "Mixed Roll 12", stockID: "negative", fresh: true)
        func setFrame(_ idx: Int, _ mutate: (inout MacFrame) -> Void) {
            let id = frameIDs[idx]
            var f = m7Studio.library.frames[id]!
            mutate(&f)
            m7Studio.library.frames[id] = f
        }
        // 4 daylight frames
        setFrame(0) { $0.edit.storeScan(ScanFinish(contrast: 10.0, warmth: -0.02)); $0.edit.manual["film_ev"] = 0.3; $0.edit.finish.seed = 101 }
        setFrame(1) { $0.edit.storeScan(ScanFinish(contrast: 6.0, warmth: 0.00)); $0.edit.manual["film_ev"] = -0.4; $0.edit.finish.seed = 102 }
        setFrame(2) { $0.edit.storeScan(ScanFinish(contrast: 0.0, warmth: 0.58)); $0.edit.manual["film_ev"] = 0.1; $0.edit.finish.seed = 103 }
        setFrame(3) { $0.edit.storeScan(ScanFinish(contrast: 12.0, warmth: 0.04)); $0.edit.manual["film_ev"] = -0.2; $0.edit.finish.seed = 104 }
        // 3 indoor/tungsten frames
        let refFinish = ScanFinish(exposure: 0.35, midtones: 14.0, highlight_rolloff: 35.0, warmth: -0.12, tint: 0.04)
        setFrame(4) { $0.edit.setStock("cinestill800t"); $0.edit.paper = "kodak_2383"; $0.edit.storeScan(refFinish) }
        setFrame(5) { $0.edit.setStock("cinestill800t"); $0.edit.manual["film_ev"] = -0.5; $0.edit.crop = [0.1, 0.1, 0.8, 0.8]; $0.edit.finish.seed = 202 }
        setFrame(6) { $0.edit.setStock("cinestill800t"); $0.edit.storeScan(ScanFinish(warmth: 0.08)); $0.edit.finish.seed = 203 }
        // Protected frames: sunset (manual protect), silhouette, preserve, custom virtual stock, locked edit
        setFrame(7) { $0.edit.storeScan(ScanFinish(warmth: 0.18)) }
        m7Studio.toggleFrameProtection(frameIDs[7])
        setFrame(8) { $0.edit.intent = "silhouette"; $0.edit.storeScan(ScanFinish(exposure: -0.2)) }
        setFrame(9) { $0.edit.intent = "preserve"; $0.edit.storeScan(ScanFinish(exposure: 0.1)) }
        setFrame(10) {
            $0.edit.virtual = VirtualStock(name: "Custom Neg", parent: "negative",
                                           revision: "portra400-endura-v2", renderer: "test",
                                           transform: "stock-lab-v1", changes: ["contrast": 0.1])
            $0.edit.storeScan(ScanFinish(contrast: 20.0))
        }
        setFrame(11) { $0.edit.locks = ["film_ev"]; $0.edit.storeScan(ScanFinish(midtones: 12.0)) }

        // Primary navigation preserves selection
        m7Studio.contactSelection = Set(frameIDs)
        m7Studio.primaryFrameID = frameIDs[0]
        m7Studio.stepPrimaryFrame(by: 1, in: frameIDs)
        precondition(m7Studio.primaryFrameID == frameIDs[1] && m7Studio.contactSelection.count == 12)

        // Pin indoor reference & match indoor frames + protected frames (with includeOutput = true)
        m7Studio.pinReferenceFinish(from: frameIDs[4])
        let indoorBatchTargets = [frameIDs[5], frameIDs[6], frameIDs[7], frameIDs[8], frameIDs[9], frameIDs[10], frameIDs[11]]
        var matchProp = m7Studio.proposeMatchReference(to: indoorBatchTargets, includeOutput: true)!
        precondition(matchProp.changedCount == 2 && matchProp.skippedCount == 5)
        _ = try m7Studio.commitBatchProposal(&matchProp)
        precondition(m7Studio.library.frames[frameIDs[5]]!.edit.activeScan == refFinish)
        precondition(m7Studio.library.frames[frameIDs[5]]!.edit.effectivePaper == "kodak_2383")
        precondition(m7Studio.library.frames[frameIDs[5]]!.edit.manual["film_ev"] == -0.5)
        precondition(m7Studio.library.frames[frameIDs[5]]!.edit.crop == [0.1, 0.1, 0.8, 0.8])
        precondition(m7Studio.library.frames[frameIDs[5]]!.edit.finish.seed == 202)

        // Relative nudge (+0.05 warmth) on daylight + protected frames; verify clamp on day_3 (0.58 -> 0.60 limited)
        let dayBatchTargets = [frameIDs[0], frameIDs[1], frameIDs[2], frameIDs[3], frameIDs[7], frameIDs[8], frameIDs[10], frameIDs[11]]
        var nudgeProp = m7Studio.proposeAdjustSelection(targetIDs: dayBatchTargets, deltas: ["warmth": 0.05], label: "Warmth +0.05")
        precondition(nudgeProp.changedCount == 3 && nudgeProp.limitedCount == 1 && nudgeProp.skippedCount == 4)
        // Visual capture of Batch Preview sheet for visual inspection
        let previewView = MacBatchPreviewSheet(m: m7Studio, proposal: .constant(nudgeProp), onRefresh: { nil })
        let previewHost = NSHostingView(rootView: previewView)
        previewHost.frame = NSRect(x: 0, y: 0, width: 700, height: 520)
        window.contentView = previewHost
        window.setContentSize(NSSize(width: 700, height: 520))
        pump(0.20)
        if let rep = previewHost.bitmapImageRepForCachingDisplay(in: previewHost.bounds) {
            previewHost.cacheDisplay(in: previewHost.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.work/scan-m7-mac.png"))
            }
        }

        _ = try m7Studio.commitBatchProposal(&nudgeProp)
        precondition(abs((m7Studio.library.frames[frameIDs[0]]!.edit.activeScan?.warmth ?? 0) - 0.03) < 1e-5)
        precondition(abs((m7Studio.library.frames[frameIDs[2]]!.edit.activeScan?.warmth ?? 0) - 0.60) < 1e-5)
        // Protected frames untouched
        precondition(abs((m7Studio.library.frames[frameIDs[7]]!.edit.activeScan?.warmth ?? 0) - 0.18) < 1e-5)
        precondition(abs((m7Studio.library.frames[frameIDs[8]]!.edit.activeScan?.exposure ?? 0) + 0.2) < 1e-5)
        precondition(abs((m7Studio.library.frames[frameIDs[10]]!.edit.activeScan?.contrast ?? 0) - 20.0) < 1e-5)
        precondition(abs((m7Studio.library.frames[frameIDs[11]]!.edit.activeScan?.midtones ?? 0) - 12.0) < 1e-5)

        // Single-step Undo reverts daylight nudge while indoor match stays intact; Redo brings daylight nudge back
        let (undone, preserved) = m7Studio.undoLastBatch()
        precondition(undone == 4 && preserved.isEmpty)
        precondition(abs((m7Studio.library.frames[frameIDs[0]]!.edit.activeScan?.warmth ?? 0) + 0.02) < 1e-5)
        precondition(m7Studio.library.frames[frameIDs[5]]!.edit.activeScan == refFinish)
        let (redone, _) = m7Studio.redoLastBatch()
        precondition(redone == 4)
        precondition(abs((m7Studio.library.frames[frameIDs[0]]!.edit.activeScan?.warmth ?? 0) - 0.03) < 1e-5)

        // Remove synced indoor member from roll and verify it exports & replays independently
        m7Studio.move([frameIDs[5]], to: nil)
        precondition(m7Studio.library.owner(frameIDs[5]) == nil)
        let indepOut = m7Dir.appendingPathComponent("in2_indep.png")
        let indepSidecar = m7Dir.appendingPathComponent("in2_indep.png.film.json")
        _ = try engine.call([
            "source": frameIDs[5],
            "settings": m7Studio.library.frames[frameIDs[5]]!.edit.json,
            "mode": "export",
            "target": indepOut.path,
            "accelerated": true,
            "sidecar": true,
        ])
        let indepJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: indepSidecar)) as! [String: Any]
        precondition(indepJSON["schema"] as? String == "filmcomputer.photo.2")
        precondition((indepJSON["scan"] as? [String: Any])?["output"] as? String == "kodak_2383")

        // 12. Milestone 8: Lighting-Group Analysis, Apply/Hold/Abstain, Split/Merge/Exclude & Single-Step Undo
        let lgEvs: [FrameLightEvidence] = [
            FrameLightEvidence(frame_id: frameIDs[0], title: "day_1.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.02, scene_tint: 0.01, confidence: 0.72, support: 0.28, spread: 0.05, regional_disagreement: 0.04, edge_disagreement: 0.04, mixed: false, dark_fraction: 0.04, highlight_fraction: 0.02, ev_p50: 0.4, suggested_warmth: -0.08, suggested_tint: -0.01, suggest_reliable: true, current_warmth: 0.03, current_tint: 0.0, intent: "auto", locks: [], is_protected: false, is_virtual: false, is_individual_override: false),
            FrameLightEvidence(frame_id: frameIDs[1], title: "day_2.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.03, scene_tint: 0.00, confidence: 0.68, support: 0.25, spread: 0.06, regional_disagreement: 0.05, edge_disagreement: 0.05, mixed: false, dark_fraction: 0.05, highlight_fraction: 0.02, ev_p50: 0.5, suggested_warmth: -0.10, suggested_tint: -0.02, suggest_reliable: true, current_warmth: 0.05, current_tint: 0.0, intent: "auto", locks: [], is_protected: false, is_virtual: false, is_individual_override: false),
            FrameLightEvidence(frame_id: frameIDs[2], title: "day_3.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.34, scene_tint: 0.04, confidence: 0.64, support: 0.22, spread: 0.07, regional_disagreement: 0.06, edge_disagreement: 0.05, mixed: false, dark_fraction: 0.08, highlight_fraction: 0.03, ev_p50: -2.0, suggested_warmth: -0.26, suggested_tint: -0.04, suggest_reliable: true, current_warmth: 0.60, current_tint: 0.0, intent: "auto", locks: [], is_protected: false, is_virtual: false, is_individual_override: false),
            FrameLightEvidence(frame_id: frameIDs[3], title: "day_4.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.36, scene_tint: 0.05, confidence: 0.62, support: 0.21, spread: 0.07, regional_disagreement: 0.06, edge_disagreement: 0.05, mixed: false, dark_fraction: 0.09, highlight_fraction: 0.03, ev_p50: -1.9, suggested_warmth: -0.28, suggested_tint: -0.05, suggest_reliable: true, current_warmth: 0.09, current_tint: 0.0, intent: "auto", locks: [], is_protected: false, is_virtual: false, is_individual_override: false),
            FrameLightEvidence(frame_id: frameIDs[7], title: "sunset.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.35, scene_tint: 0.04, confidence: 0.0, support: 0.02, spread: 0.24, regional_disagreement: 0.22, edge_disagreement: 0.20, mixed: true, dark_fraction: 0.12, highlight_fraction: 0.08, ev_p50: -1.4, suggested_warmth: -0.22, suggested_tint: -0.03, suggest_reliable: false, current_warmth: 0.18, current_tint: 0.0, intent: "auto", locks: [], is_protected: true, is_virtual: false, is_individual_override: false),
            FrameLightEvidence(frame_id: frameIDs[8], title: "silhouette.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.02, scene_tint: 0.00, confidence: 0.40, support: 0.12, spread: 0.08, regional_disagreement: 0.08, edge_disagreement: 0.08, mixed: false, dark_fraction: 0.58, highlight_fraction: 0.04, ev_p50: -1.6, suggested_warmth: -0.08, suggested_tint: 0.0, suggest_reliable: true, current_warmth: 0.0, current_tint: 0.0, intent: "silhouette", locks: [], is_protected: false, is_virtual: false, is_individual_override: false),
            FrameLightEvidence(frame_id: frameIDs[11], title: "locked.raf", material: "negative", stock_id: "portra400", stock_name: "Portra 400", output_id: "endura", output_label: "Endura", scene_warmth: 0.03, scene_tint: 0.00, confidence: 0.70, support: 0.25, spread: 0.05, regional_disagreement: 0.05, edge_disagreement: 0.05, mixed: false, dark_fraction: 0.04, highlight_fraction: 0.02, ev_p50: 0.3, suggested_warmth: -0.09, suggested_tint: -0.01, suggest_reliable: true, current_warmth: 0.0, current_tint: 0.0, intent: "auto", locks: ["film_ev"], is_protected: false, is_virtual: false, is_individual_override: false),
        ]
        let lgRes = LightingGroupAnalyzer.analyze(frames: lgEvs, sourceMode: .lightingGroup, strength: 1.0)
        precondition(lgRes.groups.count == 2) // Daylight vs Tungsten split despite same Portra 400 roll stock!
        precondition(lgRes.suddenBoundaries.contains(frameIDs[2]))
        precondition(lgRes.applyCount == 4 && lgRes.holdCount == 3 && lgRes.abstainCount == 0)

        // Capture visual screenshot of MacLightingGroupsSheet
        let lgView = MacLightingGroupsSheet(m: m7Studio, frameIDs: lgEvs.map(\.frame_id), initialEvidence: lgEvs)
        let lgHost = NSHostingView(rootView: lgView)
        lgHost.frame = NSRect(x: 0, y: 0, width: 780, height: 610)
        window.contentView = lgHost
        window.setContentSize(NSSize(width: 780, height: 610))
        pump(0.20)
        if let rep = lgHost.bitmapImageRepForCachingDisplay(in: lgHost.bounds) {
            lgHost.cacheDisplay(in: lgHost.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.work/scan-m8-mac.png"))
            }
        }

        // Accept lighting group via single-step atomic BatchUndoOperation; verify exposure/Lab Tech untouched
        var lgSnaps: [String: BatchFrameSnapshot] = [:]
        for ev in lgEvs { if let s = m7Studio.batchSnapshot(for: ev.frame_id) { lgSnaps[ev.frame_id] = s } }
        var lgBatch = LightingGroupAnalyzer.toBatchProposal(analysis: lgRes, snapshotsByID: lgSnaps, policy: m7Studio.protectionPolicy)
        _ = try m7Studio.commitBatchProposal(&lgBatch)
        let day0AfterLG = m7Studio.library.frames[frameIDs[0]]!.edit.activeScan!.warmth
        precondition(day0AfterLG < 0.0 && m7Studio.library.frames[frameIDs[0]]!.edit.manual["film_ev"] == 0.3)
        // Protected sunset, silhouette, locked untouched
        precondition(abs((m7Studio.library.frames[frameIDs[7]]!.edit.activeScan?.warmth ?? 0) - 0.18) < 1e-5)
        // Undo lighting group in ONE step
        let (lgUndone, _) = m7Studio.undoLastBatch()
        precondition(lgUndone == 4)
        precondition(abs((m7Studio.library.frames[frameIDs[0]]!.edit.activeScan?.warmth ?? 0) - 0.03) < 1e-5)

        // 13. Milestone 9: Atomic Batch Export, Same-Named Collisions, Post-Queue Freeze, Cancel/Retry, Paired Proofs & Recipes-Off
        let m9Dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-scan-m9-\(UUID().uuidString)")
        let m9Dest = m9Dir.appendingPathComponent("exports")
        try FileManager.default.createDirectory(at: m9Dest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: m9Dir) }

        func makeTestPNG(_ path: URL, r: UInt8, g: UInt8, b: UInt8, w: Int = 64, h: Int = 48) throws {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)!
            let ptr = rep.bitmapData!
            for i in 0..<(w * h) {
                ptr[i * 4 + 0] = r; ptr[i * 4 + 1] = g; ptr[i * 4 + 2] = b; ptr[i * 4 + 3] = 255
            }
            try rep.representation(using: .png, properties: [:])!.write(to: path)
        }

        let sameA = m9Dir.appendingPathComponent("folderA/IMG_0001.png")
        let sameB = m9Dir.appendingPathComponent("folderB/IMG_0001.png")
        let missURL = m9Dir.appendingPathComponent("missing/GONE.png")
        let cropURL = m9Dir.appendingPathComponent("folderC/CROPPED.png")
        let proofURL = m9Dir.appendingPathComponent("folderD/PORTRAIT.png")
        try makeTestPNG(sameA, r: 95, g: 115, b: 145)
        try makeTestPNG(sameB, r: 155, g: 120, b: 98)
        try makeTestPNG(cropURL, r: 120, g: 135, b: 112)
        try makeTestPNG(proofURL, r: 140, g: 120, b: 108)

        let m9Studio = Studio(libraryURL: m9Dir.appendingPathComponent("lib.json"),
                              proofHistoryURL: m9Dir.appendingPathComponent("hist.json"),
                              presetLibraryURL: m9Dir.appendingPathComponent("presets.json"))
        let ids9 = m9Studio.library.add([sameA, sameB, cropURL, proofURL], framing: [:])
        m9Studio.library.frames[ids9[0]]!.edit.setStock("ektachrome100")
        m9Studio.library.frames[ids9[0]]!.edit.slide_view = "lab_scan"
        m9Studio.library.frames[ids9[0]]!.edit.storeScan(ScanFinish(exposure: 0.35, contrast: 18.0))
        m9Studio.library.frames[ids9[1]]!.edit.storeScan(ScanFinish(warmth: 0.12))
        m9Studio.library.frames[ids9[2]]!.edit.crop = [0.25, 0.25, 0.5, 0.5]
        m9Studio.library.frames[ids9[2]]!.edit.storeScan(ScanFinish(midtones: 16.0))
        m9Studio.library.frames[ids9[3]]!.edit.setStock("provia100f")
        m9Studio.library.frames[ids9[3]]!.edit.slide_view = "lab_scan"
        m9Studio.library.frames[ids9[3]]!.edit.storeScan(ScanFinish(exposure: -0.20))

        let enc9 = JSONEncoder(); enc9.outputFormatting = [.sortedKeys]
        let proofEditData = try enc9.encode(m9Studio.library.frames[ids9[3]]!.edit)
        let m9Ctrl = MacBatchExportController(
            defaultScope: .selection,
            setup: BatchExportSetup(format: .png16, accelerated: true, includeRecipes: true,
                                    includeUnadjustedPair: false, namingTemplate: "{source}",
                                    collisionPolicy: .numberedCopy),
            defaults: UserDefaults(suiteName: "fc.test.m9.\(UUID().uuidString)")!
        )
        m9Ctrl.destinationURL = m9Dest
        m9Ctrl.items = [
            FrozenExportItem(id: "a", frameID: ids9[0], originalURL: sameA,
                             expectedSourceSHA256: BatchExportNaming.sha256Hex(of: sameA),
                             frozenEditData: try enc9.encode(m9Studio.library.frames[ids9[0]]!.edit),
                             frozenDecisionData: nil, stockName: "Ektachrome 100", outputName: "Lab Scan",
                             rollName: "Roll 1", frameNumber: 1, proofName: nil, hasScan: true, isVirtualStock: false, variantID: nil),
            FrozenExportItem(id: "b", frameID: ids9[1], originalURL: sameB,
                             expectedSourceSHA256: BatchExportNaming.sha256Hex(of: sameB),
                             frozenEditData: try enc9.encode(m9Studio.library.frames[ids9[1]]!.edit),
                             frozenDecisionData: nil, stockName: "Portra 400", outputName: "Endura",
                             rollName: "Roll 1", frameNumber: 2, proofName: nil, hasScan: true, isVirtualStock: false, variantID: nil),
            FrozenExportItem(id: "miss", frameID: missURL.path, originalURL: missURL,
                             expectedSourceSHA256: nil,
                             frozenEditData: try enc9.encode(Edit()), frozenDecisionData: nil,
                             stockName: "Portra 400", outputName: "Endura",
                             rollName: "Roll 1", frameNumber: 3, proofName: nil, hasScan: false, isVirtualStock: false, variantID: nil),
            FrozenExportItem(id: "crop", frameID: ids9[2], originalURL: cropURL,
                             expectedSourceSHA256: BatchExportNaming.sha256Hex(of: cropURL),
                             frozenEditData: try enc9.encode(m9Studio.library.frames[ids9[2]]!.edit),
                             frozenDecisionData: nil, stockName: "Portra 400", outputName: "Endura",
                             rollName: "Roll 1", frameNumber: 4, proofName: nil, hasScan: true, isVirtualStock: false, variantID: nil),
            FrozenExportItem(id: "proof", frameID: ids9[3], originalURL: proofURL,
                             expectedSourceSHA256: BatchExportNaming.sha256Hex(of: proofURL),
                             frozenEditData: proofEditData, frozenDecisionData: nil,
                             stockName: "Provia 100F", outputName: "Lab Scan",
                             rollName: "Roll 1", frameNumber: 5, proofName: "Final Portrait", hasScan: true, isVirtualStock: false, variantID: nil),
        ]

        // Mutate live frame 0 AFTER queuing -> frozen queue item must NOT change!
        m9Studio.library.frames[ids9[0]]!.edit.setStock("cinestill800t")
        m9Studio.library.frames[ids9[0]]!.edit.storeScan(ScanFinish(exposure: -2.0))

        // Run & cancel right after item 0 completes
        var done1 = false
        Task { @MainActor in
            await m9Ctrl.start(studio: m9Studio, onlyUnfinished: false) { idx in
                if idx == 0 { m9Ctrl.cancel() }
            }
            done1 = true
        }
        let m9Deadline1 = Date().addingTimeInterval(45)
        while !done1 && Date() < m9Deadline1 { pump(0.05) }
        precondition(done1 && m9Ctrl.completedCount == 1)
        let firstPub = m9Ctrl.items[0].publishedFiles
        precondition(firstPub.count == 2)
        // Verify zero leftover temp files after cancel
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: m9Dest.path))?.filter { $0.hasPrefix(".fc-tmp-") } ?? []
        precondition(leftovers.isEmpty)

        // Retry unfinished only
        var done2 = false
        Task { @MainActor in
            await m9Ctrl.start(studio: m9Studio, onlyUnfinished: true)
            done2 = true
        }
        let m9Deadline2 = Date().addingTimeInterval(45)
        while !done2 && Date() < m9Deadline2 { pump(0.05) }
        precondition(done2 && m9Ctrl.completedCount == 4 && m9Ctrl.failedCount == 1)
        precondition(m9Ctrl.items[0].publishedFiles == firstPub)
        // Same-named originals got unique filenames (`IMG_0001.png` and `IMG_0001-2.png`)
        precondition(m9Ctrl.items[0].publishedFiles[0].lastPathComponent == "IMG_0001.png")
        precondition(m9Ctrl.items[1].publishedFiles[0].lastPathComponent == "IMG_0001-2.png")
        // Queued edit was used for item 0 (Ektachrome 100 +0.35 EV, NOT mutated CineStill -2.0 EV!)
        let side0 = try JSONSerialization.jsonObject(with: Data(contentsOf: m9Ctrl.items[0].publishedFiles[1])) as! [String: Any]
        precondition((side0["settings"] as? [String: Any])?["slide_stock"] as? String == "ektachrome100")
        precondition(((side0["scan"] as? [String: Any])?["tone"] as? [String: Double])?["exposure"] == 0.35)
        // Missing item reported missingOriginal
        if case .failed(let kind, _) = m9Ctrl.items[2].status { precondition(kind == .missingOriginal) }
        else { preconditionFailure("Expected missingOriginal failure") }

        // Visual capture of MacBatchExportSheet showing completed, unique names, and missing original Relink recovery!
        let expView = MacBatchExportSheet(m: m9Studio, prefilledController: m9Ctrl)
        let expHost = NSHostingView(rootView: expView)
        expHost.frame = NSRect(x: 0, y: 0, width: 780, height: 610)
        window.contentView = expHost
        window.setContentSize(NSSize(width: 780, height: 610))
        pump(0.20)
        if let rep = expHost.bitmapImageRepForCachingDisplay(in: expHost.bounds) {
            expHost.cacheDisplay(in: expHost.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/.work/scan-m9-mac.png"))
            }
        }

        // Disabling recipes produces ONLY images (zero .film.json files)
        let m9DestNoRec = m9Dir.appendingPathComponent("exports_no_recipes")
        try FileManager.default.createDirectory(at: m9DestNoRec, withIntermediateDirectories: true)
        let nrCtrl = MacBatchExportController(
            defaultScope: .selection,
            setup: BatchExportSetup(format: .jpeg, accelerated: true, includeRecipes: false,
                                    includeUnadjustedPair: false, namingTemplate: "{source}",
                                    collisionPolicy: .numberedCopy),
            defaults: UserDefaults(suiteName: "fc.test.m9.nr.\(UUID().uuidString)")!
        )
        nrCtrl.destinationURL = m9DestNoRec
        nrCtrl.items = [FrozenExportItem(
            id: "nr", frameID: ids9[1], originalURL: sameB,
            expectedSourceSHA256: BatchExportNaming.sha256Hex(of: sameB),
            frozenEditData: try enc9.encode(m9Studio.library.frames[ids9[1]]!.edit),
            frozenDecisionData: nil, stockName: "Portra 400", outputName: "Endura",
            rollName: nil, frameNumber: 1, proofName: nil, hasScan: true, isVirtualStock: false, variantID: nil
        )]
        var done3 = false
        Task { @MainActor in await nrCtrl.start(studio: m9Studio); done3 = true }
        let m9Deadline3 = Date().addingTimeInterval(30)
        while !done3 && Date() < m9Deadline3 { pump(0.05) }
        precondition(done3 && nrCtrl.completedCount == 1)
        let nrFiles = try FileManager.default.contentsOfDirectory(atPath: m9DestNoRec.path)
        precondition(nrFiles == ["IMG_0001.jpg"])

        print("Mac Scan Milestone 1–9 checks passed · Full Roadmap Verified (Atomic Batch Export, Collisions, Freeze, Cancel/Retry & Recovery).")
    }
}
