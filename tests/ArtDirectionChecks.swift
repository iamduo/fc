import AppKit
import SwiftUI

@main struct ArtDirectionChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        // Verify full 39-stock catalog parity
        precondition(ArtStock.all.count == 39, "Expected 39 stocks, got \(ArtStock.all.count)")
        precondition(ArtStock.released.count == 13, "Expected 13 released stocks")
        precondition(ArtStock.underReviewList.count == 26, "Expected 26 under review stocks")
        precondition(NdotGlyphs.columns(for: "FC (1) +0.50 EV") > 40)

        let outDir = URL(fileURLWithPath: ".work/art-captures")
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        guard let sampleURL = ArtSample.defaultPhotoURL() else {
            throw Problem("Missing SampleCoast.png")
        }

        // Capture a SwiftUI view at crisp 2x Retina resolution
        func renderView<V: View>(_ view: V, size: CGSize, name: String, settle: (() -> Void)? = nil) throws {
            let host = NSHostingView(rootView: view)
            let frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.frame = frame

            settle?()

            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))

            let scale = 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width) * scale,
                pixelsHigh: Int(size.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else { throw Problem("Failed creating Retina bitmap") }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            let dest = outDir.appendingPathComponent(name + ".png")
            guard let png = rep.representation(using: .png, properties: [:]) else {
                throw Problem("PNG encode failed for " + name)
            }
            try png.write(to: dest)
            print("Captured \(name).png (\(Int(size.width)*scale)x\(Int(size.height)*scale))")
        }

        func waitStudio(_ m: Studio, strip: VisualScale? = nil, label: String) throws {
            let deadline = Date().addingTimeInterval(35)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.06))
                if !m.error.isEmpty { throw Problem("\(label): \(m.error)") }
                if Date() > deadline { throw Problem("Timeout waiting for \(label)") }
            } while m.waiting || !m.settled
            if let strip {
                let sDeadline = Date().addingTimeInterval(15)
                while strip.items.count < 5 && Date() < sDeadline {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.06))
                }
            }
        }

        let mainSize = CGSize(width: 1400, height: 940)

        // ============================================================
        // 1. DESIGN SYSTEM SPEC SHEETS
        // ============================================================
        try renderView(NothingSpecSheet(initialMode: .obsidian), size: CGSize(width: 1060, height: 650), name: "nothing-spec")
        try renderView(TESpecSheet(initialFinish: .field), size: CGSize(width: 1080, height: 640), name: "te-spec")

        // ============================================================
        // 2. NOTHING FC (1) — REAL LIVE METAL WORKSPACE CAPTURES
        // ============================================================
        let nStudio = Studio()
        let nScale = VisualScale()
        let nFinish = LiveFinishController()
        nStudio.load(sampleURL, credit: "Film Computer · Coast Study")
        nStudio.edit.setStock("negative") // Portra 400
        nStudio.edit.manual["film_ev"] = 0.25
        nStudio.edit.assist = true
        nStudio.changed()
        try waitStudio(nStudio, label: "nothing-init")

        // 2a. Nothing Develop (Obsidian OLED)
        try renderView(
            NothingWorkspace(m: nStudio, scale: nScale, finishCtrl: nFinish,
                             initialMode: .obsidian, initialStage: .develop, titleInset: 24),
            size: mainSize, name: "nothing-develop-obsidian"
        ) {
            try? waitStudio(nStudio, strip: nScale, label: "nothing-develop-obsidian")
        }

        // 2b. Nothing Develop (Chalk Matte Light)
        try renderView(
            NothingWorkspace(m: nStudio, scale: nScale, finishCtrl: nFinish,
                             initialMode: .chalk, initialStage: .develop, titleInset: 24),
            size: mainSize, name: "nothing-develop-chalk"
        ) {
            try? waitStudio(nStudio, strip: nScale, label: "nothing-develop-chalk")
        }

        // 2c. Nothing Output (CineStill 800T -> Endura / Print EV)
        nStudio.edit.setStock("cinestill800t")
        nStudio.edit.manual["film_ev"] = 0.0
        nStudio.edit.manual["print_ev"] = 0.20
        nStudio.selectStage(.output)
        nStudio.changed()
        try waitStudio(nStudio, label: "nothing-output-setup")
        try renderView(
            NothingWorkspace(m: nStudio, scale: nScale, finishCtrl: nFinish,
                             initialMode: .obsidian, initialStage: .output, titleInset: 24),
            size: mainSize, name: "nothing-output"
        ) {
            try? waitStudio(nStudio, strip: nScale, label: "nothing-output")
        }

        // 2d. Nothing Finish (Real Metal Tone + Live Dot-Matrix RGB Scope!)
        nStudio.edit.setStock("negative")
        nStudio.edit.manual["film_ev"] = 0.0
        nStudio.edit.manual["print_ev"] = 0.0
        nStudio.selectStage(.develop)
        try waitStudio(nStudio, label: "nothing-finish-setup")
        nFinish.sync(from: nStudio, force: true)
        nFinish.draft.exposure = 0.15
        nFinish.draft.contrast = 18
        nFinish.draft.shadows = 12
        nFinish.draft.highlights = -14
        nFinish.scheduleRender(on: nStudio, immediate: true)
        nFinish.awaitSettled()
        precondition(nFinish.preview != nil && nFinish.scopes != nil, "Expected live Metal Finish preview & scopes")

        try renderView(
            NothingWorkspace(m: nStudio, scale: nScale, finishCtrl: nFinish,
                             initialMode: .obsidian, initialStage: .finish, titleInset: 24),
            size: mainSize, name: "nothing-finish"
        )

        // 2e. Nothing Transparent X-Ray 39-Stock Drawer Open
        try renderView(
            NothingWorkspace(m: nStudio, scale: nScale, finishCtrl: nFinish,
                             initialMode: .obsidian, initialStage: .develop,
                             initialShowStockDrawer: true, titleInset: 24),
            size: mainSize, name: "nothing-stocks"
        )

        // ============================================================
        // 3. TEENAGE ENGINEERING OP-FC — REAL LIVE METAL CAPTURES
        // ============================================================
        let tStudio = Studio()
        let tScale = VisualScale()
        let tFinish = LiveFinishController()
        tStudio.load(sampleURL, credit: "Film Computer · Coast Study")
        tStudio.edit.setStock("negative") // Portra 400
        tStudio.edit.manual["film_ev"] = 0.35
        tStudio.edit.finish.grain = 1.15
        tStudio.edit.finish.halation = 1.25
        tStudio.edit.finish.diffusion = 0.90
        tStudio.edit.assist = true
        tStudio.changed()
        try waitStudio(tStudio, label: "te-init")

        // 3a. TE Develop (Field Aluminum CNC Chassis)
        try renderView(
            TEWorkspace(m: tStudio, scale: tScale, finishCtrl: tFinish,
                        initialFinish: .field, initialStage: .develop, titleInset: 24),
            size: mainSize, name: "te-develop-field"
        ) {
            try? waitStudio(tStudio, label: "te-develop-field")
        }

        // 3b. TE Develop (OP-XY Stealth Matte + Live 5-Frame Contact Strip!)
        tStudio.edit.setStock("ektachrome100")
        tStudio.edit.manual["film_ev"] = 0.15
        tStudio.changed()
        try waitStudio(tStudio, label: "te-stealth-init")
        try renderView(
            TEWorkspace(m: tStudio, scale: tScale, finishCtrl: tFinish,
                        initialFinish: .stealth, initialStage: .develop,
                        initialShowContactStrip: true, titleInset: 24),
            size: mainSize, name: "te-develop-stealth"
        ) {
            try? waitStudio(tStudio, strip: tScale, label: "te-develop-stealth")
        }

        // 3c. TE Output (Field Aluminum + Live Color Enlarger OLED Schematic!)
        tStudio.edit.setStock("cinestill800t")
        tStudio.edit.manual["film_ev"] = 0.0
        tStudio.edit.manual["print_ev"] = 0.25
        tStudio.edit.manual["warmth"] = 0.12
        tStudio.edit.manual["tint"] = -0.06
        tStudio.selectStage(.output)
        tStudio.changed()
        try waitStudio(tStudio, label: "te-output-init")
        try renderView(
            TEWorkspace(m: tStudio, scale: tScale, finishCtrl: tFinish,
                        initialFinish: .field, initialStage: .output, titleInset: 24),
            size: mainSize, name: "te-output"
        )

        // 3d. TE Finish (Real Metal RGB Histogram + Tone Curve OLED Oscilloscope!)
        tStudio.edit.setStock("negative")
        tStudio.edit.manual["film_ev"] = 0.0
        tStudio.edit.manual["print_ev"] = 0.0
        tStudio.selectStage(.develop)
        tStudio.changed()
        try waitStudio(tStudio, label: "te-finish-init")
        tFinish.sync(from: tStudio, force: true)
        tFinish.awaitSettled()
        tFinish.draft.exposure = 0.15
        tFinish.draft.contrast = 22
        tFinish.draft.shadows = 14
        tFinish.draft.highlights = -16
        tFinish.scheduleRender(on: tStudio, immediate: true)
        tFinish.awaitSettled()
        precondition(tFinish.preview != nil && tFinish.scopes != nil && !(tFinish.scopes?.histR.isEmpty ?? true),
                     "Expected live Metal TE Finish preview & RGB histogram scopes")

        try renderView(
            TEWorkspace(m: tStudio, scale: tScale, finishCtrl: tFinish,
                        initialFinish: .field, initialStage: .finish, titleInset: 24),
            size: mainSize, name: "te-finish"
        )

        // 3e. TE Geometric Film Cassette Tray Open
        try renderView(
            TEWorkspace(m: tStudio, scale: tScale, finishCtrl: tFinish,
                        initialFinish: .field, initialStage: .develop,
                        initialShowStockTray: true, titleInset: 24),
            size: mainSize, name: "te-stocks"
        )

        print("ALL 12 RETINA ART-DIRECTION CAPTURES PASSED!")
    }
}
