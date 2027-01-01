import SwiftUI
import XCTest
@testable import FilmComputerPad

@MainActor final class PadChecks: XCTestCase {
    func testWideTIFF() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tif")
        defer { try? FileManager.default.removeItem(at: url) }
        var samples = [UInt16]()
        for value in UInt16.min...UInt16.max {
            samples.append(contentsOf: [value, value, value, UInt16.max])
        }
        samples[0] = 65535
        let provider = try XCTUnwrap(CGDataProvider(data: samples.withUnsafeBytes { Data($0) } as CFData))
        let image = try XCTUnwrap(CGImage(width: 256, height: 256, bitsPerComponent: 16, bitsPerPixel: 64,
            bytesPerRow: 2048, space: CGColorSpace(name: CGColorSpace.displayP3)!,
            bitmapInfo: .init(rawValue: Raster.info), provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let full = try Raster.read(url)
        XCTAssertEqual(full.data[0], 0.7641, accuracy: 0.001)
        var sum = Double(full.data[0])
        for i in 1..<65536 {
            if i > 1 && full.data[3*i] <= full.data[3*i-3] {
                XCTFail("Lost adjacent TIFF levels at \(i)")
                break
            }
            sum += Double(full.data[3*i])
        }
        let small = try Raster.read(url, previewEdge: 1)
        XCTAssertEqual(small.nativeWidth, 256)
        XCTAssertEqual(small.w, 1)
        XCTAssertEqual(small.data[0], Float(sum/65536), accuracy: 0.0001)
    }
    private func fixture() async throws -> Frame {
        if let frame = try Frame.load().first { return frame }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let chart = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 90)).pngData { ctx in
            for i in 0..<12 {
                UIColor(red: CGFloat(i)/12, green: 0.5, blue: CGFloat(12-i)/12, alpha: 1).setFill()
                ctx.fill(CGRect(x: i*10, y: 0, width: 10, height: 90))
            }
        }
        try chart.write(to: url)
        return try await Darkroom.shared.importPhoto(url)
    }

    func testLibraryRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("index.json")
        let frames = (0..<5).map { i in
            Frame(id: String(i), name: "Frame \(i)", file: "file", width: 12, height: 8, anchor: 0, example: false)
        }
        let library = PhotoLibrary(file: file)
        try library.load(frames)
        let s = library.sessions
        XCTAssertEqual(library.singles.count, 5)
        s[0].update { $0.manual[.exposure] = 0.5; $0.intent = .portrait; $0.finish.grain = 1.25 }
        library.toggle(s[0])
        library.finishImport([s[0]], fresh: [], target: nil)
        XCTAssertEqual(library.opened?.id, "0")
        XCTAssertNil(library.editorRoll)
        library.close()
        library.finishImport([s[1], s[0], s[2], s[1]], fresh: [], target: nil)
        let first = try XCTUnwrap(library.sheet)
        XCTAssertEqual(first.frames, ["1", "0", "2"])
        library.rename(first, to: "Coast")
        s[1].useStock(1, individual: true)
        library.setDefault(1, for: first)
        library.setDefault(2, for: try XCTUnwrap(library.sheet))
        XCTAssertEqual(s[1].edit.index, 1, "An explicit stock stays independent even after the roll matched it")
        XCTAssertEqual(s[0].edit.index, 2)
        XCTAssertEqual(s[0].edit.intent, .portrait)
        XCTAssertEqual(s[0].edit.finish.grain, 1.25)
        XCTAssertEqual(s[0].edit.offset(.exposure), 0.5)
        XCTAssertTrue(library.index.picks.contains("0"))
        library.open(s[2])
        library.close()
        library.group([s[3], s[4]], into: library.sheet, fresh: ["3"])
        XCTAssertEqual(s[3].edit.index, 2)
        XCTAssertTrue(try XCTUnwrap(library.sheet).follows(s[3]))
        XCTAssertFalse(try XCTUnwrap(library.sheet).follows(s[4]))
        library.separate(["3", "4"])
        XCTAssertEqual(s[3].edit.index, 2)
        let again = PhotoLibrary(file: file)
        try again.load(frames)
        let restored = try XCTUnwrap(again.rolls.first)
        XCTAssertEqual(restored.name, "Coast")
        XCTAssertEqual(restored.stockIndex, 2)
        XCTAssertEqual(restored.frames, first.frames)
        XCTAssertEqual(again.resume(restored)?.id, "2")
        again.onlyPicks = true
        XCTAssertEqual(again.resume(restored)?.id, "0")
        again.separate(Set(restored.frames))
        XCTAssertTrue(again.rolls.isEmpty)
        XCTAssertEqual(again.singles.count, 5)
        XCTAssertEqual(again.index.picks, ["0"])
    }

    func testMultiFileIntake() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let library = PhotoLibrary(file: folder.appendingPathComponent("index.json"))
        try library.load([])
        let intake = Intake()
        defer {
            for s in library.sessions where !s.frame.example && Session.testing {
                try? fm.removeItem(at: s.frame.folder)
            }
        }
        let inputs: [Intake.Input] = try (0..<12).map { i in
            let url = folder.appendingPathComponent("Shot \(i).png")
            let data = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 48)).pngData { ctx in
                UIColor(red: CGFloat(i)/12, green: 0.45, blue: 0.3, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 72, height: 48))
            }
            try data.write(to: url)
            return .file(url)
        }
        func waitForImport() async throws {
            for _ in 0..<600 {
                if intake.progress == nil { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Import did not finish")
        }
        intake.newName = "Field notes"
        intake.start(Array(inputs.prefix(10)) + [inputs[0]], library: library)
        try await waitForImport()
        let roll = try XCTUnwrap(library.sheet)
        XCTAssertEqual(roll.name, "Field notes")
        XCTAssertEqual(roll.frames.count, 10)
        XCTAssertEqual(library.members(roll).map(\.frame.name), (0..<10).map { "Shot \($0)" })
        library.setDefault(1, for: roll)
        intake.start([inputs[10], .file(folder.appendingPathComponent("Missing.png")), inputs[11]], library: library)
        try await waitForImport()
        let expanded = try XCTUnwrap(library.sheet)
        XCTAssertEqual(expanded.frames.count, 12)
        XCTAssertNotNil(library.issue, "Report failed files without dropping successful imports")
        XCTAssertTrue(library.members(expanded).allSatisfy { $0.edit.index == 1 && expanded.follows($0) })
        library.browse()
        intake.start([inputs[4]], library: library)
        try await waitForImport()
        XCTAssertEqual(library.opened?.frame.name, "Shot 4")
        XCTAssertEqual(library.sessions.count, 12)
        XCTAssertTrue(library.sessions.allSatisfy { $0.edit.crop == nil })
        XCTAssertEqual(library.editorRoll?.id, expanded.id)
    }

    func testContactCache() async throws {
        let frame = try await fixture()
        let cache = ContactCache()
        let original = try await cache.image(frame, edit: Edit())
        XCTAssertLessThanOrEqual(max(original.width, original.height), 720)
        let placeholder = Frame(id: frame.id, name: "Cache test", file: "unavailable",
                                width: frame.width, height: frame.height, anchor: frame.anchor, example: false)
        let hit = try await cache.image(placeholder, edit: Edit())
        XCTAssertEqual(original.width, hit.width, "A warm cache should not need access to the original")
        await cache.discard()
        await Darkroom.shared.discard()
        var edit = Edit()
        edit.manual[.exposure] = 1.25
        do {
            _ = try await cache.image(placeholder, edit: edit)
            XCTFail("A changed adjustment must invalidate the thumbnail")
        } catch is Failure {}
        let new = try await cache.image(frame, edit: edit)
        XCTAssertEqual(original.height, new.height)
        await cache.remove(frame)
    }

    func testStripPerformance() async throws {
        let frame = try await fixture()
        for backend: PreviewBackend in [.cpu, .metal] {
            let room = Darkroom(backend: backend)
            let session = Session(frame)
            let original = try await room.develop(frame, session.edit)
            func populate() async throws {
                for value in session.choices {
                    let trial = session.variant(value, axis: session.axis)
                    let image = try await room.develop(frame, trial.edit)
                    if value == 0 { XCTAssertTrue(image === original) }
                }
            }
            let clock = ContinuousClock()
            let initial = try await clock.measure { try await populate() }
            let taps = try await clock.measure {
                for ev in [1.5, 3, 0, -1.5, -3, 1.5] {
                    session.preview(ev)
                    session.apply()
                    _ = try await room.develop(frame, session.edit)
                    try await populate()
                }
            }
            // Compare the same pixels. Keep the CPU at proof resolution
            // instead of using its low-resolution gesture fallback.
            let sweep = try await clock.measure {
                for i in 1...10 {
                    session.preview(Double(i) * 0.04)
                    let image = try await room.develop(frame, session.live,
                                                       resolution: backend == .metal ? .interactive : .proof)
                    XCTAssertEqual(image.width, original.width)
                    XCTAssertEqual(image.height, original.height)
                }
            }
            print("Strip benchmark \(backend) \(original.width)×\(original.height) populate \(initial), six taps \(taps), ten drag samples \(sweep)")
            if backend == .metal {
                let sample = try await room.develop(frame, session.live, resolution: .interactive)
                session.apply()
                let proof = try await room.develop(frame, session.edit)
                XCTAssertTrue(sample === proof)
            }
        }
    }

    func testStockLabReplay() async throws {
        let frame = try await fixture()
        let s = Session(frame)
        let host = LabHost(s)
        let job = LabRequest(key: "r.peak", changes: ["r.peak": -5])
        let proof = try await host.stockLabFrames(job, previous: nil)
        XCTAssertEqual(proof.frames.count, 5)
        try host.applyVariation(proof.frozen, name: "Test film", save: false)
        XCTAssertEqual(s.edit.virtual?.changes, job.changes)
        let recipe = Recipe(frame, edit: s.edit, decision: try XCTUnwrap(s.edit.frozen))
        let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        XCTAssertEqual(try decoded.replay(on: frame).virtual, s.edit.virtual)
        if frame.example {
            // Only generated example metadata may leave the test sandbox.
            let artifact = XCTAttachment(data: try JSONEncoder().encode(recipe), uniformTypeIdentifier: "public.json")
            artifact.name = "StockLabRecipe"
            artifact.lifetime = .keepAlways
            add(artifact)
        }
        var legacy = s.edit
        legacy.virtual = nil
        legacy.areaGrain = nil
        let old = Recipe(frame, edit: legacy, decision: try XCTUnwrap(legacy.frozen))
        XCTAssertEqual(try old.replay(on: frame).areaGrain, false)
        XCTAssertEqual(old.renderer_sha256, s.stock.model)
        XCTAssertNotEqual(old.renderer_sha256, Edit().model(s.stock))
        s.undo()
        XCTAssertNil(s.edit.virtual)
        s.redo()
        XCTAssertEqual(s.filmName, "Test film")
    }

    func testLensFilters() async throws {
        let frame = try await fixture()
        let room = Darkroom(backend: .cpu)
        let edit = Edit(index: 1)
        let meter = try await room.resolve(frame, edit)
        var proofs = Set<Data>()
        XCTAssertEqual(Set(Catalog.shared.lenses), Set(LensFilter.allCases))
        for lens in LensFilter.allCases {
            var trial = edit
            trial.lens = lens
            XCTAssertEqual(MeterKey(frame, trial), MeterKey(frame, edit))
            let recipe = Recipe(frame, edit: trial, decision: meter)
            let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
            let saved = try decoded.replay(on: frame)
            XCTAssertEqual(saved.lens, lens)
            XCTAssertEqual(saved.frozen, meter)
            let result = try await room.develop(frame, saved)
            proofs.insert(try XCTUnwrap(result.dataProvider?.data) as Data)
            if frame.example {
                let artifact = XCTAttachment(data: try JSONEncoder().encode(recipe), uniformTypeIdentifier: "public.json")
                artifact.name = "LensRecipe-" + lens.rawValue
                artifact.lifetime = .keepAlways
                add(artifact)
            }
        }
        XCTAssertEqual(proofs.count, LensFilter.allCases.count)
    }

    func testStockVersionPicker() async throws {
        let frame = try await fixture()
        let session = Session(frame)
        for i in frame.stocks.indices where frame.stocks[i].slide || ["negative", "original"].contains(frame.stocks[i].id) {
            let stock = frame.stocks[i]
            session.useStock(i, individual: false)
            let fresh = session.edit, choices = fresh.versions
            XCTAssertEqual(choices.current, choices.releases.first)
            XCTAssertNil(choices.badge)
            let data = try JSONEncoder().encode(Recipe(frame, edit: fresh, decision: Decision()))
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("stock_variant"))
            for version in choices.releases + choices.experiments {
                session.update { $0.selectVersion(version) }
                let edit = session.edit
                XCTAssertEqual(edit.versions.current, version)
                XCTAssertEqual(edit.canBeRollStock, version.variant == nil && version.areaGrain && !version.stockGrain)
                XCTAssertEqual(Session(frame, savedData: try JSONEncoder().encode(edit)).edit, edit)
                let recipe = Recipe(frame, edit: edit, decision: Decision())
                let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
                XCTAssertEqual(try decoded.replay(on: frame).versions.current, version)
                XCTAssertEqual(recipe.settings.stock_variant, version.variant)
                if let id = version.variant {
                    XCTAssertEqual(recipe.stock_revision, id)
                    XCTAssertNotEqual(PrintKey(frame, fresh, .proof), PrintKey(frame, edit, .proof))
                    var scan = edit
                    scan.slideView = "lab_scan"
                    XCTAssertEqual(scan.model(stock), edit.variant?.model)
                    scan.lens = .blue
                    XCTAssertNotEqual(scan.model(stock), edit.variant?.model)
                    scan.slideView = "lightbox"
                    let lightbox = Recipe(frame, edit: scan, decision: Decision())
                    XCTAssertEqual(lightbox.stock_revision, id)
                    XCTAssertEqual(try lightbox.replay(on: frame).stockVariant, id)
                } else if edit.lightbox {
                    XCTAssertEqual(recipe.stock_revision, stock.lightbox?.revision)
                } else if version.stockGrain {
                    XCTAssertEqual(recipe.stock_revision, stock.grainRevision)
                } else if version.negativeFidelity == true {
                    XCTAssertEqual(recipe.stock_revision, stock.fidelityRevision)
                } else {
                    XCTAssertEqual(recipe.stock_revision, version.areaGrain ? stock.areaRevision : stock.revision)
                }
            }
            session.update { $0.selectVersion(choices.releases[0]) }
            XCTAssertEqual(session.edit, fresh)
        }
    }

    func testNegativeFidelityAndSavedEditPreservation() async throws {
        let frame = try await fixture()
        let portra = try XCTUnwrap(Catalog.shared.stocks.first { $0.id == "negative" })
        let csIdx = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "cinestill800t" })
        let cs = Catalog.shared.stocks[csIdx]
        XCTAssertTrue(portra.supportsNegativeFidelity)
        XCTAssertEqual(portra.fidelityRevision, "portra400-endura-v3")
        XCTAssertEqual(cs.fidelityRevision, "cinestill800t-v7")

        // Fresh negative edit defaults to full fidelity across all four upgrades and round-trips cleanly.
        let fresh = Edit.fresh(for: frame)
        XCTAssertTrue(fresh.useFullFidelity)
        XCTAssertEqual(fresh.revision(portra), "portra400-endura-v3")
        let recipe = Recipe(frame, edit: fresh, decision: Decision())
        XCTAssertEqual(recipe.stock_revision, "portra400-endura-v3")
        XCTAssertEqual(recipe.settings.asymmetric_dir, true)
        XCTAssertEqual(recipe.settings.two_pop_grain, true)
        XCTAssertEqual(recipe.settings.highlight_recovery, true)
        XCTAssertEqual(recipe.settings.bayer_chroma_clean, true)
        let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        let replayed = try decoded.replay(on: frame)
        XCTAssertTrue(replayed.useFullFidelity)
        XCTAssertEqual(replayed.revision(portra), "portra400-endura-v3")

        // Pre-fidelity saved iPad edit for Portra 400 (even with legacy highlightRecovery:true)
        // must stay bit-identical to portra400-endura-v2 and never silently upgrade.
        let legacyJSON = Data("""
        {"areaGrain":true,"highlightRecovery":true,"index":0,"assisted":false,"manual":[],"pins":[]}
        """.utf8)
        let legacyEdit = try JSONDecoder().decode(Edit.self, from: legacyJSON)
        XCTAssertFalse(legacyEdit.useHighlightRecovery)
        XCTAssertFalse(legacyEdit.useAsymmetricDir)
        XCTAssertFalse(legacyEdit.useTwoPopGrain)
        XCTAssertFalse(legacyEdit.useBayerChromaClean)
        XCTAssertEqual(legacyEdit.revision(portra), "portra400-endura-v2")
        XCTAssertEqual(legacyEdit.model(portra), portra.areaModel)

        // Legacy v2 recipe (omitting fidelity keys) replays identically as v2.
        let v2Recipe = Recipe(frame, edit: legacyEdit, decision: Decision())
        XCTAssertEqual(v2Recipe.stock_revision, "portra400-endura-v2")
        let v2Decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(v2Recipe))
        let v2Replayed = try v2Decoded.replay(on: frame)
        XCTAssertFalse(v2Replayed.useAnyFidelity)
        XCTAssertEqual(v2Replayed.revision(portra), "portra400-endura-v2")

        // CPU vs Metal parity on Portra 400 v3 (asymmetric DIR + two-pop grain).
        let cpu = try await Darkroom(backend: .cpu).develop(frame, fresh)
        let gpu = try await Darkroom(backend: .metal).develop(frame, fresh)
        XCTAssertEqual(cpu.width, gpu.width)
        XCTAssertEqual(cpu.height, gpu.height)
    }

    func testIndependentStockPersistence() async throws {
        let frame = try await fixture()
        let session = Session(frame)
        let e100 = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "ektachrome100" })
        session.useStock(e100, individual: false)
        session.update { $0.manual[.exposure] = 0.35 }
        let before = session.edit
        let version = try XCTUnwrap(before.versions.experiments.first { $0.variant != nil })
        session.update { $0.selectVersion(version) }
        let independent = session.edit
        XCTAssertTrue(independent.lightbox)
        XCTAssertEqual(before.manual, independent.manual)
        session.undo()
        XCTAssertEqual(session.edit, before)
        session.redo()
        XCTAssertEqual(session.edit, independent)
        let roll = FilmRoll(id: "roll", name: "Test", created: Date(), stockID: "ektachrome100")
        XCTAssertFalse(roll.follows(session))
        session.useStock(e100, individual: false)
        XCTAssertTrue(roll.follows(session))
        XCTAssertNil(session.edit.stockVariant)
        session.undo()
        session.useStock(0, individual: false)
        XCTAssertNil(session.edit.stockVariant)
        XCTAssertNil(session.printView(stock: frame.stocks[e100]).edit.stockVariant)
        session.undo()
        XCTAssertNil(session.printView(stock: frame.stocks[0]).edit.stockVariant)
        XCTAssertEqual(session.printView(stock: frame.stocks[e100]).edit.stockVariant, independent.stockVariant)
        let recipe = Recipe(frame, edit: independent, decision: Decision())
        let data = try JSONEncoder().encode(recipe)
        for (key, invalid) in ["stock_variant": "missing" as Any, "area_grain": false, "stock_grain": true] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            var settings = try XCTUnwrap(object["settings"] as? [String: Any])
            settings[key] = invalid
            object["settings"] = settings
            let decoded = try JSONDecoder().decode(Recipe.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertThrowsError(try decoded.replay(on: frame))
        }
    }

    func testCineStill15DVariant() async throws {
        guard let csIndex = Catalog.shared.stocks.firstIndex(where: { $0.id == "cinestill800t" }) else {
            return XCTFail("CineStill 800T missing from catalog")
        }
        let stock = Catalog.shared.stocks[csIndex]
        guard let variant = stock.variants?.first(where: { $0.id == "cinestill800t-15d-v1" }) else {
            throw XCTSkip("cinestill800t-15d-v1 pack not bundled")
        }
        XCTAssertTrue(variant.isHighlightRecovery)
        let packURL = Catalog.folder.appendingPathComponent("cinestill800t-15d-v1.fcv")
        XCTAssertTrue(FileManager.default.fileExists(atPath: packURL.path))

        // 1. Version picker exposes 15D under CineStill 800T and preserves Halation support.
        let nonRawFrame = Frame(id: "nonraw", name: "SDR", file: "nonraw.jpg", width: 12, height: 8, anchor: 0, example: false)
        let session = Session(nonRawFrame)
        session.useStock(csIndex, individual: false)
        XCTAssertEqual(session.edit.versions.experiments.first?.variant, "cinestill800t-15d-v1")
        XCTAssertTrue(session.edit.versions.experiments.first?.requiresRaw == true)
        XCTAssertNil(session.edit.stockVariant)
        XCTAssertTrue(session.edit.supportsHalation)

        let expVersion = try XCTUnwrap(session.edit.versions.experiments.first)
        session.update { $0.selectVersion(expVersion) }
        XCTAssertEqual(session.edit.stockVariant, "cinestill800t-15d-v1")
        XCTAssertEqual(session.edit.highlightVariant, "cinestill800t-15d-v1")
        XCTAssertNil(session.edit.independentVariant)
        XCTAssertTrue(session.edit.supportsHalation)

        // 2. Real RAW decode + CPU develop with and without 15D pack.
        guard let rawURL = Bundle(for: PadChecks.self).url(forResource: "source", withExtension: "raf", subdirectory: "Reference") else {
            throw XCTSkip("Reference RAW missing from PadChecks bundle")
        }
        let baseRaster = try Raster.read(rawURL, previewEdge: 1440, daylightGate: true)
        let hlRaster = try Raster.read(rawURL, previewEdge: 1440, daylightGate: true, highlightPack: packURL.path)
        XCTAssertEqual(baseRaster.w, hlRaster.w)
        XCTAssertEqual(baseRaster.h, hlRaster.h)
        XCTAssertEqual(baseRaster.anchor, hlRaster.anchor, accuracy: 1e-6)
        var baseMax: Float = 0
        var hlMax: Float = 0
        for i in 0..<(baseRaster.count * 3) {
            let vb = baseRaster.data[i]
            if vb > baseMax { baseMax = vb }
            let vh = hlRaster.data[i]
            if vh > hlMax { hlMax = vh }
        }
        XCTAssertGreaterThan(hlMax, baseMax + 0.25, "15D should boost clipped RAW highlights on reference RAF")

        let rawFrame = try await Darkroom.shared.importPhoto(rawURL)
        defer { if !rawFrame.example && Session.testing { try? FileManager.default.removeItem(at: rawFrame.folder) } }

        var editV5 = Edit(index: csIndex, assisted: false)
        editV5.highlightRecovery = false
        editV5.finish.grain = 0
        editV5.finish.halation = 1.0
        editV5.finish.diffusion = 0
        var edit15D = editV5
        edit15D.stockVariant = "cinestill800t-15d-v1"

        let cpu = Darkroom(backend: .cpu)
        let imgV5 = try await cpu.develop(rawFrame, editV5)
        let img15D = try await cpu.develop(rawFrame, edit15D)
        XCTAssertEqual(imgV5.width, img15D.width)
        XCTAssertEqual(imgV5.height, img15D.height)
        XCTAssertGreaterThan(meanAbsDiff(imgV5, img15D), 0.05)

        // 3. Recipe round-trip preserves stock_variant and revision identity.
        let rec = Recipe(rawFrame, edit: edit15D, decision: Decision(), sceneWB: hlRaster.sceneWB)
        XCTAssertEqual(rec.stock_revision, "cinestill800t-15d-v1")
        XCTAssertEqual(rec.settings.stock_variant, "cinestill800t-15d-v1")
        let encoded = try JSONEncoder().encode(rec)
        let decoded = try JSONDecoder().decode(Recipe.self, from: encoded)
        let replayed = try decoded.replay(on: rawFrame)
        XCTAssertEqual(replayed.stockVariant, "cinestill800t-15d-v1")
        XCTAssertEqual(replayed.highlightVariant, "cinestill800t-15d-v1")
    }

    func testSlideViewing() async throws {
        let frame = try await fixture()
        let session = Session(frame)
        let oldTransform = "8bbfc4aaa5e48cdd6af01ffc831416d3627dc4cdca0d4f10465324277fea4e5b"
        XCTAssertTrue(Catalog.shared.compatible.contains(oldTransform))
        let cpu = Darkroom(backend: .cpu)
        for index in frame.stocks.indices where frame.stocks[index].slide {
            let stock = frame.stocks[index]
            session.useStock(index, individual: false)
            XCTAssertTrue(session.edit.lightbox)
            XCTAssertFalse(session.edit.assisted)
            let fresh = Recipe(frame, edit: session.edit, decision: Decision())
            let expectedLightbox = stock.isUnderReview ? stock.id + "-v2-lightbox" : stock.id + "-v3-lightbox"
            XCTAssertEqual(fresh.stock_revision, expectedLightbox)
            XCTAssertEqual(fresh.settings.slide_view, "lightbox")
            let roundTrip = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(fresh))
            XCTAssertTrue(try roundTrip.replay(on: frame).lightbox)
            let light = try await cpu.develop(frame, session.edit)
            let scan = Edit(index: index, assisted: false)
            let old = Recipe(frame, edit: scan, decision: Decision())
            XCTAssertNil(old.settings.slide_view)
            XCTAssertEqual(old.renderer_sha256, stock.areaModel)
            XCTAssertEqual(old.stock_revision, stock.areaRevision)
            XCTAssertNotEqual(fresh.renderer_sha256, old.renderer_sha256)
            let restored = try old.replay(on: frame)
            XCTAssertEqual(restored.effectiveSlideView, "lab_scan")
            let normalized = try await cpu.develop(frame, restored)
            XCTAssertGreaterThan(meanAbsDiff(light, normalized), 100)
            let draft = VirtualStock(name: "Prior", parent: stock.parent, revision: stock.revision,
                                     renderer: stock.model, transform: oldTransform, changes: ["r.dye": 5])
            XCTAssertTrue(draft.valid(for: stock))
        }
        var old = Edit(index: 1, assisted: true)
        old.frozen = Decision(delta: ["film_ev": 0.25], status: "apply")
        old.manual[.exposure] = 0.5
        let saved = Session(frame, savedData: try JSONEncoder().encode(old))
        XCTAssertEqual(saved.edit.effectiveSlideView, "lab_scan")
        let meter = saved.meterKey
        saved.update { $0.slideView = "lightbox" }
        XCTAssertEqual(saved.meterKey, meter)
        XCTAssertEqual(saved.edit.frozen, old.frozen)
        XCTAssertEqual(saved.edit.manual, old.manual)
        XCTAssertTrue(saved.edit.assisted)
        saved.undo()
        XCTAssertEqual(saved.edit, old)
        saved.useStock(0, individual: false)
        saved.update { $0.assisted = false }
        saved.useStock(2, individual: false)
        XCTAssertTrue(saved.edit.assisted)
        XCTAssertEqual(saved.edit.effectiveSlideView, "lab_scan")
        saved.useStock(0, individual: false)
        XCTAssertFalse(saved.edit.assisted)
    }

    func testSlideStockLab() async throws {
        let session = Session(try await fixture())
        session.useStock(1, individual: false)
        let host = LabHost(session)
        let job = LabRequest(key: "r.dye", changes: ["r.dye": -5], slideView: "lab_scan")
        let proof = try await host.stockLabFrames(job, previous: nil)
        XCTAssertTrue(session.edit.lightbox)
        try host.applyVariation(proof.frozen, name: "Slide test", save: false)
        XCTAssertFalse(session.edit.lightbox)
        let draft = try XCTUnwrap(session.edit.virtual)
        let decision = session.edit.frozen
        LabHost(session).applySlideView("lightbox")
        XCTAssertEqual(session.edit.virtual, draft)
        XCTAssertEqual(session.edit.frozen, decision)
        let recipe = Recipe(session.frame, edit: session.edit, decision: try XCTUnwrap(decision))
        let replay = try recipe.replay(on: session.frame)
        XCTAssertEqual(replay.virtual, draft)
        XCTAssertTrue(replay.lightbox)
    }

    func testMetalParity() async throws {
        let frame = try await fixture()
        // Force each backend so silent fallback cannot pass this test.
        let cpu = Darkroom(backend: .cpu), gpu = Darkroom(backend: .metal)
        for index in frame.stocks.indices {
            let stock = frame.stocks[index]
            var trial = Edit(index: index, assisted: false)
            var old = trial
            old.areaGrain = false
            var variants = [trial, old]
            trial.manual = [.exposure: 0.42, .paper: -0.1, .warmth: 0.07, .tint: -0.04]
            variants.append(trial)
            trial.finish = Finish(grain: 1.9, halation: 2, diffusion: 1.6, gate_mm: 16, seed: 834)
            trial.filter = stock.slide
            variants.append(trial)
            trial.finish = Finish(grain: 0, halation: 0, diffusion: 0, gate_mm: 120)
            variants.append(trial)
            if stock.axes != nil {
                trial.finish = Finish()
                trial.stockGrain = true
                variants.append(trial)
                trial.virtual = VirtualStock(name: "Test", parent: stock.parent, revision: stock.revision,
                    renderer: stock.model, transform: Catalog.shared.transform, changes: ["r.peak": -5])
                variants.append(trial)
            }
            if stock.slide {
                var light = variants[0]
                light.slideView = "lightbox"
                variants.append(light)
                trial.slideView = "lightbox"
                for lens in LensFilter.allCases {
                    trial.lens = lens
                    variants.append(trial)
                }
            }
            var worst = 0, sum = 0, count = 0
            for edit in variants {
                let reference = try await cpu.develop(frame, edit)
                let result = try await gpu.develop(frame, edit)
                XCTAssertEqual(reference.width, result.width)
                XCTAssertEqual(reference.height, result.height)
                XCTAssertEqual(result.bitsPerComponent, 16)
                let a = try XCTUnwrap(reference.dataProvider?.data)
                let b = try XCTUnwrap(result.dataProvider?.data)
                XCTAssertEqual(CFDataGetLength(a), CFDataGetLength(b))
                let x = try XCTUnwrap(CFDataGetBytePtr(a))
                let y = try XCTUnwrap(CFDataGetBytePtr(b))
                for i in stride(from: 0, to: CFDataGetLength(a), by: 8 * 37) {
                    for channel in [0, 2, 4] {
                        let j = i + channel
                        let delta = abs(Int(x[j]) - Int(y[j]) + 256 * (Int(x[j+1]) - Int(y[j+1])))
                        worst = max(worst, delta)
                        sum += delta
                        count += 1
                    }
                }
            }
            let mean = Double(sum) / Double(count)
            print("Metal parity \(stock.id) mean \(mean) max \(worst) over \(count) 16-bit samples")
            XCTAssertLessThan(mean, 0.1, stock.id)
            XCTAssertLessThanOrEqual(worst, 4, stock.id)
        }
    }

    func testNativeRegionMetalParity() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu), gpu = Darkroom(backend: .metal)
        let regions = [
            CGRect(x: 0.0, y: 0.0, width: 0.35, height: 0.35),
            CGRect(x: 0.31, y: 0.27, width: 0.34, height: 0.38),
            CGRect(x: 0.65, y: 0.60, width: 0.35, height: 0.40)
        ]
        let slide = try XCTUnwrap(frame.stocks.firstIndex(where: { $0.slide }))
        for (index, lightbox) in [(0, false), (slide, true), (slide, false)] {
            let stock = frame.stocks[index]
            var base = Edit(index: index, assisted: false)
            if lightbox { base.slideView = "lightbox" }
            base.manual = [.exposure: 0.25, .paper: -0.08, .warmth: 0.05, .tint: -0.03]
            base.finish = Finish(grain: 1.2, halation: 1.1, diffusion: 1.0, gate_mm: 36, seed: 42)
            var cropped = base
            cropped.crop = [0.1, 0.12, 0.8, 0.76]
            let fullRef = try await cpu.develop(frame, base, resolution: .native)
            let refData = try XCTUnwrap(fullRef.dataProvider?.data)
            let refPtr = try XCTUnwrap(CFDataGetBytePtr(refData))
            let refStride = fullRef.bytesPerRow
            for edit in [base, cropped] {
                let framedRect = edit.crop.map {
                    Framing($0).pixels(CGSize(width: frame.width, height: frame.height))
                } ?? CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
                for rect in regions {
                    let (covered, tile) = try await gpu.developRegion(frame, edit, visible: rect)
                    let px = Int(framedRect.minX) + Int((covered.minX * framedRect.width).rounded())
                    let py = Int(framedRect.minY) + Int((covered.minY * framedRect.height).rounded())
                    let tileData = try XCTUnwrap(tile.dataProvider?.data)
                    let tilePtr = try XCTUnwrap(CFDataGetBytePtr(tileData))
                    let tileStride = tile.bytesPerRow
                    var worst = 0, sum = 0, count = 0
                    for row in 0..<tile.height {
                        let refRow = refPtr + (py + row) * refStride + px * 8
                        let tileRow = tilePtr + row * tileStride
                        for col in 0..<tile.width {
                            let i = col * 8
                            for channel in [0, 2, 4] {
                                let j = i + channel
                                let delta = abs(Int(refRow[j]) - Int(tileRow[j]) + 256 * (Int(refRow[j+1]) - Int(tileRow[j+1])))
                                worst = max(worst, delta)
                                sum += delta
                                count += 1
                            }
                        }
                    }
                    let mean = Double(sum) / Double(count)
                    XCTAssertLessThan(mean, 0.1, "\(stock.id) region \(rect)")
                    XCTAssertLessThanOrEqual(worst, 4, "\(stock.id) region \(rect)")
                }
            }
        }
    }

    func testWorkingStoreRoundTrip() async throws {
        let frame = try await fixture()
        let edit = Edit(index: 0, assisted: true)
        let room = Darkroom(backend: .cpu)
        let firstDecision = try await room.resolve(frame, edit)
        let firstPrint = try await room.develop(frame, edit)
        await room.discard()
        // Re-opening after discard reloads from WorkingStore on disk.
        let secondDecision = try await room.resolve(frame, edit)
        let secondPrint = try await room.develop(frame, edit)
        XCTAssertEqual(firstDecision, secondDecision)
        XCTAssertEqual(firstPrint.width, secondPrint.width)
        XCTAssertEqual(firstPrint.height, secondPrint.height)
        let a = try XCTUnwrap(firstPrint.dataProvider?.data)
        let b = try XCTUnwrap(secondPrint.dataProvider?.data)
        XCTAssertEqual(a as Data, b as Data)
    }

    func testZoomRequests() {
        let frame = Frame(id: "zoom", name: "zoom", file: "zoom.dng", width: 12000, height: 9000, anchor: 0, example: false)
        let key = PrintKey(frame, Edit(index: 0, assisted: false), .native)
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let wide = NativeRequest(key: key, visible: unit, pixels: frame.size)
        let view = CGRect(x: 0.35, y: 0.35, width: 0.22, height: 0.2)
        let close = NativeRequest(key: key, visible: view, pixels: frame.size)
        let edge = Darkroom.nativeTileEdge
        XCTAssertEqual(wide.region, unit)
        XCTAssertTrue(close.region.contains(view))
        XCTAssertLessThanOrEqual(max(close.region.width * frame.size.width,
                                     close.region.height * frame.size.height), CGFloat(edge))
        XCTAssertFalse(close.canReuse(wide, coverage: unit, tileEdge: edge, visible: view))
        XCTAssertTrue(close.canReuse(close, coverage: close.region, tileEdge: edge, visible: view))
        XCTAssertFalse(close.canReuse(close, coverage: close.region, tileEdge: edge, visible: unit))

        let stale = pad_zoom_begin(0), detail = pad_zoom_begin(1), current = pad_zoom_begin(0)
        pad_zoom_cancel_token(stale)
        XCTAssertEqual(pad_zoom_is_cancelled(stale), 1)
        XCTAssertEqual(pad_zoom_is_cancelled(current), 0)
        pad_zoom_cancel_token(current)
        XCTAssertEqual(pad_zoom_is_cancelled(current), 1)
        XCTAssertEqual(pad_zoom_is_cancelled(detail), 0)
        pad_zoom_cancel_token(detail)
        XCTAssertEqual(pad_zoom_is_cancelled(0), 0)
    }

    func testWideGrainZoomMatchesNativePrint() throws {
        // Exercise the pitch of a 11664 px negative at 36 mm in a small
        // synthetic frame. Its area grain radius exceeds the old 24 px limit.
        let w = 648, h = 384
        let rgb = [Float](repeating: 0.18, count: w * h * 3)
        let stock = try XCTUnwrap(pad_stock(Catalog.folder.appendingPathComponent("negative.fcp").path))
        defer { pad_close(stock); pad_gpu_trim() }
        let controls: [Double] = [0, 0, 0, 0, 1, 0, 0, 2, 1]
        var linear = [Float](repeating: 0, count: rgb.count)
        var ref = [UInt16](repeating: 0, count: w * h * 4)
        XCTAssertEqual(pad_render(stock, rgb, Int32(w), Int32(h), controls, 137, 0, &linear), 1)
        pad_encode(linear, Int32(w * h), &ref)
        for (x, y) in [(0, 0), (247, 137), (w - 128, h - 128)] {
            var tile = [UInt16](repeating: 0, count: 128 * 128 * 4)
            XCTAssertEqual(pad_gpu_render_region(rgb, Int32(w), Int32(h), 0, Int32(x), Int32(y),
                                                 128, 128, 128, 128, stock, 0, controls, 137, 0, &tile), 1)
            var worst = 0
            for i in 0..<(128 * 128) {
                let j = ((y + i / 128) * w + x + i % 128) * 4
                for c in 0..<3 { worst = max(worst, abs(Int(tile[i * 4 + c]) - Int(ref[j + c]))) }
            }
            XCTAssertLessThanOrEqual(worst, 4)
            XCTAssertEqual(pad_gpu_zoom_scratch_bytes(), 0)
        }
    }

    func testStreamedZoomMatchesNativeRAW() throws {
        guard let folder = Bundle(for: Self.self).url(forResource: "Reference", withExtension: nil)
        else { throw XCTSkip("Run verify.py --raw to include a local reference.") }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(files.first { Catalog.shared.raw.contains($0.pathExtension.lowercased()) })
        let stock = try XCTUnwrap(pad_stock(Catalog.folder.appendingPathComponent("ektachrome100.fcp").path))
        defer { pad_close(stock); pad_gpu_trim() }
        let version = try XCTUnwrap(Catalog.shared.stocks.first { $0.id == "ektachrome100" }?.variants?.first)
        let variant = try XCTUnwrap(pad_variant_open(Catalog.folder.appendingPathComponent(version.id + ".fcv").path))
        defer { pad_variant_close(variant) }
        let rgb = try Raster.read(file, anchor: 0.5, rawNoiseMode: RAWNoise.currentVersion)
        let w = Int32(rgb.w), h = Int32(rgb.h)
        let controls = [0.1, 0, 0, 0, 1.1, 1, 1, 36, 1]
        let token = pad_zoom_begin(0)
        try Raster.withZoomRaw(file, width: rgb.w, height: rgb.h, anchor: rgb.anchor,
                               daylightGate: false, rawNoiseMode: RAWNoise.currentVersion, cancelToken: token) { source, wb in
            XCTAssertEqual(wb, rgb.sceneWB)
            // Reuse one unpack across odd origins, real image edges and
            // single-pixel reads. The Bayer and fallback paths must agree.
            for (x, y) in [(0, 0), (w / 2 | 1, h / 2 | 1), (w - 1, h - 1)] {
                var sample = [Float](repeating: -1, count: 3)
                XCTAssertEqual(pad_zoom_copy(source, x, y, 1, 1, &sample), 1)
                for c in 0..<3 { XCTAssertEqual(sample[c], rgb.data[Int(y * w + x) * 3 + c]) }
            }
            // Include a single tile and a reduced view spanning several tiles.
            for size: Int32 in [192, 1600] {
                let width = min(size, w), height = min(size, h)
                let x = w - width, y = (h - height) / 2
                let dw = min(width, 320), dh = min(height, 320)
                var ref = [UInt16](repeating: 0, count: Int(dw * dh) * 4)
                var result = ref
                XCTAssertEqual(pad_gpu_render_region(rgb.data, w, h, 1, x, y, width, height, dw, dh,
                                                     stock, 0, controls, 123, 0, &ref), 1)
                XCTAssertEqual(pad_gpu_render_subregion(nil, source, w, h, 0, x, y, width, height, dw, dh,
                                                        stock, 0, controls, 123, 0, token, &result), 1)
                XCTAssertTrue(result == ref)
                XCTAssertEqual(pad_gpu_zoom_scratch_bytes(), 0)
                XCTAssertEqual(pad_variant_render(variant, rgb.data, nil, w, h, x, y, width, height, dw, dh,
                                                   controls, 123, 3, 1, 0, &ref), 1)
                XCTAssertEqual(pad_variant_render(variant, nil, source, w, h, x, y, width, height, dw, dh,
                                                   controls, 123, 3, 1, token, &result), 1)
                XCTAssertTrue(result == ref)
            }
            pad_zoom_cancel_token(token)
            var cancelled = [Float](repeating: -1, count: 3)
            XCTAssertEqual(pad_zoom_copy(source, 0, 0, 1, 1, &cancelled), 0)
            XCTAssertEqual(cancelled, [-1, -1, -1])
            var pixel = [UInt16](repeating: 0, count: 4)
            XCTAssertEqual(pad_gpu_render_subregion(nil, source, w, h, 0, 0, 0, 1, 1, 1, 1,
                                                    stock, 0, controls, 123, 0, token, &pixel), 2)
            XCTAssertEqual(pad_variant_render(variant, nil, source, w, h, 0, 0, 1, 1, 1, 1,
                                               controls, 123, 3, 1, token, &pixel), 2)
            XCTAssertEqual(pad_gpu_zoom_scratch_bytes(), 0)
        }
    }

    func testRepeatedZoomMemoryStability() async throws {
        let frame = try await fixture()
        let edit = Edit(index: 0, assisted: false)
        let room = Darkroom(backend: .metal)
        let rects = [
            CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0),
            CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8),
            CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            CGRect(x: 0.35, y: 0.35, width: 0.2, height: 0.2)
        ]
        for cycle in 0..<6 {
            for rect in rects {
                let (covered, tile) = try await room.developRegion(frame, edit, visible: rect)
                XCTAssertGreaterThan(tile.width, 0, "cycle \(cycle)")
                XCTAssertGreaterThan(tile.height, 0, "cycle \(cycle)")
                XCTAssertLessThanOrEqual(max(tile.width, tile.height), 2880)
                XCTAssertTrue(covered.insetBy(dx: -0.02, dy: -0.02).contains(rect))
            }
            XCTAssertGreaterThan(pad_gpu_zoom_scratch_bytes(), 0)
            await room.trimNativeScratch()
            XCTAssertEqual(pad_gpu_zoom_scratch_bytes(), 0)
        }
    }

    func testFullRangeAndRuler() async throws {
        let s = Session(try await fixture())
        for c in Control.allCases {
            s.activate(c)
            let stops = s.choices
            XCTAssertEqual(stops.count, 5)
            XCTAssertEqual(stops[2], 0, accuracy: 1e-8)
            XCTAssertEqual(stops.first!, -2 * c.step, accuracy: 1e-8)
            XCTAssertEqual(stops.last!, 2 * c.step, accuracy: 1e-8)
            let ruler = Ruler(stops: stops)
            for i in stops.indices {
                XCTAssertEqual(ruler.value(at: Double(i)/4), stops[i], accuracy: 1e-8)
                XCTAssertEqual(ruler.position(of: stops[i]), Double(i)/4, accuracy: 1e-8)
            }
            for i in -100...100 {
                let value = Double(i)/100 * 2 * c.step
                XCTAssertEqual(ruler.value(at: ruler.position(of: value)), value, accuracy: 1e-8)
            }
            // Full-range jump recenters the fine window at the destination limit.
            s.preview(c.limit)
            s.apply(recenter: true)
            XCTAssertEqual(s.choices.last!, c.limit, accuracy: 1e-8)
            XCTAssertEqual(s.choices.last! - s.choices.first!, c.step * 4, accuracy: 1e-8)
            s.undo()
            XCTAssertEqual(s.current, 0)
            XCTAssertFalse(s.canUndo)
            for value in [c.limit + 0.07, -c.limit - 0.07] {
                let pinned = Ruler(stops: c.fullStops(at: value))
                XCTAssertTrue(pinned.stops.contains(value))
                XCTAssertEqual(pinned.position(of: 0), 0.5)
                let finePinned = c.stops(centeredAt: value, value: value)
                XCTAssertTrue(finePinned.contains(value))
                XCTAssertEqual(finePinned.count, 5)
            }
        }
    }

    func testSteadyStripAndFinish() async throws {
        let s = Session(try await fixture())
        for c in Control.allCases {
            s.activate(c)
            let stops = s.choices
            // Inner stops stay steady without shifting the strip.
            s.nudge(c.step)
            XCTAssertEqual(s.choices, stops)
            s.nudge(-0.01)
            XCTAssertEqual(s.choices, stops)
            // Reaching the outer stop reveals one more fine step beyond it.
            s.preview(stops[4])
            s.apply()
            if stops[4] < c.limit - 1e-8 {
                XCTAssertEqual(s.choices[0], stops[1], accuracy: 1e-7)
                XCTAssertEqual(s.choices[3], stops[4], accuracy: 1e-7)
            }
            for _ in 0...20 { s.nudge(-c.step) }
            XCTAssertEqual(s.current, -c.limit, accuracy: 1e-7)
            XCTAssertEqual(s.choices.first!, -c.limit, accuracy: 1e-7)
            for _ in 0...20 { s.nudge(c.step) }
            XCTAssertEqual(s.current, c.limit, accuracy: 1e-7)
            XCTAssertEqual(s.choices.last!, c.limit, accuracy: 1e-7)
        }
        let before = s.edit
        s.finishPreview = Finish(grain: 1.5)
        s.finishPreview = Finish(grain: 1.6)
        XCTAssertEqual(s.live.finish.grain, 1.6)
        XCTAssertEqual(s.edit, before)
        s.commitFinish()
        XCTAssertEqual(s.edit.finish.grain, 1.6)
        s.undo()
        XCTAssertEqual(s.edit, before)
        XCTAssertFalse(s.adjusting)
    }

    func testDeepInspection() {
        let port = Viewport(size: CGSize(width: 1150, height: 530), aspect: 1.85)
        XCTAssertEqual(port.split(nil), .none)
        XCTAssertEqual(port.split(true), .trailing)
        let main = port.primary(.trailing)
        var zoom = Zoom()
        zoom.center(CGPoint(x: 0.6, y: 0.4), in: main, factor: 40)
        XCTAssertEqual(zoom.factor, 32)
        let size = CGSize(width: 420, height: 440)
        let point = CGPoint(x: 0.25, y: 0.6)
        let crop = main.detailCrop(point, size: size, power: 16)
        let moved = main.detailCrop(point, size: size, power: 16, drag: CGSize(width: 42, height: -44))
        XCTAssertEqual(moved.midX, point.x - crop.width / 10, accuracy: 1e-7)
        XCTAssertEqual(moved.midY, point.y + crop.height / 10, accuracy: 1e-7)
    }

    func testRealStockRender() async throws {
        let frame = try await fixture()
        XCTAssertEqual(frame.stocks.count, 46)
        var results: Set<Data> = []
        for i in frame.stocks.indices {
            let edit = Edit(index: i)
            let decision = try await Darkroom.shared.resolve(frame, edit)
            XCTAssertEqual(decision.delta.count, frame.stocks[i].id == "natural" ? 0 : 4, frame.stocks[i].id)
            let image = try await Darkroom.shared.develop(frame, edit)
            XCTAssertEqual(image.bitsPerComponent, 16)
            XCTAssertLessThanOrEqual(max(image.width, image.height), 1440)
            results.insert(try XCTUnwrap(image.dataProvider?.data) as Data)
        }
        XCTAssertEqual(results.count, frame.stocks.count)
    }

    func testUnderReviewStocks() async throws {
        let frame = try await fixture()
        let review = frame.stocks.filter(\.isUnderReview)
        XCTAssertEqual(review.count, 26)
        XCTAssertEqual(frame.stocks.filter { !$0.isUnderReview && !$0.isBW }.count, 14)
        XCTAssertEqual(frame.stocks.filter(\.isBW).count, 6)
        let subgroups = Stock.underReviewSubgroups(in: frame.stocks)
        XCTAssertEqual(subgroups.map(\.0), [.colorNegative, .cinema, .reversal])
        XCTAssertEqual(subgroups.map(\.1.count), [12, 7, 7])
        XCTAssertEqual(Set(subgroups.flatMap(\.1)).count, 26)
        let tungsten = Set(["vision3_200t", "vision3_500t", "eterna500", "eterna_vivid500", "exr_100t", "eastman_5247"])
        let reviewSlides = Set(["velvia50", "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"])
        for stock in review {
            XCTAssertEqual(stock.usesLabTiming, tungsten.contains(stock.id), stock.id)
            XCTAssertEqual(stock.hasOneLightEnlarger, tungsten.contains(stock.id), stock.id)
            if reviewSlides.contains(stock.id) {
                XCTAssertTrue(stock.slide)
                XCTAssertFalse(stock.paper)
            } else {
                XCTAssertTrue(stock.paper, stock.id)
                XCTAssertNotNil(stock.defaultPaper, stock.id)
            }
        }
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)
        for id in ["gold200", "superia400", "vision3_500t", "velvia50", "eastman_5247",
                   "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"] {
            let idx = try XCTUnwrap(frame.stocks.firstIndex { $0.id == id })
            let stock = frame.stocks[idx]
            var edit = Edit(index: idx, assisted: true)
            edit.manual = [.exposure: 0.15, .warmth: 0.04]
            if stock.paper { edit.paper = stock.defaultPaper == "endura" ? "kodak_2383" : "endura" }
            let decision = try await cpu.resolve(frame, edit)
            let recipe = Recipe(frame, edit: edit, decision: decision)
            let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
            let replayed = try decoded.replay(on: frame)
            XCTAssertEqual(replayed.index, idx)
            XCTAssertEqual(replayed.paper, edit.paper)
            let imgCpu = try await cpu.develop(frame, replayed)
            let imgGpu = try await gpu.develop(frame, replayed)
            XCTAssertLessThan(meanAbsDiff(imgCpu, imgGpu), 3.0, id)
        }
    }

    func testRAWChromaCleanupAcrossProfilesAndRecipes() throws {
        let frame = try x2dFrame()
        let session = Session(frame, savedData: nil)
        XCTAssertEqual(session.baseline.edit.rawNoiseMode, 2)
        let encoder = JSONEncoder()
        var older = frame
        older.initialRawNoiseVersion = nil
        let reopened = try JSONDecoder().decode(Frame.self, from: encoder.encode(older))
        XCTAssertEqual(Session(reopened, savedData: nil).edit.rawNoiseMode, 1)
        XCTAssertEqual(Edit.fresh(for: reopened).rawNoiseMode, 2)
        var priorEdit = Edit.fresh(for: frame)
        priorEdit.rawNoiseVersion = nil
        let savedSession = Session(frame, savedData: try encoder.encode(priorEdit))
        XCTAssertEqual(savedSession.edit.rawNoiseMode, 1)
        XCTAssertEqual(savedSession.baseline.edit.rawNoiseMode, 1)
        for index in frame.stocks.indices {
            var fresh = Edit.fresh(for: frame)
            fresh.selectStock(index)
            fresh.finish.grain = 0
            let stock = frame.stocks[index]
            let versions = fresh.versions
            var edits = [fresh]
            for version in versions.releases + versions.experiments {
                var variant = fresh
                variant.selectVersion(version)
                edits.append(variant)
            }
            for edit in edits {
                XCTAssertEqual(MeterKey(frame, edit).rawNoiseMode, 2, stock.id)
                let recipe = Recipe(frame, edit: edit, decision: Decision())
                XCTAssertEqual(recipe.settings.raw_chroma_clean, true, stock.id)
                let decoded = try JSONDecoder().decode(Recipe.self, from: encoder.encode(recipe))
                XCTAssertEqual(recipe.settings.raw_noise_version, 2, stock.id)
                XCTAssertEqual(try decoded.replay(on: frame).rawNoiseMode, 2, stock.id)

                var chroma = edit
                chroma.rawNoiseVersion = nil
                let v1 = Recipe(frame, edit: chroma, decision: Decision())
                XCTAssertNil(v1.settings.raw_noise_version)
                XCTAssertEqual(v1.renderer_sha256, recipe.renderer_sha256)
                XCTAssertEqual(v1.stock_revision, recipe.stock_revision)
                XCTAssertEqual(try v1.replay(on: frame).rawNoiseMode, 1, stock.id)
                XCTAssertNotEqual(MeterKey(frame, chroma), MeterKey(frame, edit))
                XCTAssertNotEqual(PrintKey(frame, chroma, .proof), PrintKey(frame, edit, .proof))

                // Many older iPad slides carry an inactive bayerChromaClean = true.
                var prior = chroma
                prior.rawChromaClean = nil
                let saved = try JSONDecoder().decode(Edit.self, from: encoder.encode(prior))
                XCTAssertEqual(saved.useRawChromaClean, saved.useBayerChromaClean, stock.id)
                let old = Recipe(frame, edit: saved, decision: Decision())
                XCTAssertNil(old.settings.raw_chroma_clean)
                XCTAssertNil(old.settings.raw_noise_version)
                XCTAssertEqual(old.stock_revision, recipe.stock_revision)
                XCTAssertEqual(old.renderer_sha256, recipe.renderer_sha256)
                XCTAssertEqual(try old.replay(on: frame).useRawChromaClean, saved.useBayerChromaClean, stock.id)
                if !saved.useBayerChromaClean {
                    XCTAssertNotEqual(MeterKey(frame, saved), MeterKey(frame, edit))
                    XCTAssertNotEqual(PrintKey(frame, saved, .proof), PrintKey(frame, edit, .proof))
                }
            }
        }
        let sdr = Frame(id: "sdr", name: "SDR", file: "source.jpg", width: 120, height: 90, anchor: 0, example: false)
        let photo = Edit.fresh(for: sdr)
        XCTAssertEqual(MeterKey(sdr, photo).rawNoiseMode, 0)
        XCTAssertNil(Recipe(sdr, edit: photo, decision: Decision()).settings.raw_noise_version)
        XCTAssertNil(Recipe(sdr, edit: photo, decision: Decision()).settings.raw_chroma_clean)
    }

    func testRAWExposureDefaultsAndReplay() throws {
        for model in ["sm-s928b", "sm-s928n", "sm-s928u", "sm-s928u1", "sm-s928w", "sm-s9280", "sm-s928q"] {
            XCTAssertEqual(Catalog.shared.cameraProfiles["dng/samsung/\(model)"], 1.75, "Missing S24 Ultra profile \(model)")
        }
        let raw = Frame(id: "raw", name: "Raw", file: "source.3fr", width: 120, height: 90,
                        anchor: 0.75, example: false, cameraEV: 0.75)
        let session = Session(raw, savedData: nil)
        let initial = session.edit
        XCTAssertEqual(initial.autoExposure, false)
        XCTAssertEqual(initial.rawExposure, .camera)
        XCTAssertEqual(initial.inputAnchor(raw), 0.75)
        var unknown = raw
        unknown.cameraEV = nil
        XCTAssertEqual(initial.inputAnchor(unknown), 0)
        XCTAssertFalse(initial.assisted)
        session.useStock(1, individual: false)
        XCTAssertFalse(session.edit.assisted)
        session.useStock(0, individual: false)
        XCTAssertFalse(session.edit.assisted)
        session.update { $0.manual[.exposure] = 0.25 }
        let manual = session.edit
        let metering = session.meterKey
        session.update { $0.autoExposure = true }
        XCTAssertNotEqual(metering, session.meterKey)
        XCTAssertNil(session.edit.inputAnchor(raw))
        XCTAssertFalse(session.edit.assisted)
        XCTAssertEqual(session.edit.offset(.exposure), 0.25)
        XCTAssertNotEqual(PrintKey(raw, manual, .proof), PrintKey(raw, session.edit, .proof))
        session.undo()
        XCTAssertEqual(session.edit, manual)
        session.redo()
        let automatic = session.edit
        let encoder = JSONEncoder()
        XCTAssertEqual(Session(raw, savedData: try encoder.encode(automatic)).edit, automatic)
        XCTAssertEqual(Session(raw, savedData: try encoder.encode(manual)).edit, manual)

        let camera = Recipe(raw, edit: initial, decision: Decision())
        XCTAssertEqual(camera.settings.auto_exposure, false)
        XCTAssertEqual(camera.settings.raw_exposure, .camera)
        XCTAssertEqual(camera.anchor_ev, 0.75)
        XCTAssertEqual(try camera.replay(on: raw).inputAnchor(raw), 0.75)
        XCTAssertThrowsError(try Recipe(raw, edit: initial, decision: Decision(), anchor: 1).replay(on: raw))
        let precise = Recipe(raw, edit: manual, decision: Decision(), anchor: 0.75000001)
        let replay = try JSONDecoder().decode(Recipe.self, from: encoder.encode(precise)).replay(on: raw)
        session.update(replay: true) { $0 = replay }
        session.update { $0.manual[.warmth] = 0.1 }
        XCTAssertEqual(session.edit.inputAnchor(raw), precise.anchor_ev)
        let cameraEdit = session.edit
        let cameraMeter = session.meterKey
        session.update { $0.rawExposure = .linear }
        XCTAssertNil(session.edit.frozen)
        XCTAssertNil(session.edit.replayAnchor)
        XCTAssertEqual(session.edit.inputAnchor(raw), 0)
        XCTAssertEqual(session.baseline.edit.inputAnchor(raw), 0)
        XCTAssertEqual(session.current, 0.25)
        XCTAssertNotEqual(cameraMeter, session.meterKey)
        XCTAssertNotEqual(PrintKey(raw, cameraEdit, .proof), PrintKey(raw, session.edit, .proof))
        let linear = Recipe(raw, edit: session.edit, decision: Decision())
        XCTAssertEqual(linear.settings.raw_exposure, .linear)
        XCTAssertEqual(linear.anchor_ev, 0)
        XCTAssertEqual(try linear.replay(on: raw).inputAnchor(raw), 0)
        XCTAssertThrowsError(try Recipe(raw, edit: session.edit, decision: Decision(), anchor: 0.75).replay(on: raw))
        session.undo()
        XCTAssertEqual(session.edit, cameraEdit)
        session.redo()
        XCTAssertEqual(session.edit.rawExposure, .linear)
        session.update { $0.autoExposure = true }
        XCTAssertNil(session.edit.inputAnchor(raw))
        let metered = Recipe(raw, edit: session.edit, decision: Decision(), anchor: 1.5)
        XCTAssertEqual(metered.settings.raw_exposure, .linear)
        let autoReplay = try metered.replay(on: raw)
        session.update(replay: true) { $0 = autoReplay }
        XCTAssertEqual(session.edit.inputAnchor(raw), 1.5)
        session.update { $0.autoExposure = false }
        XCTAssertEqual(session.edit.inputAnchor(raw), 0)
        session.undo()
        XCTAssertEqual(session.edit, autoReplay)
        let autoCamera = Recipe(raw, edit: automatic, decision: Decision(), anchor: 1.5)
        XCTAssertEqual(try autoCamera.replay(on: raw).inputAnchor(raw), 1.5)

        let sdr = Frame(id: "sdr", name: "SDR", file: "source.jpg", width: 120, height: 90, anchor: 0, example: false)
        XCTAssertTrue(Session(sdr, savedData: nil).edit.assisted)
        XCTAssertEqual(automatic.inputAnchor(sdr), 0)
    }

    func testResetOnlyRAWExposure() throws {
        let raw = Frame(id: "raw", name: "RAW", file: "source.3fr", width: 120, height: 90,
                        anchor: 2, example: false, cameraEV: 2)
        let session = Session(raw, savedData: nil)
        session.resetRAWExposure()
        XCTAssertEqual(session.current, 0)
        XCTAssertFalse(session.canUndo)
        session.useStock(1, individual: true)
        session.update {
            $0.finish.grain = 0.3
            $0.crop = [0,0.1,1,0.8]
            $0.manual = [.warmth: 0.1, .exposure: 0.5]
            $0.rawExposure = .linear
            $0.autoExposure = true
        }
        session.update(replay: true) {
            $0.frozen = Decision()
            $0.replayAnchor = 4
        }
        let before = session.edit
        var expected = before
        expected.autoExposure = false
        expected.rawExposure = .camera
        expected.manual[.exposure] = 0
        expected.replayAnchor = nil
        expected.frozen = nil
        session.resetRAWExposure()
        XCTAssertEqual(session.edit, expected)
        XCTAssertEqual(session.edit.inputAnchor(raw), 2)
        session.resetRAWExposure()
        session.undo()
        XCTAssertEqual(session.edit, before)
        session.redo()
        XCTAssertEqual(session.edit, expected)
        session.update { $0.manual[.exposure] = 0.000001 }
        session.preview(0)
        session.apply()
        XCTAssertEqual(session.current, 0)
    }

    func testRAWLibraryExposureMigration() throws {
        let frame = Frame(id: "old", name: "Old RAW", file: "source.3fr", width: 120, height: 90,
                          anchor: 1.5, example: false, defaultAutoExposure: nil, cameraEV: 0.75)
        let encoder = JSONEncoder()
        let prior = try JSONDecoder().decode(Frame.self, from: encoder.encode(frame))
        let unedited = Session(prior, savedData: nil)
        XCTAssertEqual(unedited.edit.inputAnchor(prior), 0.75)
        XCTAssertEqual(unedited.edit.autoExposure, false)
        XCTAssertFalse(unedited.edit.assisted)
        var old = Edit(crop: [0.1,0.2,0.6,0.5], autoExposure: nil, rawExposure: nil,
                       replayAnchor: 1.5, frozen: Decision(), individualStock: true)
        old.finish.grain = 0
        old.finish.gate_mm = 69
        old.manual = [.exposure: 0, .warmth: -0.1]
        func restore(_ edit: Edit) throws -> Session {
            Session(prior, savedData: try encoder.encode(edit))
        }
        let migrated = try restore(old)
        var expected = old
        expected.rawExposure = .camera
        expected.autoExposure = false
        expected.assisted = false
        expected.frozen = nil
        expected.replayAnchor = nil
        XCTAssertEqual(migrated.edit, expected)
        XCTAssertEqual(migrated.edit.inputAnchor(prior), 0.75)
        XCTAssertFalse(migrated.canUndo)
        migrated.update { $0.rawExposure = .linear }
        XCTAssertEqual(try restore(migrated.edit).edit, migrated.edit)
        for explicit in [true, false] {
            var chosen = old
            chosen.autoExposure = explicit
            let retained = try restore(chosen).edit
            XCTAssertEqual(retained.autoExposure, explicit)
            XCTAssertEqual(retained.inputAnchor(prior), explicit ? 1.5 : 0.75)
            XCTAssertTrue(retained.assisted)
            XCTAssertNil(retained.frozen)
            XCTAssertNil(retained.replayAnchor)
        }
        var directed = old
        directed.intent = .portrait
        XCTAssertTrue(try restore(directed).edit.assisted)
        directed = old
        directed.pins = [.exposure]
        XCTAssertTrue(try restore(directed).edit.assisted)
        directed = old
        directed.subject = [0.2,0.2,0.3,0.3]
        XCTAssertTrue(try restore(directed).edit.assisted)
        old.index = try XCTUnwrap(frame.stocks.firstIndex(where: { $0.slide }))
        let slide = try restore(old)
        XCTAssertTrue(slide.edit.assisted)
        XCTAssertEqual(slide.edit.index, old.index)
        slide.useStock(0, individual: false)
        XCTAssertFalse(slide.edit.assisted)
        old.otherFamilyAssist = true
        let explicit = try restore(old)
        explicit.useStock(0, individual: false)
        XCTAssertTrue(explicit.edit.assisted)
    }

    func testLegacyRAWExposureRecipe() throws {
        let prior = Frame(id: "old", name: "Old RAW", file: "source.3fr", width: 120, height: 90,
                          anchor: 1.5, example: false, defaultAutoExposure: nil, cameraEV: 0.75)
        let restored = Session(prior, savedData: nil)
        let initial = restored.edit
        let encoder = JSONEncoder()
        var auto = initial
        auto.autoExposure = true
        let metered = Recipe(prior, edit: auto, decision: Decision(), anchor: 1.50000001)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(metered)) as? [String: Any])
        var settings = try XCTUnwrap(json["settings"] as? [String: Any])
        settings["auto_exposure"] = nil
        settings["raw_exposure"] = nil
        json["settings"] = settings
        let legacy = try JSONDecoder().decode(Recipe.self, from: JSONSerialization.data(withJSONObject: json))
        let replay = try legacy.replay(on: prior)
        XCTAssertEqual(replay.autoExposure, true)
        XCTAssertEqual(replay.rawExposure, .linear)
        XCTAssertEqual(replay.inputAnchor(prior), metered.anchor_ev)
        XCTAssertEqual(Session(prior, savedData: try encoder.encode(replay)).edit, replay)
        XCTAssertThrowsError(try Recipe(prior, edit: auto, decision: Decision(), anchor: 1.6).replay(on: prior))
        restored.update(replay: true) { $0 = replay }
        restored.update { $0.manual[.exposure] = 0.4 }
        XCTAssertEqual(restored.edit.inputAnchor(prior), metered.anchor_ev)
        restored.update { $0.autoExposure = false }
        XCTAssertNil(restored.edit.frozen)
        XCTAssertEqual(restored.edit.inputAnchor(prior), 0)
        restored.undo()
        XCTAssertEqual(restored.edit.inputAnchor(prior), metered.anchor_ev)
        PhotoLibrary().reset(restored)
        XCTAssertEqual(restored.edit, initial)

        settings["auto_exposure"] = false
        json["settings"] = settings
        json["anchor_ev"] = 0
        let unmetered = try JSONDecoder().decode(Recipe.self, from: JSONSerialization.data(withJSONObject: json))
        let linear = try unmetered.replay(on: prior)
        XCTAssertEqual(linear.autoExposure, false)
        XCTAssertEqual(linear.rawExposure, .linear)
        XCTAssertEqual(linear.inputAnchor(prior), 0)
        XCTAssertEqual(Session(prior, savedData: try encoder.encode(linear)).edit, linear)
    }

    func testReferenceRAW() async throws {
        guard let folder = Bundle(for: Self.self).url(forResource: "Reference", withExtension: nil)
        else { throw XCTSkip("Run verify.py --raw to include a local reference.") }
        let source = try Data(contentsOf: folder.appendingPathComponent("reference.film.json"))
        let recipe = try JSONDecoder().decode(Recipe.self, from: source)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(files.filter { Catalog.shared.raw.contains($0.pathExtension.lowercased()) }
            .first { try Raster.digest($0) == recipe.source_sha256 })
        let room = Darkroom.shared
        let frame = try await room.importPhoto(file)
        defer { if !frame.example && Session.testing { try? FileManager.default.removeItem(at: frame.folder) } }
        XCTAssertEqual(frame.cameraExposureEV, CameraExposure.baseline(frame.url))
        XCTAssertEqual(frame.anchor, frame.cameraExposureEV)
        XCTAssertTrue(frame.raw)
        let cameraEdit = Edit.fresh(for: frame)
        XCTAssertEqual(cameraEdit.rawNoiseMode, 2)
        let proof = try await room.develop(frame, cameraEdit)
        XCTAssertEqual(max(proof.width, proof.height), min(1440, max(frame.width, frame.height)))
        XCTAssertTrue(try Frame.load().contains {
            $0.id == frame.id && $0.width == frame.width && $0.height == frame.height &&
            $0.cameraExposureEV == frame.cameraExposureEV
        })
        let saved = try await room.readRecipe(folder.appendingPathComponent("reference.film.json"), for: frame)
        XCTAssertEqual(saved.inputAnchor(frame), recipe.anchor_ev)
        let autoURL = folder.appendingPathComponent("auto.film.json")
        if FileManager.default.fileExists(atPath: autoURL.path) {
            let automatic = try await room.readRecipe(autoURL, for: frame)
            XCTAssertEqual(automatic.autoExposure, true)
            XCTAssertFalse(automatic.assisted)
            var fresh = Edit(assisted: false)
            fresh.autoExposure = true
            fresh.highlightRecovery = automatic.highlightRecovery
            fresh.asymmetricDir = automatic.asymmetricDir
            fresh.twoPopGrain = automatic.twoPopGrain
            fresh.bayerChromaClean = automatic.bayerChromaClean
            fresh.rawChromaClean = automatic.rawChromaClean
            fresh.rawNoiseVersion = automatic.rawNoiseVersion
            fresh.rawBradford = automatic.rawBradford
            let (anchor, _) = try await room.workingMeta(frame, fresh)
            XCTAssertEqual(anchor, try XCTUnwrap(automatic.inputAnchor(frame)), accuracy: 1e-7)
            let metered = try await room.develop(frame, fresh)
            let replay = try await room.develop(frame, automatic)
            XCTAssertLessThan(meanAbsDiff(metered, replay), 3)
            if abs(anchor - frame.cameraExposureEV) > 0.01 { XCTAssertGreaterThan(meanAbsDiff(metered, proof), 1) }
            await room.discard()
            let reopened = try await room.develop(frame, cameraEdit)
            XCTAssertLessThan(meanAbsDiff(reopened, proof), 1)
        }
        let metadata = folder.appendingPathComponent("framing.json")
        if FileManager.default.fileExists(atPath: metadata.path) {
            let mac = try JSONDecoder().decode([Int].self, from: Data(contentsOf: metadata))
            let (_, camera) = try await room.cropProof(frame, saved)
            XCTAssertEqual(camera, Framing.camera(mac))
            let session = Session(frame)
            XCTAssertEqual(session.edit.crop, Framing.cameraCrop(mac))
            XCTAssertFalse(session.canUndo)
            let duplicate = try await room.importPhoto(file)
            XCTAssertEqual(duplicate.initialCrop, frame.initialCrop)
            session.update { $0.crop = nil }
            let reset = try JSONEncoder().encode(session.edit)
            XCTAssertNil(Session(duplicate, savedData: reset).edit.crop)
            if camera != nil {
                session.undo()
                XCTAssertEqual(session.edit.crop, frame.initialCrop)
            }
            var manual = Edit(crop: [0.1,0.2,0.3,0.4])
            manual.manual[.exposure] = 0.75
            let previous = try JSONEncoder().encode(manual)
            XCTAssertEqual(Session(duplicate, savedData: previous).edit, manual)
            XCTAssertNil(saved.crop, "A full-frame recipe overrides camera framing")
        }
        var fresh = saved
        fresh.frozen = nil
        let d = try await room.resolve(frame, fresh)
        XCTAssertEqual(d.reason, recipe.evidence.decision.reason)
        for c in Control.allCases {
            XCTAssertEqual(d.delta[c.id] ?? 0, recipe.suggested[c.id] ?? 0, accuracy: 0.003)
        }
        let urls = try await room.export(frame, saved, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
        let exported = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: urls[1]))
        XCTAssertEqual(exported.settings.raw_exposure, saved.rawExposure)
        XCTAssertEqual(exported.anchor_ev, recipe.anchor_ev)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 16)
        XCTAssertEqual(image.width, frame.width)
        XCTAssertEqual(image.height, frame.height)
        let data = try XCTUnwrap(image.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(data))
        let samples = try JSONDecoder().decode([[Int]].self, from: Data(contentsOf: folder.appendingPathComponent("samples.json")))
        for sample in samples {
            let offset = image.bytesPerRow * sample[1] + image.bitsPerPixel / 8 * sample[0]
            for c in 0..<3 {
                let p = offset + c*2
                let lo = Int(pixels[p]), hi = Int(pixels[p+1])
                let value = image.bitmapInfo.contains(.byteOrder16Little) ? lo+256*hi : hi+256*lo
                XCTAssertEqual(value, sample[c+2], accuracy: 32)
            }
        }
        let croppedURL = folder.appendingPathComponent("cropped.film.json")
        if FileManager.default.fileExists(atPath: croppedURL.path) {
            let cropped = try await room.readRecipe(croppedURL, for: frame)
            let files = try await room.export(frame, cropped, format: .tiff, sidecar: false)
            defer { try? FileManager.default.removeItem(at: files[0].deletingLastPathComponent()) }
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(files[0] as CFURL, nil))
            let print = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(print.width, (frame.width + 1) / 2)
            XCTAssertEqual(print.height, (frame.height + 1) / 2)
            let bytes = try XCTUnwrap(print.dataProvider?.data)
            let base = try XCTUnwrap(CFDataGetBytePtr(bytes))
            let x = (frame.width + 2) / 4, y = (frame.height + 4) / 8
            for row in stride(from: 0, to: print.height, by: 127) {
                let expected = pixels + (row + y) * image.bytesPerRow + x * image.bitsPerPixel / 8
                XCTAssertEqual(memcmp(base + row * print.bytesPerRow, expected, print.width * print.bitsPerPixel / 8), 0)
            }
        }
        let attachment = XCTAttachment(data: try Data(contentsOf: urls[1]), uniformTypeIdentifier: "public.json")
        attachment.name = "Replay"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCrop() async throws {
        let metadata = [3000,4000,12,24,6,0,24,12,4000,3000,424,612,2000,1500]
        let camera = try XCTUnwrap(Framing.camera(metadata))
        XCTAssertEqual(camera.minX, 0.3, accuracy: 1e-8)
        XCTAssertEqual(camera.minY, 0.1, accuracy: 1e-8)
        XCTAssertEqual(camera.width, 0.5, accuracy: 1e-8)
        XCTAssertNil(Framing.camera(Array(repeating: 0, count: 14)))
        let frame = try await fixture()
        let session = Session(frame)
        let key = session.meterKey
        session.update { $0.crop = [0.25,0,0.5,0.5] }
        XCTAssertEqual(session.meterKey, key)
        let room = Darkroom.shared
        let proof = try await room.develop(frame, session.edit)
        let full = try await room.develop(frame, Edit())
        XCTAssertEqual(proof.width, (full.width+1)/2)
        XCTAssertEqual(proof.height, (full.height+1)/2)
        let urls = try await room.export(frame, session.edit, format: .png, sidecar: true)
        defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(image.width, (frame.width+1)/2)
        XCTAssertEqual(image.height, (frame.height+1)/2)
        let replay = try await room.readRecipe(urls[1], for: frame)
        XCTAssertEqual(replay.crop, session.edit.crop)
        session.undo()
        XCTAssertNil(session.edit.crop)
        session.redo()
        XCTAssertEqual(session.edit.crop, replay.crop)
    }

    func testFilesRoundTrip() async throws {
        let room = Darkroom.shared
        let frame = try await fixture()
        var edit = Edit(intent: .portrait, subject: [0.2,0.3,0.35,0.3], filter: true, index: 1)
        edit.manual[.exposure] = 0.3
        edit.pins.insert(.exposure)
        let decision = try await room.resolve(frame, edit)
        XCTAssertEqual(decision.source, "user")
        XCTAssertEqual(decision.delta["film_ev"], 0)
        var off = edit
        off.filter = false
        let same = try await room.resolve(frame, off)
        XCTAssertEqual(same, decision)
        for type in Format.allCases {
            edit.slideView = type == .png ? "lightbox" : nil
            let urls = try await room.export(frame, edit, format: type, sidecar: true)
            defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
            XCTAssertEqual(image.width, frame.width)
            XCTAssertEqual(image.height, frame.height)
            XCTAssertEqual(image.bitsPerComponent, type == .jpeg ? 8 : 16)
            let replay = try await room.readRecipe(urls[1], for: frame)
            XCTAssertEqual(replay.effectiveSlideView, edit.effectiveSlideView)
            XCTAssertEqual(replay.frozen, decision)
            XCTAssertTrue(replay.filter)
            XCTAssertEqual(replay.pins, edit.pins)
            XCTAssertEqual(replay.offset(.exposure), 0.3)
            if type == .png {
                let copy = try await room.importPhoto(urls[0])
                defer { if !copy.example && Session.testing { try? FileManager.default.removeItem(at: copy.folder) } }
                XCTAssertNotEqual(copy.id, frame.id)
                XCTAssertEqual(copy.width, image.width)
                XCTAssertTrue(try Frame.load().contains { $0.id == copy.id })
                do {
                    _ = try await room.readRecipe(urls[1], for: copy)
                    XCTFail("Allowed replay against another original")
                } catch is Failure {}
            }
        }
    }

    func testPreviewAndHistory() async throws {
        let s = Session(try await fixture())
        s.preview(0.5)
        XCTAssertEqual(s.live.offset(.exposure), 0.5)
        XCTAssertEqual(s.current, 0)
        s.preview(nil)
        XCTAssertFalse(s.canUndo)
        s.preview(0.5)
        s.preview(-0.5)
        s.apply()
        XCTAssertEqual(s.current, -0.5)
        s.undo()
        XCTAssertFalse(s.canUndo)
        s.redo()
        s.activate(.paper)
        s.nudge(0.24)
        let total = s.edit.total(.exposure, s.stock)
        s.pin(.exposure)
        s.update { $0.index = 1 }
        XCTAssertEqual(s.axis, .exposure)
        XCTAssertEqual(s.current, total, accuracy: 0.00001)
        XCTAssertFalse(s.stock.controls.contains(.paper))
        s.update { $0.assisted = false }
        XCTAssertEqual(s.edit.total(.exposure, s.stock), total, accuracy: 0.00001)
        s.update { $0.index = 0 }
        XCTAssertEqual(s.edit.offset(.paper), 0.24)
    }

    func testEdges() {
        for control in Control.allCases {
            for base in [-control.limit - 0.08, -control.limit, -0.03, 0, control.limit - 0.01, control.limit] {
                let choices = control.stops(centeredAt: control.center(around: base), value: base)
                XCTAssertLessThanOrEqual(choices[0], base + 1e-7)
                XCTAssertGreaterThanOrEqual(choices[4], base - 1e-7)
                if abs(base) > control.limit { XCTAssertTrue(choices.contains(base)) }
                XCTAssertEqual(Set(choices).count, 5)
                XCTAssertGreaterThanOrEqual(choices[0], min(base, -control.limit) - 1e-7)
                XCTAssertLessThanOrEqual(choices[4], max(base, control.limit) + 1e-7)
            }
        }
        for size in [CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210),
                     CGSize(width: 375, height: 810), CGSize(width: 1376, height: 1032)] {
            let layout = Layout(size: size)
            XCTAssertGreaterThanOrEqual(layout.tileWidth, 44)
            for aspect in [0.8, 1.85, 3.4] {
                let port = Viewport(size: size, aspect: aspect)
                for point in [CGPoint.zero, CGPoint(x: 1, y: 1)] {
                    let crop = port.crop(point: point, tileAspect: layout.tileAspect)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(crop))
                    XCTAssertEqual(crop.width * aspect / crop.height, layout.tileAspect, accuracy: 0.00001)
                }
            }
        }
    }

    func testLinkedInspection() {
        let wide = Viewport(size: CGSize(width: 1160, height: 550), aspect: 0.8)
        let upright = Viewport(size: CGSize(width: 786, height: 810), aspect: 1.85)
        XCTAssertEqual(wide.detailSpace, .trailing)
        XCTAssertEqual(upright.detailSpace, .below)
        XCTAssertEqual(Viewport(size: wide.size, aspect: 1.85).detailSpace, .none)
        // Detail view stays hidden unless explicitly enabled, matching Mac.
        XCTAssertEqual(wide.split(nil), .none)
        XCTAssertEqual(upright.split(nil), .none)
        XCTAssertEqual(wide.split(false), .none)
        XCTAssertEqual(wide.split(true), .trailing)
        XCTAssertEqual(upright.split(true), .below)
        for pixels: CGFloat in [640, 1700] {
            var zoom = Zoom()
            zoom.actual(.zero, port: upright, pixels: pixels, scale: 2)
            let rect = upright.area(zoom.factor, offset: zoom.offset)
            XCTAssertEqual(rect.width * 2, pixels, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(rect.minX, 0)
        }
    }

    func testRollRelinkPromoteAndStockSelection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frames = (0..<4).map { i in
            Frame(id: "r\(i)", name: "Frame \(i)", file: "file", width: 12, height: 8, anchor: 0, example: false)
        }
        let library = PhotoLibrary(file: folder.appendingPathComponent("index.json"))
        try library.load(frames)
        let s = library.sessions
        // Create roll with explicit starting stock: fresh frame inherits, existing single keeps its stock.
        let chosenID = Catalog.shared.stocks[1].id
        library.group([s[0], s[1], s[2]], name: "Trip", stockID: chosenID, fresh: ["r0", "r1"])
        let roll = try XCTUnwrap(library.sheet)
        XCTAssertEqual(roll.stockIndex, 1)
        XCTAssertEqual(s[0].edit.index, 1)
        XCTAssertTrue(s[0].edit.lightbox)
        XCTAssertFalse(s[0].edit.assisted)
        XCTAssertEqual(s[1].edit.index, 1)
        XCTAssertTrue(roll.follows(s[0]) && roll.follows(s[1]))
        XCTAssertEqual(s[2].edit.index, 0)
        XCTAssertFalse(roll.follows(s[2]))

        // Experiment on r0 and promote its stock to roll default; r0 is relinked, r1 follows, r2 stays independent.
        s[0].update { $0.manual[.exposure] = 0.75 }
        s[0].useStock(2, individual: true)
        library.makeRollDefault(2, for: roll, including: s[0])
        let updated = try XCTUnwrap(library.sheet)
        XCTAssertEqual(updated.stockIndex, 2)
        XCTAssertEqual(s[0].edit.index, 2)
        XCTAssertTrue(updated.follows(s[0]))
        XCTAssertEqual(s[0].edit.offset(.exposure), 0.75)
        XCTAssertEqual(s[1].edit.index, 2)
        XCTAssertTrue(updated.follows(s[1]))
        XCTAssertEqual(s[2].edit.index, 0)
        XCTAssertFalse(updated.follows(s[2]))

        // Relink the remaining diverged frame back to the roll default.
        library.relink([s[2]], to: updated)
        XCTAssertEqual(s[2].edit.index, 2)
        XCTAssertTrue(updated.follows(s[2]))

        // Rename trims whitespace and ignores blank strings.
        library.rename(updated, to: "  Kyoto  ")
        XCTAssertEqual(library.sheet?.name, "Kyoto")
        library.rename(try XCTUnwrap(library.sheet), to: "   ")
        XCTAssertEqual(library.sheet?.name, "Kyoto")
    }

    func testCineStill800T() async throws {
        let frame = try await fixture()
        let ids = frame.stocks.map(\.id)
        XCTAssertEqual(Array(ids.prefix(7)), ["negative", "ektachrome100", "provia100f", "velvia100", "kodachrome64", "original", "neutral"])
        let index = try XCTUnwrap(ids.firstIndex(of: "cinestill800t"))
        let stock = frame.stocks[index]
        XCTAssertTrue(stock.paper)
        XCTAssertFalse(stock.slide)
        XCTAssertEqual(stock.controls, Control.allCases)
        let room = Darkroom(backend: .cpu)
        var edit = Edit(index: index, assisted: true)
        edit.manual = [.exposure: 0.2, .paper: -0.15, .warmth: 0.35, .tint: -0.02]
        let decision = try await room.resolve(frame, edit)
        let recipe = Recipe(frame, edit: edit, decision: decision)
        XCTAssertEqual(recipe.settings.material, "negative")
        XCTAssertEqual(recipe.settings.negative_stock, "cinestill800t")
        XCTAssertEqual(recipe.stock_revision, "cinestill800t-v7")
        XCTAssertEqual(recipe.settings.highlight_recovery, true)
        XCTAssertEqual(recipe.settings.asymmetric_dir, true)
        XCTAssertEqual(recipe.settings.two_pop_grain, true)
        XCTAssertEqual(recipe.settings.bayer_chroma_clean, true)
        // CineStill 800T version picker exposes v7 (default) and v5 (Standard)
        XCTAssertEqual(edit.versions.releases.map(\.id), ["v7", "v5"])
        XCTAssertEqual(edit.versions.current?.id, "v7")
        XCTAssertNil(edit.versions.badge)
        var v5Edit = edit
        v5Edit.selectVersion(edit.versions.releases[1])
        XCTAssertEqual(v5Edit.versions.current?.id, "v5")
        XCTAssertEqual(v5Edit.versions.badge, "v5")
        let v5Recipe = Recipe(frame, edit: v5Edit, decision: decision)
        XCTAssertEqual(v5Recipe.stock_revision, "cinestill800t-v5")
        XCTAssertNil(v5Recipe.settings.highlight_recovery)
        XCTAssertNil(v5Recipe.settings.asymmetric_dir)
        let v5Restored = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(v5Recipe)).replay(on: frame)
        XCTAssertEqual(v5Restored.highlightRecovery, false)
        XCTAssertEqual(v5Restored.asymmetricDir, false)
        XCTAssertEqual(v5Restored.revision(stock), "cinestill800t-v5")
        // Legacy saved CineStill 800T edits without fidelity keys stay on v5 without silent change
        var legacyV5Edit = Edit(index: index, assisted: true)
        legacyV5Edit.highlightRecovery = nil
        legacyV5Edit.asymmetricDir = nil
        legacyV5Edit.twoPopGrain = nil
        legacyV5Edit.bayerChromaClean = nil
        let restoredLegacyV5 = await MainActor.run { Session(frame, savedData: try? JSONEncoder().encode(legacyV5Edit)).edit }
        XCTAssertNil(restoredLegacyV5.highlightRecovery)
        XCTAssertFalse(restoredLegacyV5.useHighlightRecovery)
        XCTAssertFalse(restoredLegacyV5.useAnyFidelity)
        XCTAssertEqual(restoredLegacyV5.versions.current?.id, "v5")
        XCTAssertEqual(Finish().grain, 1.0)
        XCTAssertEqual(Finish().halation, 1.0)
        // Legacy saved edits without finishScale preserve Portra 0.7 and rescale CineStill 0.7 -> 1.0.
        var legacyPortra = Edit(index: 0, assisted: true)
        legacyPortra.finish = Finish(grain: 0.7, halation: 0.7, diffusion: 1.0)
        legacyPortra.finishScale = nil
        let restoredPortra = await MainActor.run { Session(frame, savedData: try? JSONEncoder().encode(legacyPortra)).edit }
        XCTAssertEqual(restoredPortra.finish.grain, 0.7)
        XCTAssertEqual(restoredPortra.finish.halation, 0.7)
        XCTAssertEqual(restoredPortra.finishScale, 1)
        var legacyCS = Edit(index: index, assisted: true)
        legacyCS.finish = Finish(grain: 0.7, halation: 0.7, diffusion: 1.0)
        legacyCS.finishScale = nil
        let restoredCS = await MainActor.run { Session(frame, savedData: try? JSONEncoder().encode(legacyCS)).edit }
        XCTAssertEqual(restoredCS.finish.grain, 0.7)
        XCTAssertEqual(restoredCS.finish.halation, 1.0, accuracy: 1e-6)
        XCTAssertEqual(restoredCS.finishScale, 1)
        let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        let restored = try decoded.replay(on: frame)
        XCTAssertEqual(restored.index, index)
        XCTAssertEqual(restored.manual, edit.manual)
        XCTAssertEqual(restored.frozen, decision)
        let variation = VirtualStock(name: "800T Draft", parent: stock.parent, revision: stock.revision,
                                     renderer: stock.model, transform: Catalog.shared.transform,
                                     changes: ["r.peak": -5, "g.contrast": 10])
        XCTAssertTrue(variation.valid(for: stock))
        var custom = edit
        custom.virtual = variation
        let customRecipe = Recipe(frame, edit: custom, decision: decision)
        let customDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(customRecipe))
        let customRestored = try customDecoded.replay(on: frame)
        XCTAssertEqual(customRestored.virtual, variation)
        let img = try await room.develop(frame, customRestored)
        XCTAssertEqual(img.bitsPerComponent, 16)
    }

    func testOneLightAndUniversalFilters() async throws {
        let frame = try await fixture()
        let ids = frame.stocks.map(\.id)
        let csIndex = try XCTUnwrap(ids.firstIndex(of: "cinestill800t"))
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))
        let origIndex = try XCTUnwrap(ids.firstIndex(of: "original"))
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)

        // Universal lens filters across negative and positive stocks (CPU + Metal parity + Recipe replay)
        for (idx, lens) in [(portraIndex, LensFilter.blue), (portraIndex, .warm), (csIndex, .amber), (csIndex, .warm), (origIndex, .cool)] {
            var bare = Edit(index: idx, assisted: false)
            var filtered = bare
            filtered.lens = lens
            let stock = frame.stocks[idx]
            XCTAssertNotEqual(bare.model(stock), filtered.model(stock))
            let a = try await cpu.develop(frame, filtered)
            let b = try await gpu.develop(frame, filtered)
            let bareImg = try await cpu.develop(frame, bare)
            let delta = meanAbsDiff(a, b)
            XCTAssertLessThan(delta, 3.0, "Metal parity failed for \(stock.id) + \(lens.rawValue)")
            XCTAssertGreaterThan(meanAbsDiff(a, bareImg), 200.0, "Filter had no effect on \(stock.id) + \(lens.rawValue)")
            let recipe = Recipe(frame, edit: filtered, decision: Decision())
            let restored = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe)).replay(on: frame)
            XCTAssertEqual(restored.lens, lens)
        }

        // One-light rejected on non-RAW fixtures
        var bad = Edit(index: csIndex, assisted: false)
        bad.oneLight = true
        do {
            _ = try await cpu.develop(frame, bad)
            XCTFail("One-light must fail on non-RAW images")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("RAW"))
        }

        // One-light & Lab Timing on Reference RAW if bundled
        if let refDir = Bundle(for: Self.self).url(forResource: "Reference", withExtension: nil),
           let rawURL = (try? FileManager.default.contentsOfDirectory(at: refDir, includingPropertiesForKeys: nil))?
            .first(where: { Catalog.shared.raw.contains($0.pathExtension.lowercased()) }) {
            let rawFrame = try await cpu.importPhoto(rawURL, name: "OneLightRef")
            defer { if !rawFrame.example && Session.testing { try? FileManager.default.removeItem(at: rawFrame.folder) } }
            var bal = Edit(index: csIndex, assisted: false)
            var ol = bal
            ol.oneLight = true
            let (balancedAnchor, _) = try await cpu.workingMeta(rawFrame, bal)
            let (oneLightAnchor, _) = try await cpu.workingMeta(rawFrame, ol)
            XCTAssertEqual(balancedAnchor, rawFrame.cameraExposureEV)
            XCTAssertEqual(oneLightAnchor, rawFrame.cameraExposureEV)
            // Keep the existing color-difference thresholds at the metered
            // exposure of this low-light fixture, including the daylight gate.
            bal.autoExposure = true
            ol.autoExposure = true
            var ol85b = ol
            ol85b.lens = .amber
            let imgBal = try await cpu.develop(rawFrame, bal)
            let imgBalGpu = try await gpu.develop(rawFrame, bal)
            let imgOL = try await cpu.develop(rawFrame, ol)
            let imgOLGpu = try await gpu.develop(rawFrame, ol)
            let img85b = try await cpu.develop(rawFrame, ol85b)
            let img85bGpu = try await gpu.develop(rawFrame, ol85b)
            XCTAssertGreaterThan(meanAbsDiff(imgBal, imgOL), 200.0)
            XCTAssertGreaterThan(meanAbsDiff(imgOL, img85b), 200.0)
            XCTAssertLessThan(meanAbsDiff(imgBal, imgBalGpu), 3.0)
            XCTAssertLessThan(meanAbsDiff(imgOL, imgOLGpu), 3.0)
            XCTAssertLessThan(meanAbsDiff(img85b, img85bGpu), 3.0)
            // Balanced (Lab Timing 40%) recipe export/replay preserves scene_wb and replays identically
            let balURLs = try await cpu.export(rawFrame, bal, format: .jpeg, sidecar: true)
            let balRecipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: balURLs[1]))
            XCTAssertEqual(balRecipe.settings.auto_exposure, true)
            XCTAssertEqual(balRecipe.stock_revision, "cinestill800t-v7")
            XCTAssertEqual(balRecipe.settings.highlight_recovery, true)
            XCTAssertEqual(balRecipe.settings.asymmetric_dir, true)
            XCTAssertEqual(balRecipe.settings.two_pop_grain, true)
            XCTAssertEqual(balRecipe.settings.bayer_chroma_clean, true)
            XCTAssertEqual(balRecipe.scene_wb?.count, 3)
            XCTAssertNotEqual(balRecipe.scene_wb, [1.0, 1.0, 1.0])
            let balReplayed = try await cpu.readRecipe(balURLs[1], for: rawFrame)
            XCTAssertNotEqual(balReplayed.oneLight, true)
            XCTAssertEqual(balReplayed.highlightRecovery, true)
            XCTAssertTrue(balReplayed.useFullFidelity)
            // Legacy v5 CineStill 800T on the same RAW replays as v5 without fidelity upgrades
            var v5Bal = bal
            v5Bal.highlightRecovery = false
            v5Bal.asymmetricDir = false
            v5Bal.twoPopGrain = false
            v5Bal.bayerChromaClean = false
            let imgV5 = try await cpu.develop(rawFrame, v5Bal)
            let v5URLs = try await cpu.export(rawFrame, v5Bal, format: .jpeg, sidecar: true)
            let v5BalRecipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: v5URLs[1]))
            XCTAssertEqual(v5BalRecipe.stock_revision, "cinestill800t-v5")
            XCTAssertNil(v5BalRecipe.settings.highlight_recovery)
            XCTAssertNil(v5BalRecipe.settings.asymmetric_dir)
            let v5BalReplayed = try await cpu.readRecipe(v5URLs[1], for: rawFrame)
            XCTAssertEqual(v5BalReplayed.highlightRecovery, false)
            XCTAssertFalse(v5BalReplayed.useAnyFidelity)
            XCTAssertEqual(imgV5.bitsPerComponent, 16)
            let urls = try await cpu.export(rawFrame, ol85b, format: .jpeg, sidecar: true)
            let replayed = try await cpu.readRecipe(urls[1], for: rawFrame)
            XCTAssertEqual(replayed.oneLight, true)
            XCTAssertEqual(replayed.autoExposure, true)
            XCTAssertEqual(replayed.lens, .amber)
        }
    }

    private func meanAbsDiff(_ a: CGImage, _ b: CGImage) -> Double {
        let w = a.width, h = a.height
        var bufA = [UInt16](repeating: 0, count: w * h * 4)
        var bufB = [UInt16](repeating: 0, count: w * h * 4)
        let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        bufA.withUnsafeMutableBytes { p in
            if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                ctx.draw(a, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        bufB.withUnsafeMutableBytes { p in
            if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                ctx.draw(b, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        var sum = 0.0
        for i in 0..<(w * h) {
            for c in 0..<3 {
                sum += abs(Double(bufA[i * 4 + c]) - Double(bufB[i * 4 + c]))
            }
        }
        return sum / Double(w * h * 3)
    }

    func testCrystalArchivePaper() async throws {
        let frame = try await fixture()
        let ids = frame.stocks.map(\.id)
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))
        let csIndex = try XCTUnwrap(ids.firstIndex(of: "cinestill800t"))
        let pro400hIndex = try XCTUnwrap(ids.firstIndex(of: "pro400h"))
        let ektarIndex = try XCTUnwrap(ids.firstIndex(of: "ektar100"))
        let vision3Index = try XCTUnwrap(ids.firstIndex(of: "vision3_250d"))
        let aeroIndex = try XCTUnwrap(ids.firstIndex(of: "aerocolor125"))
        let fp100cIndex = try XCTUnwrap(ids.firstIndex(of: "fp100c"))
        let slideIndex = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)

        let allPapers = ["endura", "crystal_archive", "kodak_2383", "lab_scan_m"]
        for code in allPapers {
            XCTAssertNotNil(Catalog.shared.paperModels[code], "Missing paperModel for \(code)")
        }

        // Verify stock-native default paper wiring
        XCTAssertEqual(frame.stocks[portraIndex].defaultPaper, "endura")
        XCTAssertEqual(frame.stocks[csIndex].defaultPaper, "endura")
        XCTAssertEqual(frame.stocks[pro400hIndex].defaultPaper, "crystal_archive")
        XCTAssertEqual(frame.stocks[ektarIndex].defaultPaper, "endura")
        XCTAssertEqual(frame.stocks[vision3Index].defaultPaper, "kodak_2383")
        XCTAssertEqual(frame.stocks[aeroIndex].defaultPaper, "lab_scan_m")
        XCTAssertTrue(frame.stocks[fp100cIndex].instant)

        for idx in [portraIndex, csIndex, pro400hIndex, ektarIndex, vision3Index, aeroIndex] {
            let base = Edit(index: idx, assisted: false)
            let stock = frame.stocks[idx]
            let imgDef = try await cpu.develop(frame, base)
            let imgDefGpu = try await gpu.develop(frame, base)
            XCTAssertLessThan(meanAbsDiff(imgDef, imgDefGpu), 3.0, "Default Metal parity failed for \(stock.id)")
            // Default output (and explicitly passing defaultPaper) omits paper from encoded JSON.
            let defRecipe = Recipe(frame, edit: base, decision: Decision())
            XCTAssertNil(defRecipe.settings.paper)
            var explicitDef = base
            explicitDef.paper = stock.defaultPaper
            XCTAssertEqual(base.model(stock), explicitDef.model(stock))
            XCTAssertNil(Recipe(frame, edit: explicitDef, decision: Decision()).settings.paper)

            for code in allPapers where code != stock.defaultPaper {
                var alt = base
                alt.paper = code
                XCTAssertNotEqual(base.model(stock), alt.model(stock))
                let imgAlt = try await cpu.develop(frame, alt)
                let imgAltGpu = try await gpu.develop(frame, alt)
                XCTAssertGreaterThan(meanAbsDiff(imgDef, imgAlt), 120.0, "\(code) had no effect on \(stock.id)")
                XCTAssertLessThan(meanAbsDiff(imgAlt, imgAltGpu), 3.0, "Metal parity failed for \(stock.id) \(code)")
                let recipe = Recipe(frame, edit: alt, decision: Decision())
                let encoded = try JSONEncoder().encode(recipe)
                let decoded = try JSONDecoder().decode(Recipe.self, from: encoded)
                XCTAssertEqual(decoded.settings.paper, code)
                let restored = try decoded.replay(on: frame)
                XCTAssertEqual(restored.paper, code)
            }
        }

        // Instant FP-100C renders on CPU + Metal and round-trips recipes under material="instant".
        let instEdit = Edit(index: fp100cIndex, assisted: false)
        let imgInst = try await cpu.develop(frame, instEdit)
        let imgInstGpu = try await gpu.develop(frame, instEdit)
        XCTAssertLessThan(meanAbsDiff(imgInst, imgInstGpu), 3.0, "Metal parity failed for fp100c")
        let instRecipe = Recipe(frame, edit: instEdit, decision: Decision())
        XCTAssertEqual(instRecipe.settings.material, "instant")
        XCTAssertNil(instRecipe.settings.instant_stock)
        XCTAssertNil(instRecipe.settings.paper)
        let instDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(instRecipe))
        let instRestored = try instDecoded.replay(on: frame)
        XCTAssertEqual(instRestored.index, fp100cIndex)

        // Paper is ignored on non-negative stocks (reversal & instant)
        for idx in [slideIndex, fp100cIndex] {
            let base = Edit(index: idx, assisted: false)
            for code in allPapers {
                var alt = base
                alt.paper = code
                XCTAssertEqual(base.model(frame.stocks[idx]), alt.model(frame.stocks[idx]))
            }
        }
    }

    func testLayouts() {
        for (w, h) in [(1210,834), (834,1210), (1376,1032), (375,810), (1133,744)] {
            let layout = Layout(size: CGSize(width: w, height: h))
            XCTAssertGreaterThan(layout.stripWidth, 220)
            XCTAssertGreaterThan(layout.tileWidth, 44)
            XCTAssertEqual(layout.slideProofSize.width * 2 + 3, layout.stripWidth, accuracy: 0.001)
            XCTAssertEqual(layout.slideProofSize.height, layout.tileHeight + layout.tapeHeight + 15)
        }
    }

    private func x2dFrame() throws -> Frame {
        let key = "3fr/hasselblad/x2d 100c"
        let curve = try XCTUnwrap(Catalog.shared.cameraCurves[key])
        XCTAssertFalse(curve.isEmpty)
        XCTAssertEqual(curve, Catalog.shared.cameraCurves[key + "-100c"])
        XCTAssertEqual(Catalog.shared.cameraProfiles[key], 2)
        return Frame(id: "curve", name: "RAW", file: "source.3fr", width: 120, height: 90,
                     anchor: 0, example: false, cameraEV: 2, cameraCurve: curve)
    }

    func testCameraCurveMigration() throws {
        let frame = try x2dFrame()
        let session = Session(frame, savedData: nil)
        let current = session.edit
        XCTAssertEqual(current.rawProfileVersion, 2)
        XCTAssertEqual(current.inputAnchor(frame), 0)
        XCTAssertEqual(current.cameraExposure(frame).curve, frame.cameraCurve)
        XCTAssertEqual(session.baseline.edit.cameraExposure(frame).curve, frame.cameraCurve)
        session.update { $0.autoExposure = true }
        XCTAssertNil(session.edit.inputAnchor(frame))
        XCTAssertNil(session.edit.cameraExposure(frame).curve)
        session.undo()
        session.update { $0.selectRAWExposure(.linear) }
        XCTAssertEqual(session.edit.inputAnchor(frame), 0)
        XCTAssertNil(session.edit.cameraExposure(frame).curve)
        XCTAssertNotEqual(MeterKey(frame, current), session.meterKey)
        XCTAssertNotEqual(PrintKey(frame, current, .proof), PrintKey(frame, session.edit, .proof))

        var old = current
        old.rawProfileVersion = nil
        old.manual = [.exposure: 0, .warmth: -0.1]
        old.finish.grain = 0
        old.crop = [0.1, 0, 0.8, 1]
        func restored(_ edit: Edit) throws -> Session {
            Session(frame, savedData: try JSONEncoder().encode(edit))
        }
        var expected = old
        expected.rawProfileVersion = 2
        XCTAssertEqual(try restored(old).edit, expected)
        var locked = old
        locked.pins = [.exposure]
        XCTAssertEqual(try restored(locked).edit.inputAnchor(frame), 2)
        var auto = old
        auto.autoExposure = true
        XCTAssertEqual(try restored(auto).edit.rawProfileVersion, 1)
        var linear = old
        linear.rawExposure = .linear
        XCTAssertEqual(try restored(linear).edit.rawProfileVersion, 1)
        old.manual[.exposure] = -0.5
        let adjusted = try restored(old)
        XCTAssertEqual(adjusted.edit.rawProfileVersion, 1)
        XCTAssertEqual(adjusted.edit.inputAnchor(frame), 2)
        XCTAssertNil(adjusted.edit.cameraExposure(frame).curve)
        adjusted.resetRAWExposure()
        XCTAssertEqual(adjusted.edit, expected)
        adjusted.undo()
        XCTAssertEqual(adjusted.edit.inputAnchor(frame), 2)
        XCTAssertEqual(adjusted.current, -0.5)
    }

    func testCameraCurveRecipeVersions() throws {
        let frame = try x2dFrame()
        let session = Session(frame, savedData: nil)
        let current = Recipe(frame, edit: session.edit, decision: Decision())
        XCTAssertEqual(current.settings.raw_profile_version, 2)
        XCTAssertEqual(current.anchor_ev, 0)
        XCTAssertEqual(try current.replay(on: frame).cameraExposure(frame).curve, frame.cameraCurve)
        XCTAssertThrowsError(try Recipe(frame, edit: session.edit, decision: Decision(), anchor: 1e-8).replay(on: frame))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        var settings = try XCTUnwrap(json["settings"] as? [String: Any])
        func replay(_ version: Int?) throws -> Edit {
            settings["raw_profile_version"] = version
            json["settings"] = settings
            return try JSONDecoder().decode(Recipe.self, from: JSONSerialization.data(withJSONObject: json)).replay(on: frame)
        }
        XCTAssertThrowsError(try replay(3))
        XCTAssertThrowsError(try replay(nil))
        json["anchor_ev"] = 2.0
        XCTAssertThrowsError(try replay(2))
        let legacy = try replay(nil)
        XCTAssertEqual(legacy, try replay(1))
        XCTAssertEqual(legacy.inputAnchor(frame), 2)
        XCTAssertNil(legacy.cameraExposure(frame).curve)
        XCTAssertEqual(Recipe(frame, edit: legacy, decision: Decision()).settings.raw_profile_version, 1)
        let saved = Session(frame, savedData: try JSONEncoder().encode(legacy))
        XCTAssertEqual(saved.edit, legacy)
        XCTAssertNil(saved.baseline.edit.cameraExposure(frame).curve)
        saved.update { $0.manual[.exposure] = 0.25 }
        XCTAssertEqual(saved.edit.inputAnchor(frame), 2)
        saved.update { $0.selectRAWExposure(.camera) }
        XCTAssertEqual(saved.current, 0.25)
        XCTAssertNil(saved.edit.replayAnchor)
        XCTAssertNil(saved.edit.frozen)
        XCTAssertEqual(saved.edit.inputAnchor(frame), 0)
        XCTAssertEqual(saved.edit.cameraExposure(frame).curve, frame.cameraCurve)
        saved.undo()
        XCTAssertEqual(saved.edit.replayAnchor, 2)
        XCTAssertEqual(saved.edit.frozen, legacy.frozen)
    }

    func testCameraCurveRAW() throws {
        guard let folder = Bundle(for: Self.self).url(forResource: "Reference", withExtension: nil)
        else { throw XCTSkip("Run verify.py --raw to include a local reference.") }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let file = try XCTUnwrap(files.first { Catalog.shared.raw.contains($0.pathExtension.lowercased()) })
        let curve = try XCTUnwrap(x2dFrame().cameraCurve)
        guard curve.count == 2 else { return XCTFail("Expected two X2D profile coefficients.") }

        // Inject the coefficients into the decoder to exercise both paths
        // even if the local reference came from a different camera. Release
        // each full-size negative before starting the next decode.
        func sample(_ rgb: Raster, _ x: Int, _ y: Int) -> [Float] {
            (0..<3).map { rgb.data[(y * rgb.w + x) * 3 + $0] }
        }
        func linearReference() throws -> (Int, Int, Int, Int, [Float], Double) {
            let rgb = try Raster.read(file, anchor: 0)
            var x = 0, y = 0, luma = 0.0
            for j in stride(from: 0, to: rgb.h, by: max(1, rgb.h / 32)) {
                for i in stride(from: 0, to: rgb.w, by: max(1, rgb.w / 32)) {
                    let pixel = sample(rgb, i, j)
                    let value = 0.2627 * Double(pixel[0]) + 0.678 * Double(pixel[1]) + 0.0593 * Double(pixel[2])
                    if value > 0 && (luma == 0 || abs(value - 0.18) < abs(luma - 0.18)) {
                        (x, y, luma) = (i, j, value)
                    }
                }
            }
            return (rgb.w, rgb.h, x, y, sample(rgb, x, y), luma)
        }
        let (w, h, x, y, linear, luma) = try linearReference()
        guard luma > 0 else { throw XCTSkip("The reference has no nonblack samples.") }
        let gain = 1 + curve[0] * luma / (curve[1] + luma)
        let profiled = try sample(Raster.read(file, anchor: 0, cameraCurve: curve), x, y)
        XCTAssertNotEqual(profiled, linear)
        for i in 0..<3 {
            XCTAssertEqual(Double(profiled[i]), Double(linear[i]) * gain, accuracy: 1e-6)
        }
        try Raster.withZoomRaw(file, width: w, height: h, anchor: 0, daylightGate: false,
                               cameraCurve: curve, cancelToken: pad_zoom_begin(0)) { source, _ in
            var zoomed = [Float](repeating: 0, count: 3)
            XCTAssertEqual(pad_zoom_copy(source, Int32(x), Int32(y), 1, 1, &zoomed), 1)
            XCTAssertEqual(zoomed, profiled)
        }
    }

    func testE100LensFilters() async throws {
        // A neutral patch catches per-filter white normalization, even if
        // colored pixels would still differ by a few 16-bit levels.
        let room = Darkroom(backend: .cpu)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let patch = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).pngData { ctx in
            UIColor(white: 0.46, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        try patch.write(to: url)
        let frame = try await room.importPhoto(url)
        defer { if Session.testing { try? FileManager.default.removeItem(at: frame.folder) } }
        let index = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "ektachrome100" })
        let base = Edit(finish: Finish(grain: 0, diffusion: 0), index: index, assisted: false)
        let choices = base.versions
        let ids = choices.experiments.compactMap(\.variant)
        XCTAssertEqual(ids.count, 6)
        XCTAssertTrue(ids.allSatisfy { $0.hasSuffix("-rgb-v2") })

        func replay(_ edit: Edit) throws -> Edit {
            let recipe = Recipe(frame, edit: edit, decision: Decision())
            return try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe)).replay(on: frame)
        }
        func redMinusBlue(_ image: CGImage) throws -> Int {
            let data = try XCTUnwrap(image.dataProvider?.data) as Data
            return data.withUnsafeBytes { bytes in
                let pixel = bytes.bindMemory(to: UInt16.self)
                return Int(pixel[0]) - Int(pixel[2])
            }
        }

        let coldToWarm: [LensFilter?] = [.blue, .cool, .coolLight, nil, .warmLight, .warmMed, .warm, .amber]
        for version in choices.releases + choices.experiments {
            var bare = base
            bare.selectVersion(version)
            for view in version.slideView.map({ [$0] }) ?? ["lightbox", "lab_scan"] {
                bare.slideView = view
                var previous: Int?
                for lens in coldToWarm {
                    var edit = bare
                    edit.lens = lens
                    let restored = try replay(edit)
                    XCTAssertEqual(restored.lens, lens)
                    XCTAssertEqual(restored.stockVariant, version.variant)
                    let proof = try await room.develop(frame, restored)
                    let shift = try redMinusBlue(proof)
                    let message = "\(version.id) \(view) \(lens?.rawValue ?? "bare")"
                    if let previous { XCTAssertGreaterThan(shift - previous, 512, message) }
                    previous = shift
                    if version.variant != nil {
                        let native = try await room.develop(frame, restored, resolution: .native)
                        XCTAssertEqual(meanAbsDiff(proof, native), 0, message)
                    }
                }
            }

            guard let id = version.variant else { continue }
            var old = bare
            old.stockVariant = try XCTUnwrap(bare.variant?.supersedes)
            let original = try await room.develop(frame, replay(old))
            let current = try await room.develop(frame, bare)
            XCTAssertEqual(meanAbsDiff(original, current), 0, id)
            old.filter = true // Original 81C wire representation, before the new lens setter.
            let saved = try replay(old)
            XCTAssertEqual(saved.stockVariant, old.stockVariant)
            XCTAssertEqual(saved.versions.current?.variant, old.stockVariant)
            XCTAssertEqual(saved.lens, .warm)
            let legacy = try await room.develop(frame, saved)
            XCTAssertLessThan(meanAbsDiff(original, legacy), 2, id)
            let session = Session(frame, savedData: try JSONEncoder().encode(saved))
            session.update { $0.lens = .warm }
            XCTAssertEqual(session.edit, saved)
            session.update { $0.lens = .blue }
            XCTAssertEqual(session.edit.stockVariant, id)
            let blue = try await room.develop(frame, session.edit)
            XCTAssertLessThan(try redMinusBlue(blue), try redMinusBlue(legacy) - 512, id)
            session.undo()
            XCTAssertEqual(session.edit, saved)
        }
    }

    func testIndependentSlidePrinting() async throws {
        let room = Darkroom()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let chart = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 384), format: format).pngData { ctx in
            for i in 0..<16 {
                let v = CGFloat(i) / 16
                UIColor(red: v, green: 0.4, blue: 1 - v, alpha: 1).setFill()
                ctx.fill(CGRect(x: i * 32, y: 0, width: 32, height: 384))
            }
        }
        try chart.write(to: url)
        let frame = try await room.importPhoto(url)
        defer { if Session.testing { try? FileManager.default.removeItem(at: frame.folder) } }
        let index = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "ektachrome100" })
        let released = Edit(slideView: "lightbox", index: index, assisted: false)
        let variants = released.versions.experiments.compactMap(\.variant)
        let original = try await room.develop(frame, released)
        var trial = released
        trial.stockVariant = try XCTUnwrap(variants.first)
        let proof = try await room.develop(frame, trial)
        XCTAssertGreaterThan(meanAbsDiff(proof, original), 1)
        let contact = try await room.contactPrint(frame, trial)
        XCTAssertEqual(meanAbsDiff(proof, contact), 0)
        var other = trial
        other.stockVariant = try XCTUnwrap(variants.last)
        let alternate = try await room.develop(frame, other)
        XCTAssertGreaterThan(meanAbsDiff(proof, alternate), 1)
        var scan = trial
        scan.slideView = "lab_scan"
        let scanned = try await room.develop(frame, scan)
        XCTAssertGreaterThan(meanAbsDiff(scanned, proof), 1)
        trial.lens = .amber
        trial.manual = [.exposure: 0.22, .warmth: -0.08, .tint: 0.05]
        trial.finish.seed = 311
        let interactive = try await room.develop(frame, trial, resolution: .interactive)
        let native = try await room.develop(frame, trial, resolution: .native)
        XCTAssertEqual(meanAbsDiff(interactive, native), 0)
        XCTAssertGreaterThan(meanAbsDiff(proof, native), 1)
        let rect = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.5)
        let (covered, tile) = try await room.developRegion(frame, trial, visible: rect)
        XCTAssertEqual(covered, rect)
        let reference = try XCTUnwrap(native.cropping(to: CGRect(x: 128, y: 48, width: 256, height: 192)))
        XCTAssertLessThan(meanAbsDiff(tile, reference), 0.2)
        let urls = try await room.export(frame, trial, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 16)
        XCTAssertLessThan(meanAbsDiff(image, native), 1)
        let replay = try await room.readRecipe(urls[1], for: frame)
        XCTAssertEqual(replay.stockVariant, trial.stockVariant)
        await room.discard()
        let replayed = try await room.develop(frame, replay, resolution: .native)
        XCTAssertEqual(meanAbsDiff(replayed, native), 0)
        let restored = try await room.develop(frame, released)
        XCTAssertEqual(meanAbsDiff(original, restored), 0)
        trial.stockVariant = "missing"
        do {
            _ = try await room.develop(frame, trial)
            XCTFail("An unknown version must not render a released proof.")
        } catch is Failure {}
    }

    func testScanMilestone1ParityAndRecipe() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)
        let ids = frame.stocks.map(\.id)
        let e100Index = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let proviaIndex = try XCTUnwrap(ids.firstIndex(of: "provia100f"))
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))
        let neutralIndex = try XCTUnwrap(ids.firstIndex(of: "neutral"))
        let origIndex = try XCTUnwrap(ids.firstIndex(of: "original"))
        let instantIndex = try XCTUnwrap(ids.firstIndex(of: "fp100c"))

        XCTAssertEqual(Catalog.shared.scanImplementation.count, 64)

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) throws -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let w = a.width, h = a.height
            var bufA = [UInt16](repeating: 0, count: w * h * 4)
            var bufB = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            bufA.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.draw(a, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            bufB.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.draw(b, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            var worst = 0
            for i in 0..<(w * h) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        let scanM1 = ScanFinish(exposure: 0.45, midtones: 38.0)

        // 1. CPU vs Metal parity with Scan exposure & midtones on E100, Provia, and Portra 400 (max <= 2 LSB).
        for idx in [e100Index, proviaIndex, portraIndex] {
            let stock = frame.stocks[idx]
            var base = Edit(finish: Finish(grain: 0.9, halation: 0.7, diffusion: 1.0, gate_mm: 36.0, seed: 137),
                            slideView: stock.slide ? "lab_scan" : nil,
                            index: idx, assisted: false)
            base.manual = [.exposure: 0.15, .warmth: 0.04, .tint: -0.02]
            let legacyCPU = try await cpu.develop(frame, base)
            let legacyGPU = try await gpu.develop(frame, base)

            // Identity scan matches legacy bit-for-bit and stays v1.
            var ident = base
            ident.scan = .identity
            XCTAssertNil(ident.activeScan)
            XCTAssertEqual(PrintKey(frame, base, .proof), PrintKey(frame, ident, .proof))
            let identRecipe = Recipe(frame, edit: ident, decision: Decision())
            XCTAssertEqual(identRecipe.schema, "filmcomputer.photo.1")
            XCTAssertNil(identRecipe.scan)
            let identCPU = try await cpu.develop(frame, ident)
            let identGPU = try await gpu.develop(frame, ident)
            XCTAssertEqual(try maxChannelDiff(legacyCPU, identCPU), 0, stock.id)
            XCTAssertEqual(try maxChannelDiff(legacyGPU, identGPU), 0, stock.id)

            // Active Scan M1 matches CPU vs Metal within 2 LSB and visibly changes output.
            var adjusted = base
            adjusted.storeScan(scanM1)
            XCTAssertEqual(adjusted.activeScan, scanM1)
            let scanCPU = try await cpu.develop(frame, adjusted)
            let scanGPU = try await gpu.develop(frame, adjusted)
            let worst = try maxChannelDiff(scanCPU, scanGPU)
            XCTAssertLessThanOrEqual(worst, 2, "Scan Metal parity failed for \(stock.id): worst=\(worst) LSB")
            XCTAssertGreaterThan(meanAbsDiff(legacyCPU, scanCPU), 200.0, "Scan had no effect on \(stock.id)")

            // 1:1 native region Metal parity with Scan active.
            let fullNativeCPU = try await cpu.develop(frame, adjusted, resolution: .native)
            let rect = CGRect(x: 0.2, y: 0.15, width: 0.5, height: 0.5)
            let (covered, tileGPU) = try await gpu.developRegion(frame, adjusted, visible: rect)
            let pxRect = CGRect(x: (covered.minX * CGFloat(fullNativeCPU.width)).rounded(),
                                y: (covered.minY * CGFloat(fullNativeCPU.height)).rounded(),
                                width: CGFloat(tileGPU.width), height: CGFloat(tileGPU.height))
            let refCrop = try XCTUnwrap(fullNativeCPU.cropping(to: pxRect))
            XCTAssertLessThanOrEqual(try maxChannelDiff(refCrop, tileGPU), 2, "Scan native region Metal parity failed for \(stock.id)")
        }

        // Unsupported materials & Lightbox keep activeScan == nil and stay bit-identical to legacy + v1.
        for (idx, view) in [(e100Index, "lightbox"), (neutralIndex, nil), (origIndex, nil), (instantIndex, nil)] {
            let base = Edit(slideView: view, index: idx, assisted: false)
            var withScan = base
            withScan.scan = scanM1
            XCTAssertNil(withScan.activeScan)
            let r = Recipe(frame, edit: withScan, decision: Decision())
            XCTAssertEqual(r.schema, "filmcomputer.photo.1")
            XCTAssertNil(r.scan)
            let baseCPU = try await cpu.develop(frame, base)
            let scanCPU = try await cpu.develop(frame, withScan)
            let baseGPU = try await gpu.develop(frame, base)
            let scanGPU = try await gpu.develop(frame, withScan)
            XCTAssertEqual(try maxChannelDiff(baseCPU, scanCPU), 0)
            XCTAssertEqual(try maxChannelDiff(baseGPU, scanGPU), 0)
        }

        // 2. filmcomputer.photo.2 export & replay round-trip (base stock hash/revision untouched).
        var e100Scan = Edit(crop: [0.1, 0.1, 0.8, 0.8], slideView: "lab_scan", index: e100Index, assisted: false)
        e100Scan.storeScan(scanM1)
        let e100Base = Edit(crop: [0.1, 0.1, 0.8, 0.8], slideView: "lab_scan", index: e100Index, assisted: false)
        let exported = try await cpu.export(frame, e100Scan, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: exported[0].deletingLastPathComponent()) }
        let sidecarData = try Data(contentsOf: exported[1])
        let rawObj = try XCTUnwrap(JSONSerialization.jsonObject(with: sidecarData) as? [String: Any])
        XCTAssertEqual(rawObj["schema"] as? String, ScanFinish.schemaV2)
        XCTAssertEqual(rawObj["renderer_sha256"] as? String, e100Base.model(frame.stocks[e100Index]))
        XCTAssertEqual(rawObj["stock_revision"] as? String, e100Base.revision(frame.stocks[e100Index]))
        let scanDict = try XCTUnwrap(rawObj["scan"] as? [String: Any])
        XCTAssertEqual(scanDict["version"] as? Int, 1)
        XCTAssertEqual(scanDict["output"] as? String, "lab_scan")
        XCTAssertEqual(scanDict["implementation_sha256"] as? String, Catalog.shared.scanImplementation)
        let replayed = try await cpu.readRecipe(exported[1], for: frame)
        XCTAssertEqual(replayed.activeScan, scanM1)
        XCTAssertEqual(replayed.scans[replayed.scanStorageKey], scanM1)
        let origImgCPU = try await cpu.develop(frame, e100Scan)
        let replayImgCPU = try await cpu.develop(frame, replayed)
        XCTAssertEqual(try maxChannelDiff(origImgCPU, replayImgCPU), 0)

        // 3. Strict validation rejects invalid v2 recipes.
        func assertRejected(_ mutate: (inout [String: Any]) -> Void, _ message: String) throws {
            var bad = rawObj
            mutate(&bad)
            let data = try JSONSerialization.data(withJSONObject: bad)
            do {
                let decoded = try JSONDecoder().decode(Recipe.self, from: data)
                _ = try decoded.replay(on: frame)
                XCTFail("Expected invalid recipe to be rejected: \(message)")
            } catch {
                // Expected rejection
            }
        }
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]; sc["version"] = 99; d["scan"] = sc
        }, "unknown scan version")
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]; sc["output"] = "endura"; d["scan"] = sc
        }, "mismatched output")
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]; sc["implementation_sha256"] = String(repeating: "0", count: 64); d["scan"] = sc
        }, "mismatched implementation hash")
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]
            var tone = sc["tone"] as! [String: Any]; tone["exposure"] = 9.0; sc["tone"] = tone; d["scan"] = sc
        }, "out-of-range exposure")
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]
            var tone = sc["tone"] as! [String: Any]; tone["exposure"] = true; sc["tone"] = tone; d["scan"] = sc
        }, "boolean exposure")
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]
            var color = sc["color"] as! [String: Any]
            color["shadow_end"] = 0.55; color["highlight_start"] = 0.45
            sc["color"] = color; d["scan"] = sc
        }, "inverted tonal color boundaries")
        try assertRejected({ d in
            var sc = d["scan"] as! [String: Any]
            var tone = sc["tone"] as! [String: Any]; tone["extra_field"] = 1.0; sc["tone"] = tone; d["scan"] = sc
        }, "extra field in tone")
        try assertRejected({ d in
            d.removeValue(forKey: "scan")
        }, "missing scan block in v2")
        try assertRejected({ d in
            d["schema"] = "filmcomputer.photo.1"
        }, "scan block in v1")
        try assertRejected({ d in
            var st = d["settings"] as! [String: Any]; st["slide_view"] = "lightbox"; d["settings"] = st
        }, "v2 scan on Lightbox")

        // 4. Lightbox <-> Lab Scan and stock/paper switches preserve dormant finishes without remetering.
        let session = Session(frame, savedData: nil)
        session.update {
            $0.selectStock(e100Index)
            $0.slideView = "lab_scan"
            $0.assisted = true
            $0.frozen = Decision(delta: ["film_ev": 0.12], reason: "Fixed", status: "apply", source: "scene")
            $0.storeScan(scanM1)
        }
        let savedMeterKey = session.meterKey
        let savedDecision = session.edit.frozen
        XCTAssertEqual(session.edit.activeScan, scanM1)
        session.update { $0.slideView = "lightbox" }
        XCTAssertEqual(session.meterKey, savedMeterKey)
        XCTAssertEqual(session.edit.frozen, savedDecision)
        XCTAssertNil(session.edit.activeScan)
        XCTAssertNil(session.edit.scan)
        session.update { $0.slideView = "lab_scan" }
        XCTAssertEqual(session.meterKey, savedMeterKey)
        XCTAssertEqual(session.edit.frozen, savedDecision)
        XCTAssertEqual(session.edit.activeScan, scanM1)

        // Switching to Neutral and back preserves dormant finish.
        session.update { $0.selectStock(neutralIndex) }
        XCTAssertFalse(session.edit.canOpenScanWorkspace)
        XCTAssertFalse(session.edit.scanDisabledReason.isEmpty)
        XCTAssertNil(session.edit.activeScan)
        session.update { $0.selectStock(e100Index); $0.slideView = "lab_scan" }
        XCTAssertEqual(session.edit.activeScan, scanM1)

        // Negative outputs store separate dormant finishes per paper.
        let scanCA = ScanFinish(exposure: -0.25, midtones: -15.0)
        session.update { $0.selectStock(portraIndex); $0.storeScan(scanM1) }
        XCTAssertEqual(session.edit.activeScan, scanM1)
        session.update { $0.paper = "crystal_archive" }
        XCTAssertNil(session.edit.activeScan)
        session.update { $0.storeScan(scanCA) }
        XCTAssertEqual(session.edit.activeScan, scanCA)
        session.update { $0.paper = nil }
        XCTAssertEqual(session.edit.activeScan, scanM1)
        session.update { $0.paper = "crystal_archive" }
        XCTAssertEqual(session.edit.activeScan, scanCA)

        // Backwards-compatible Edit Codable decode without scan/scans keys.
        var editJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(e100Base)) as? [String: Any])
        editJSON.removeValue(forKey: "scan")
        editJSON.removeValue(forKey: "scans")
        let decodedLegacyEdit = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: editJSON))
        XCTAssertNil(decodedLegacyEdit.scan)
        XCTAssertTrue(decodedLegacyEdit.scans.isEmpty)

        // 5. Cross-device replay of a Mac-exported filmcomputer.photo.2 recipe (no platform field, omitted slide_view).
        var macObj = rawObj
        macObj.removeValue(forKey: "platform")
        var macSettings = try XCTUnwrap(macObj["settings"] as? [String: Any])
        macSettings.removeValue(forKey: "slide_view")
        macObj["settings"] = macSettings
        let macData = try JSONSerialization.data(withJSONObject: macObj)
        let macDecoded = try JSONDecoder().decode(Recipe.self, from: macData)
        let macReplayed = try macDecoded.replay(on: frame)
        XCTAssertEqual(macReplayed.effectiveSlideView, "lab_scan")
        XCTAssertEqual(macReplayed.activeScan, scanM1)
        let macReplayCPU = try await cpu.develop(frame, macReplayed)
        let origImgGPU = try await gpu.develop(frame, e100Scan)
        let macReplayGPU = try await gpu.develop(frame, macReplayed)
        XCTAssertEqual(try maxChannelDiff(origImgCPU, macReplayCPU), 0)
        XCTAssertEqual(try maxChannelDiff(origImgGPU, macReplayGPU), 0)
    }

    func testScanMilestone2ToneAndClipping() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)
        let ids = frame.stocks.map(\.id)
        let e100Index = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let proviaIndex = try XCTUnwrap(ids.firstIndex(of: "provia100f"))
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))

        func readPixels16(_ img: CGImage) -> [UInt16] {
            let w = img.width, h = img.height
            var buf = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            buf.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16,
                                       bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.interpolationQuality = .none
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let bufA = readPixels16(a)
            let bufB = readPixels16(b)
            var worst = 0
            for i in 0..<(a.width * a.height) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        // 1. 16-bit ramp monotonicity at combined extremes, Midtones endpoints, Contrast 18% pivot.
        let rampCount = 1025
        for m in [-100.0, -45.0, 45.0, 100.0] {
            let f = ScanFinish(midtones: m)
            XCTAssertEqual(ScanMath.evalToneCurve(0.0, f), 0.0, accuracy: 1e-12)
            XCTAssertEqual(ScanMath.evalToneCurve(1.0, f), 1.0, accuracy: 1e-12)
            var prev = -1.0
            for i in 0..<rampCount {
                let y = ScanMath.evalToneCurve(Double(i) / Double(rampCount - 1), f)
                XCTAssertGreaterThanOrEqual(y, prev - 1e-12)
                prev = y
            }
        }
        for c in [-100.0, -50.0, 50.0, 100.0] {
            let f = ScanFinish(contrast: c)
            XCTAssertEqual(ScanMath.evalToneCurve(0.18, f), 0.18, accuracy: 1e-12)
            XCTAssertEqual(ScanMath.evalToneCurve(0.0, f), 0.0, accuracy: 1e-12)
            XCTAssertEqual(ScanMath.evalToneCurve(1.0, f), 1.0, accuracy: 1e-12)
            var prev = -1.0
            for i in 0..<rampCount {
                let y = ScanMath.evalToneCurve(Double(i) / Double(rampCount - 1), f)
                XCTAssertGreaterThanOrEqual(y, prev - 1e-12)
                prev = y
            }
        }
        // Combined extremes on [0, 2.0] including headroom + C++ pad_scan_apply_linear ramp monotonicity
        for mid in [-100.0, 0.0, 100.0] {
            for con in [-100.0, 100.0] {
                for sh in [-100.0, 100.0] {
                    for hi in [-100.0, 100.0] {
                        for sr in [0.0, 100.0] {
                            for hr in [0.0, 100.0] {
                                let f = ScanFinish(midtones: mid, contrast: con, shadows: sh, highlights: hi,
                                                   shadow_rolloff: sr, highlight_rolloff: hr)
                                var prev = -1.0
                                for i in 0...256 {
                                    let x = Double(i) * (2.0 / 256.0)
                                    let y = ScanMath.evalToneCurve(x, f)
                                    XCTAssertTrue(y.isFinite)
                                    XCTAssertGreaterThanOrEqual(y, prev - 1e-7, "Non-monotonic curve for \(f)")
                                    prev = y
                                }
                            }
                        }
                    }
                }
            }
        }
        // Verify C++ 16-bit sRGB encoded ramp monotonicity at a combined extreme
        let extremeTone = ScanFinish(
            exposure: 0.35, midtones: 65.0, contrast: 75.0, shadows: 80.0, highlights: -80.0,
            black_clip: 3.0, white_clip: 92.0, blacks: 4.0, whites: 94.0,
            shadow_rolloff: 85.0, highlight_rolloff: 90.0
        )
        var rampLinear = [Float](repeating: 0, count: 513 * 3)
        for i in 0..<513 {
            let v = Float(i) / 512.0
            rampLinear[3 * i] = v; rampLinear[3 * i + 1] = v; rampLinear[3 * i + 2] = v
        }
        let extremeParams = extremeTone.params28()
        XCTAssertEqual(pad_scan_apply_linear(&rampLinear, 513, 1, extremeParams, 1), 1)
        var ramp16 = [UInt16](repeating: 0, count: 513 * 4)
        pad_encode(rampLinear, 513, &ramp16)
        for i in 1..<513 {
            XCTAssertGreaterThanOrEqual(ramp16[4 * i], ramp16[4 * (i - 1)], "16-bit ramp inverted at \(i)")
        }

        // 2. Near-white merging via White Clip (90%) vs separation via Output Whites (90%), plus headroom recovery.
        var nearWhiteClip: [Float] = [0.92, 0.92, 0.92, 0.97, 0.97, 0.97]
        let whiteClip90 = ScanFinish(white_clip: 90.0).params28()
        XCTAssertEqual(pad_scan_apply_linear(&nearWhiteClip, 2, 1, whiteClip90, 1), 1)
        XCTAssertEqual(nearWhiteClip[0], nearWhiteClip[3], accuracy: 1e-6, "White clip 90% must merge 0.92 and 0.97")

        var nearWhiteOut: [Float] = [0.92, 0.92, 0.92, 0.97, 0.97, 0.97]
        let outWhites90 = ScanFinish(whites: 90.0).params28()
        XCTAssertEqual(pad_scan_apply_linear(&nearWhiteOut, 2, 1, outWhites90, 1), 1)
        XCTAssertGreaterThan(nearWhiteOut[3] - nearWhiteOut[0], 0.04, "Output Whites 90% must preserve separation")
        XCTAssertLessThanOrEqual(nearWhiteOut[3], 0.90 + 1e-6)

        var headroom: [Float] = [1.15, 1.15, 1.15, 1.40, 1.40, 1.40]
        let whiteClip150 = ScanFinish(white_clip: 150.0).params28()
        XCTAssertEqual(pad_scan_apply_linear(&headroom, 2, 1, whiteClip150, 1), 1)
        XCTAssertGreaterThan(headroom[3] - headroom[0], 0.14, "White clip 150% must recover >1.0 headroom")
        XCTAssertLessThan(headroom[3], 0.98)

        // 3. Tone Profiles: 0% exact restoration, non-cumulative switching, 100% keeps exposure/color, 50% midway.
        XCTAssertEqual(ScanToneProfile.allCases.count, 6)
        let profileEntry = ScanFinish(exposure: 0.35, midtones: 14.0, contrast: -8.0, warmth: 0.06)
        for profile in ScanToneProfile.allCases {
            XCTAssertEqual(profile.apply(to: profileEntry, strength: 0.0), profileEntry,
                           "\(profile.rawValue) at 0% must restore entry exactly")
            let full = profile.apply(to: profileEntry, strength: 1.0)
            XCTAssertEqual(full.exposure, profileEntry.exposure, accuracy: 1e-9)
            XCTAssertEqual(full.warmth, profileEntry.warmth, accuracy: 1e-9)
            let half = profile.apply(to: profileEntry, strength: 0.5)
            XCTAssertEqual(half.contrast, 0.5 * (profileEntry.contrast + full.contrast), accuracy: 0.51)
        }
        // Switching profiles relative to the same entry is never cumulative
        let firstPick = ScanToneProfile.labHard.apply(to: profileEntry, strength: 1.0)
        let switchedPick = ScanToneProfile.soft.apply(to: profileEntry, strength: 1.0)
        XCTAssertNotEqual(firstPick, switchedPick)
        XCTAssertEqual(ScanToneProfile.soft.apply(to: profileEntry, strength: 0.0), profileEntry)

        // 4. Linked Fade / Glow resolve explicitly into underlying tone parameters.
        let posFade = ScanFinish.resolvingFadeGlow(from: .identity, fade: 60.0, glow: 0.0)
        XCTAssertEqual(posFade.blacks, 6.0, accuracy: 1e-6)
        XCTAssertEqual(posFade.shadow_rolloff, 36.0, accuracy: 1e-6)
        XCTAssertEqual(posFade.black_clip, 0.0, accuracy: 1e-6)

        let negFade = ScanFinish.resolvingFadeGlow(from: .identity, fade: -50.0, glow: 0.0)
        XCTAssertEqual(negFade.black_clip, 2.0, accuracy: 1e-6)
        XCTAssertEqual(negFade.blacks, 0.0, accuracy: 1e-6)

        let posGlow = ScanFinish.resolvingFadeGlow(from: .identity, fade: 0.0, glow: 50.0)
        XCTAssertEqual(posGlow.whites, 96.0, accuracy: 1e-6)
        XCTAssertEqual(posGlow.highlight_rolloff, 33.0, accuracy: 0.51)
        XCTAssertEqual(posGlow.highlights, 10.0, accuracy: 1e-6)

        let negGlow = ScanFinish.resolvingFadeGlow(from: .identity, fade: 0.0, glow: -50.0)
        XCTAssertEqual(negGlow.whites, 100.0, accuracy: 1e-6)
        XCTAssertEqual(negGlow.highlights, -10.0, accuracy: 1e-6)

        XCTAssertEqual(ScanFinish.resolvingFadeGlow(from: profileEntry, fade: 0.0, glow: 0.0), profileEntry)

        // 5. CPU vs Metal parity across all Milestone 2 tonal extremes & all 6 Tone Profiles (<= 2 LSB).
        var m2Cases: [(String, ScanFinish)] = [
            ("extreme-combined", extremeTone),
            ("white-clip-90", ScanFinish(exposure: 0.25, contrast: 35.0, black_clip: 5.0, white_clip: 90.0)),
            ("white-clip-165", ScanFinish(exposure: 0.85, white_clip: 165.0, highlight_rolloff: 75.0)),
            ("fade-glow", ScanFinish.resolvingFadeGlow(from: ScanFinish(exposure: -0.2, contrast: 20), fade: 55, glow: 65)),
        ]
        for profile in ScanToneProfile.allCases {
            m2Cases.append(("profile-\(profile.rawValue)", profile.apply(to: ScanFinish(exposure: 0.2), strength: 0.85)))
        }
        for idx in [e100Index, proviaIndex, portraIndex] {
            let stock = frame.stocks[idx]
            var base = Edit(finish: Finish(grain: 0.75, halation: 0.6, diffusion: 0.8, gate_mm: 36.0, seed: 137),
                            slideView: stock.slide ? "lab_scan" : nil,
                            index: idx, assisted: false)
            base.manual = [.exposure: 0.1]
            for (label, finish) in m2Cases {
                var edit = base
                edit.storeScan(finish)
                let imgCPU = try await cpu.develop(frame, edit)
                let imgGPU = try await gpu.develop(frame, edit)
                let worst = maxChannelDiff(imgCPU, imgGPU)
                XCTAssertLessThanOrEqual(worst, 2, "M2 Metal parity failed for \(stock.id) \(label): worst=\(worst) LSB")
            }
        }

        // 6. Clipping stats & non-destructive clipping overlay verification.
        // Synthetic 4-pixel linear buffer: dark, midtone, red-only high, pure high
        let linearTest: [Float] = [
            0.0005, 0.0005, 0.0005, // low clipped (input & output)
            0.25,   0.25,   0.25,   // midtone
            1.10,   0.40,   0.40,   // R channel high, luma ~ 0.548
            1.20,   1.20,   1.20,   // high clipped (input & output)
        ]
        var statsOut = [Float](repeating: -1, count: 10)
        let clipParams = ScanFinish(black_clip: 5.0, white_clip: 95.0).params28()
        XCTAssertEqual(pad_scan_clipping_stats(linearTest, 4, clipParams, &statsOut), 1)
        // input_low: pixel 0 (y=0.0005 < 0.05) -> 25%; input_high: pixel 3 (y=1.20 > 0.95) -> 25%
        XCTAssertEqual(statsOut[0], 25.0, accuracy: 0.1)
        XCTAssertEqual(statsOut[1], 25.0, accuracy: 0.1)
        // output_low >= 25%, output_high >= 25%, r_high >= 50% (pixels 2 and 3)
        XCTAssertGreaterThanOrEqual(statsOut[2], 25.0 - 0.1)
        XCTAssertGreaterThanOrEqual(statsOut[3], 25.0 - 0.1)
        XCTAssertGreaterThanOrEqual(statsOut[7], 25.0 - 0.1)

        // Output Whites 90% avoids output high clipping even when input white_clip is 95%
        var liftedOut = [Float](repeating: -1, count: 10)
        let floorCeilParams = ScanFinish(black_clip: 5.0, white_clip: 95.0, blacks: 8.0, whites: 90.0).params28()
        XCTAssertEqual(pad_scan_clipping_stats(linearTest, 4, floorCeilParams, &liftedOut), 1)
        XCTAssertEqual(liftedOut[0], 25.0, accuracy: 0.1, "Input low discard still reported separately")
        XCTAssertEqual(liftedOut[1], 25.0, accuracy: 0.1, "Input high discard still reported separately")
        XCTAssertEqual(liftedOut[2], 0.0, accuracy: 0.1, "Output Blacks floor prevents output low clipping")
        XCTAssertEqual(liftedOut[3], 0.0, accuracy: 0.1, "Output Whites ceiling prevents output high clipping")

        // Darkroom.scanClippingStats on real frame & non-destructive overlay on CGImage copy
        var clipEdit = Edit(slideView: "lab_scan", index: e100Index, assisted: false)
        clipEdit.storeScan(ScanFinish(exposure: 1.5, black_clip: 6.0, white_clip: 88.0))
        let liveStats = try await cpu.scanClippingStats(frame, clipEdit, scan: clipEdit.activeScan)
        XCTAssertTrue(liveStats.input_low_pct >= 0 && liveStats.input_low_pct <= 100)
        XCTAssertTrue(liveStats.input_high_pct >= 0 && liveStats.input_high_pct <= 100)
        XCTAssertTrue(liveStats.output_low_pct >= 0 && liveStats.output_high_pct >= 0)

        let baseImage = try await cpu.develop(frame, clipEdit)
        let beforePixels = readPixels16(baseImage)
        let overlaid = try XCTUnwrap(ScanClippingOverlay.apply(to: baseImage))
        let afterSourcePixels = readPixels16(baseImage)
        XCTAssertEqual(beforePixels, afterSourcePixels, "Clipping overlay must NEVER mutate source or export pixels")
        XCTAssertEqual(overlaid.width, baseImage.width)
        XCTAssertEqual(overlaid.height, baseImage.height)

        // Direct pixel-level overlay threshold check (<=131 blue, >=65404 coral-red, midtones unchanged)
        var px: [UInt16] = [
            0, 0, 0, 65535,
            131, 20000, 20000, 65535,
            132, 32768, 65403, 65535,
            65404, 20000, 20000, 65535,
            65535, 65535, 65535, 65535,
        ]
        pad_scan_clipping_overlay(&px, 5)
        XCTAssertEqual(px[2], 65535); XCTAssertGreaterThan(px[2], px[0])       // pixel 0 blue
        XCTAssertEqual(px[6], 65535); XCTAssertGreaterThan(px[6], px[4])       // pixel 1 blue
        XCTAssertEqual(Array(px[8..<12]), [132, 32768, 65403, 65535])          // pixel 2 untouched
        XCTAssertEqual(px[12], 65535); XCTAssertGreaterThan(px[12], px[14])    // pixel 3 coral-red
        XCTAssertEqual(px[16], 65535); XCTAssertGreaterThan(px[16], px[18])    // pixel 4 coral-red
    }

    func testScanMilestone3SlideColor() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)
        let ids = frame.stocks.map(\.id)

        func readPixels16(_ img: CGImage) -> [UInt16] {
            let w = img.width, h = img.height
            var buf = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            buf.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16,
                                       bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.interpolationQuality = .none
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let bufA = readPixels16(a)
            let bufB = readPixels16(b)
            var worst = 0
            for i in 0..<(a.width * a.height) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        let m3Color = ScanFinish(
            exposure: 0.15, midtones: 10.0, contrast: 12.0,
            warmth: -0.16, tint: 0.09, saturation: 124.0,
            shadows_warmth: 0.24, shadows_tint: -0.07,
            midtones_warmth: -0.05, midtones_tint: 0.04,
            highlights_warmth: -0.14, highlights_tint: 0.03,
            shadow_end: 0.34, highlight_start: 0.66, feather: 0.12
        )

        // 1. All 11 reversal stocks with M3 Color controls + CPU vs Metal parity (<= 2 LSB) + recipe round-trip.
        let reversalIDs = [
            "ektachrome100", "provia100f", "velvia100", "kodachrome64", "velvia50",
            "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200",
        ]
        for stockID in reversalIDs {
            let idx = try XCTUnwrap(ids.firstIndex(of: stockID), "Missing reversal stock \(stockID)")
            var base = Edit(finish: Finish(grain: 0.8, halation: 0.65, diffusion: 0.9, gate_mm: 36.0, seed: 137),
                            slideView: "lab_scan", index: idx, assisted: false)
            base.manual = [.exposure: 0.10, .warmth: 0.03]
            var adjusted = base
            adjusted.storeScan(m3Color)
            let baseCPU = try await cpu.develop(frame, base)
            let colorCPU = try await cpu.develop(frame, adjusted)
            let colorGPU = try await gpu.develop(frame, adjusted)
            let worst = maxChannelDiff(colorCPU, colorGPU)
            XCTAssertLessThanOrEqual(worst, 2, "M3 Metal parity failed for \(stockID): worst=\(worst) LSB")
            XCTAssertGreaterThan(meanAbsDiff(baseCPU, colorCPU), 150.0, "M3 color had no effect on \(stockID)")

            // Recipe v2 round-trip preserves all 12 Color controls.
            let recipe = Recipe(frame, edit: adjusted, decision: Decision())
            XCTAssertEqual(recipe.schema, ScanFinish.schemaV2)
            let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
            let replayed = try decoded.replay(on: frame)
            XCTAssertEqual(replayed.activeScan, m3Color, "M3 recipe round-trip failed for \(stockID)")
        }

        // 2. Stock Lab virtual slide with M3 Color controls + CPU vs Metal parity (<= 2 LSB).
        let e100Index = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let e100Stock = frame.stocks[e100Index]
        let virtualSlide = VirtualStock(
            name: "M3 Slide Draft",
            parent: e100Stock.parent,
            revision: e100Stock.revision,
            renderer: e100Stock.model,
            transform: Catalog.shared.transform,
            changes: ["r.shift": 0.12, "g.contrast": 4.0, "b.dye": -4.0]
        )
        XCTAssertTrue(virtualSlide.valid(for: e100Stock))
        var virtEdit = Edit(finish: Finish(grain: 0.7, halation: 0.5, diffusion: 0.6, gate_mm: 36.0, seed: 137),
                            slideView: "lab_scan", virtual: virtualSlide, index: e100Index, assisted: false)
        let virtBaseCPU = try await cpu.develop(frame, virtEdit)
        virtEdit.storeScan(m3Color)
        let virtCPU = try await cpu.develop(frame, virtEdit)
        let virtGPU = try await gpu.develop(frame, virtEdit)
        XCTAssertLessThanOrEqual(maxChannelDiff(virtCPU, virtGPU), 2, "M3 Metal parity failed on Stock Lab virtual slide")
        XCTAssertGreaterThan(meanAbsDiff(virtBaseCPU, virtCPU), 150.0)
        let virtRecipe = Recipe(frame, edit: virtEdit, decision: Decision())
        let virtReplayed = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(virtRecipe)).replay(on: frame)
        XCTAssertEqual(virtReplayed.activeScan, m3Color)

        // 3. Independent E100 .fcv variant (when bundled) with M3 Color controls + pre-gamut sampler/suggester.
        let releasedE100 = Edit(slideView: "lab_scan", index: e100Index, assisted: false)
        if let variantID = releasedE100.versions.experiments.compactMap(\.variant).first {
            let varBase = Edit(finish: Finish(grain: 0.6, halation: 0.5, diffusion: 0.5, gate_mm: 36.0, seed: 137),
                               slideView: "lab_scan", stockVariant: variantID, index: e100Index, assisted: false)
            var varColor = varBase
            varColor.storeScan(m3Color)
            let vBaseImg = try await cpu.develop(frame, varBase)
            let vColorProof = try await cpu.develop(frame, varColor)
            let vColorNative = try await cpu.develop(frame, varColor, resolution: .native)
            XCTAssertGreaterThan(meanAbsDiff(vBaseImg, vColorProof), 150.0, "M3 color had no effect on .fcv variant")
            XCTAssertLessThanOrEqual(maxChannelDiff(vColorProof, vColorNative), 2, ".fcv variant proof vs native mismatch")

            // Lightbox ignores scan on .fcv variant too.
            var varLightboxBase = varBase
            varLightboxBase.slideView = "lightbox"
            var varLightboxWithScan = varLightboxBase
            varLightboxWithScan.scan = m3Color
            XCTAssertNil(varLightboxWithScan.activeScan)
            let lbA = try await cpu.develop(frame, varLightboxBase)
            let lbB = try await cpu.develop(frame, varLightboxWithScan)
            XCTAssertEqual(maxChannelDiff(lbA, lbB), 0)

            // Pre-gamut sampleNeutral & suggestBalance succeed on .fcv variant.
            let vSample = try await cpu.sampleNeutral(frame, varBase, x: 0.5, y: 0.5)
            XCTAssertGreaterThan(vSample.box.width, 0)
            let vSuggest = try await cpu.suggestBalance(frame, varBase)
            XCTAssertEqual(vSuggest.candidates.count, 4)
        }

        // 4. Shadow cyan cast correction preserves warm highlight sunset; tonal weights sum to 1 & order-independent.
        var castPixels: [Float] = [
            0.030, 0.048, 0.062, // dark shadow with cool cyan cast (B >> R)
            0.860, 0.560, 0.240, // bright warm sunset highlight (R >> B)
        ]
        let beforeRatioShadow = castPixels[2] / castPixels[0]
        let beforeSunsetR = castPixels[3], beforeSunsetG = castPixels[4], beforeSunsetB = castPixels[5]
        let shadowFix = ScanFinish(shadows_warmth: 0.45, shadows_tint: 0.08,
                                   shadow_end: 0.30, highlight_start: 0.65, feather: 0.10)
        var shadowFixParams = shadowFix.params28()
        XCTAssertEqual(pad_scan_apply_linear(&castPixels, 2, 1, &shadowFixParams, 0), 1)
        let afterRatioShadow = castPixels[2] / castPixels[0]
        XCTAssertLessThan(abs(afterRatioShadow - 1.0), abs(beforeRatioShadow - 1.0) * 0.70,
                          "Shadow warming must reduce cyan cast in shadows")
        XCTAssertEqual(castPixels[3], beforeSunsetR, accuracy: 0.005, "Shadow fix must preserve warm highlight R")
        XCTAssertEqual(castPixels[4], beforeSunsetG, accuracy: 0.005, "Shadow fix must preserve warm highlight G")
        XCTAssertEqual(castPixels[5], beforeSunsetB, accuracy: 0.005, "Shadow fix must preserve warm highlight B")

        // Tonal weights sum to 1.0 everywhere and stay non-negative, including tight/overlapping feather settings.
        let weightConfigs = [
            ScanFinish(shadow_end: 0.30, highlight_start: 0.70, feather: 0.15),
            ScanFinish(shadow_end: 0.45, highlight_start: 0.50, feather: 0.35),
            ScanFinish(shadow_end: 0.10, highlight_start: 0.90, feather: 0.02),
        ]
        for cfg in weightConfigs {
            for i in 0...100 {
                let y = Double(i) / 100.0
                let w = ScanMath.tonalWeights(y: y, cfg)
                XCTAssertGreaterThanOrEqual(w.shadows, -1e-12)
                XCTAssertGreaterThanOrEqual(w.midtones, -1e-12)
                XCTAssertGreaterThanOrEqual(w.highlights, -1e-12)
                XCTAssertEqual(w.shadows + w.midtones + w.highlights, 1.0, accuracy: 1e-12)
            }
        }
        // Order independence of 3-way tonal color assignments
        var orderA = ScanFinish()
        orderA.set(0.20, for: .shadowsWarmth); orderA.set(-0.08, for: .midtonesWarmth); orderA.set(0.15, for: .highlightsTint)
        var orderB = ScanFinish()
        orderB.set(0.15, for: .highlightsTint); orderB.set(0.20, for: .shadowsWarmth); orderB.set(-0.08, for: .midtonesWarmth)
        XCTAssertEqual(orderA, orderB)
        var pxA: [Float] = [0.05, 0.08, 0.11, 0.30, 0.25, 0.20, 0.75, 0.65, 0.55]
        var pxB = pxA
        XCTAssertEqual(pad_scan_apply_linear(&pxA, 3, 1, orderA.params28(), 1), 1)
        XCTAssertEqual(pad_scan_apply_linear(&pxB, 3, 1, orderB.params28(), 1), 1)
        XCTAssertEqual(pxA, pxB)

        // 5. 0% saturation grayscale & neutral ramp neutrality under high saturation.
        var colored: [Float] = [0.70, 0.22, 0.10, 0.15, 0.65, 0.25, 0.12, 0.28, 0.78]
        XCTAssertEqual(pad_scan_apply_linear(&colored, 3, 1, ScanFinish(saturation: 0.0).params28(), 1), 1)
        for i in 0..<3 {
            XCTAssertEqual(colored[3 * i], colored[3 * i + 1], accuracy: 1e-6, "0% saturation must be grayscale")
            XCTAssertEqual(colored[3 * i + 1], colored[3 * i + 2], accuracy: 1e-6, "0% saturation must be grayscale")
        }
        var neutralRamp = [Float](repeating: 0, count: 65 * 3)
        for i in 0..<65 {
            let v = Float(i) / 64.0
            neutralRamp[3 * i] = v; neutralRamp[3 * i + 1] = v; neutralRamp[3 * i + 2] = v
        }
        XCTAssertEqual(pad_scan_apply_linear(&neutralRamp, 65, 1, ScanFinish(saturation: 200.0).params28(), 1), 1)
        for i in 0..<65 {
            XCTAssertEqual(neutralRamp[3 * i], neutralRamp[3 * i + 1], accuracy: 1e-6, "Neutral ramp must stay neutral at 200% sat")
            XCTAssertEqual(neutralRamp[3 * i + 1], neutralRamp[3 * i + 2], accuracy: 1e-6, "Neutral ramp must stay neutral at 200% sat")
        }

        // 6. Neutral sampler convergence, dark/clipped/tiny/NaN rejection, and limited clamping.
        func makeUniform(_ w: Int, _ h: Int, _ r: Float, _ g: Float, _ b: Float) -> [Float] {
            var buf = [Float](repeating: 0, count: w * h * 3)
            for i in 0..<(w * h) { buf[3 * i] = r; buf[3 * i + 1] = g; buf[3 * i + 2] = b }
            return buf
        }
        var out11 = [Float](repeating: 0, count: 11)
        var st: Int32 = -1
        let castBuf = makeUniform(64, 64, 0.26, 0.32, 0.36)
        XCTAssertEqual(pad_scan_sample_neutral(castBuf, 64, 64, 0.5, 0.5, 0.05, &out11, &st), 1)
        XCTAssertEqual(st, 0)
        XCTAssertEqual(out11[6], 0.0, accuracy: 1e-6) // within safe limits (reqW ~ +0.47, reqT ~ +0.06)
        let fullW = Double(out11[2]), fullT = Double(out11[3])
        let halfW = Double(out11[4]), halfT = Double(out11[5])
        XCTAssertEqual(halfW, (0.5 * Double(out11[0]) * 100.0).rounded() / 100.0, accuracy: 0.02)
        // Applying Full neutral solution converges sampled RGB to neutral!
        var solvedPx: [Float] = [0.26, 0.32, 0.36]
        XCTAssertEqual(pad_scan_apply_linear(&solvedPx, 1, 1, ScanFinish(warmth: fullW, tint: fullT).params28(), 0), 1)
        XCTAssertEqual(solvedPx[0], solvedPx[1], accuracy: 0.005, "Neutral sampler Full solution must converge R==G")
        XCTAssertEqual(solvedPx[1], solvedPx[2], accuracy: 0.005, "Neutral sampler Full solution must converge G==B")
        // Half solution moves partway toward neutral
        var halfPx: [Float] = [0.26, 0.32, 0.36]
        XCTAssertEqual(pad_scan_apply_linear(&halfPx, 1, 1, ScanFinish(warmth: halfW, tint: halfT).params28(), 0), 1)
        XCTAssertLessThan(abs(halfPx[2] - halfPx[0]), abs(Float(0.36) - Float(0.26)) * 0.7)
        XCTAssertGreaterThan(abs(halfPx[2] - halfPx[0]), abs(solvedPx[2] - solvedPx[0]))

        // Rejection cases: too_small (1), non_finite (2), too_dark (3), clipped (4)
        let tinyBuf = makeUniform(3, 3, 0.25, 0.25, 0.25)
        XCTAssertEqual(pad_scan_sample_neutral(tinyBuf, 3, 3, 0.5, 0.5, 0.025, &out11, &st), 1)
        XCTAssertEqual(st, 1)
        var nanBuf = makeUniform(64, 64, 0.25, 0.25, 0.25)
        nanBuf[(32 * 64 + 32) * 3] = .nan
        XCTAssertEqual(pad_scan_sample_neutral(nanBuf, 64, 64, 0.5, 0.5, 0.05, &out11, &st), 1)
        XCTAssertEqual(st, 2)
        let darkBuf = makeUniform(64, 64, 0.004, 0.006, 0.008)
        XCTAssertEqual(pad_scan_sample_neutral(darkBuf, 64, 64, 0.5, 0.5, 0.05, &out11, &st), 1)
        XCTAssertEqual(st, 3)
        let clipBuf = makeUniform(64, 64, 0.98, 0.97, 0.99)
        XCTAssertEqual(pad_scan_sample_neutral(clipBuf, 64, 64, 0.5, 0.5, 0.05, &out11, &st), 1)
        XCTAssertEqual(st, 4)
        // Limited clamping on extreme cast
        let extremeBuf = makeUniform(64, 64, 0.05, 0.30, 0.45)
        XCTAssertEqual(pad_scan_sample_neutral(extremeBuf, 64, 64, 0.5, 0.5, 0.05, &out11, &st), 1)
        XCTAssertEqual(st, 0)
        XCTAssertEqual(out11[6], 1.0, accuracy: 1e-6, "Extreme cast must flag limited correction")
        XCTAssertLessThanOrEqual(abs(Double(out11[2])), 0.60 + 1e-6)
        XCTAssertLessThanOrEqual(abs(Double(out11[3])), 0.45 + 1e-6)

        // 7. Suggested Balance: clean uniform cast vs withholding on mixed & sunset light.
        var out6 = [Float](repeating: 0, count: 6)
        var wh: Int32 = -1
        let mildBuf = makeUniform(128, 96, 0.22, 0.25, 0.28)
        XCTAssertEqual(pad_scan_suggest_balance(mildBuf, 128, 96, &out6, &wh), 1)
        XCTAssertEqual(wh, 0, "Uniform mild cast should yield Neutral suggestion")
        XCTAssertGreaterThan(out6[0], 0.15, "Cool cast must suggest positive warming")
        XCTAssertGreaterThan(out6[5], 0.5, "Uniform scene should have high confidence")

        // Mixed illumination (left warm, right cool, both < 0.45 chroma) -> withheld code 2
        var mixedBuf = [Float](repeating: 0, count: 128 * 96 * 3)
        for y in 0..<96 {
            for x in 0..<128 {
                let i = (y * 128 + x) * 3
                if x < 64 { mixedBuf[i] = 0.29; mixedBuf[i + 1] = 0.26; mixedBuf[i + 2] = 0.23 }
                else { mixedBuf[i] = 0.23; mixedBuf[i + 1] = 0.26; mixedBuf[i + 2] = 0.29 }
            }
        }
        XCTAssertEqual(pad_scan_suggest_balance(mixedBuf, 128, 96, &out6, &wh), 1)
        XCTAssertEqual(wh, 2, "Mixed warm/cool illumination must withhold Neutral")
        XCTAssertEqual(out6[2], 0.08, accuracy: 1e-5)
        XCTAssertEqual(out6[3], -0.08, accuracy: 1e-5)

        // Strong sunset colored light -> withheld code 1 (insufficient low-chroma neutrals)
        let sunsetBuf = makeUniform(128, 96, 0.55, 0.22, 0.08)
        XCTAssertEqual(pad_scan_suggest_balance(sunsetBuf, 128, 96, &out6, &wh), 1)
        XCTAssertNotEqual(wh, 0, "Strong sunset light must withhold Neutral")

        // Darkroom.sampleNeutral & suggestBalance preserve subject mark, Lab Tech switch, and frozen decision.
        let fixedDecision = Decision(delta: ["film_ev": 0.15], reason: "Fixed", status: "apply", source: "user")
        let labEdit = Edit(crop: [0.1, 0.1, 0.8, 0.8], subject: [0.25, 0.25, 0.3, 0.3],
                           slideView: "lab_scan", frozen: fixedDecision, index: e100Index, assisted: true)
        let beforeKey = MeterKey(frame, labEdit)
        let realSample = try await cpu.sampleNeutral(frame, labEdit, x: 0.5, y: 0.5)
        let realSuggest = try await cpu.suggestBalance(frame, labEdit)
        XCTAssertEqual(MeterKey(frame, labEdit), beforeKey)
        XCTAssertEqual(labEdit.subject, [0.25, 0.25, 0.3, 0.3])
        XCTAssertTrue(labEdit.assisted)
        XCTAssertEqual(labEdit.frozen, fixedDecision)
        XCTAssertGreaterThan(realSample.box.width, 0)
        XCTAssertEqual(realSuggest.candidates.map(\.id), ["original", "neutral", "warmer", "cooler"])

        // 8. All 4 Color Treatments: 0% exact entry restoration, non-cumulative, independent of Tone strength.
        XCTAssertEqual(ScanColorTreatment.allCases.count, 4)
        let colorEntry = ScanFinish(exposure: 0.25, contrast: 22.0, shadows: -12.0,
                                    warmth: -0.08, tint: 0.04, saturation: 92.0)
        for treatment in ScanColorTreatment.allCases {
            XCTAssertEqual(treatment.apply(to: colorEntry, strength: 0.0), colorEntry,
                           "\(treatment.rawValue) at 0% must restore entry exactly")
            let full = treatment.apply(to: colorEntry, strength: 1.0)
            // Tone fields untouched
            XCTAssertEqual(full.exposure, colorEntry.exposure, accuracy: 1e-9)
            XCTAssertEqual(full.contrast, colorEntry.contrast, accuracy: 1e-9)
            XCTAssertEqual(full.shadows, colorEntry.shadows, accuracy: 1e-9)
            let half = treatment.apply(to: colorEntry, strength: 0.5)
            XCTAssertEqual(half.saturation, 0.5 * (colorEntry.saturation + full.saturation), accuracy: 1.01)
        }
        // Independence of Tone Profile strength & Color Treatment strength:
        let toneApplied = ScanToneProfile.cinematicRich.apply(to: colorEntry, strength: 0.80)
        let bothApplied = ScanColorTreatment.warmPortrait.apply(to: toneApplied, strength: 0.60)
        // Re-evaluating Tone strength onto bothApplied keeps Color Treatment intact:
        let toneChangedRaw = ScanToneProfile.cinematicRich.apply(to: colorEntry, strength: 0.30)
        var mergedTone = bothApplied
        for c in ScanControl.toneFields where c != .exposure { mergedTone.set(toneChangedRaw.value(for: c), for: c) }
        for c in ScanControl.colorFields {
            XCTAssertEqual(mergedTone.value(for: c), bothApplied.value(for: c), accuracy: 1e-9,
                           "Changing Tone Profile strength must not alter Color Treatment")
        }
        // Restoring Color Treatment to 0% onto mergedTone keeps Tone Profile at 30%:
        let colorZeroRaw = ScanColorTreatment.warmPortrait.apply(to: toneApplied, strength: 0.0)
        var mergedColorZero = mergedTone
        for c in ScanControl.colorFields { mergedColorZero.set(colorZeroRaw.value(for: c), for: c) }
        for c in ScanControl.toneFields {
            XCTAssertEqual(mergedColorZero.value(for: c), mergedTone.value(for: c), accuracy: 1e-9,
                           "Changing Color Treatment strength must not alter Tone Profile")
        }
        for c in ScanControl.colorFields {
            XCTAssertEqual(mergedColorZero.value(for: c), colorEntry.value(for: c), accuracy: 1e-9)
        }

        // 9. Linked R-C, G-M, B-Y readouts & non-destructive Tonal Mask overlay.
        let rd = ScanMath.linkedColorReadouts(warmth: 0.20, tint: -0.10)
        XCTAssertEqual(rd.redCyan, 0.5 * 0.20 + 0.35 * (-0.10), accuracy: 1e-12)
        XCTAssertEqual(rd.greenMagenta, 0.65 * (-0.10), accuracy: 1e-12)
        XCTAssertEqual(rd.blueYellow, -0.5 * 0.20 + 0.35 * (-0.10), accuracy: 1e-12)

        var maskEdit = Edit(slideView: "lab_scan", index: e100Index, assisted: false)
        maskEdit.storeScan(m3Color)
        let sourceImg = try await cpu.develop(frame, maskEdit)
        let beforeMaskPx = readPixels16(sourceImg)
        for zone in ["all", "shadows", "midtones", "highlights"] {
            let masked = try XCTUnwrap(ScanTonalMaskOverlay.apply(to: sourceImg, finish: m3Color, zone: zone))
            XCTAssertEqual(masked.width, sourceImg.width)
            XCTAssertEqual(masked.height, sourceImg.height)
            XCTAssertGreaterThan(meanAbsDiff(sourceImg, masked), 500.0, "Tonal mask \(zone) should visually paint display copy")
        }
        let afterMaskPx = readPixels16(sourceImg)
        XCTAssertEqual(beforeMaskPx, afterMaskPx, "Tonal mask preview must NEVER mutate cached/exported pixels")
    }

    func testScanFadeGlowKeepsInterveningEditsOnChangeAndReset() {
        let entry = ScanFinish(highlights: 8, blacks: 7, whites: 95)
        var current = ScanFinish.resolvingFadeGlow(from: entry, fade: -45, glow: 60)
        current.warmth = 0.4
        current.sharpen_amount = 0.6
        current.exposure = -0.3
        var expected = entry
        expected.warmth = current.warmth
        expected.sharpen_amount = current.sharpen_amount
        expected.exposure = current.exposure
        let changed = ScanDeck.resolveFadeGlow(from: entry, onto: current, fade: 20, glow: -10)
        XCTAssertEqual(changed, ScanFinish.resolvingFadeGlow(from: expected, fade: 20, glow: -10))
        XCTAssertEqual(ScanDeck.resolveFadeGlow(from: entry, onto: changed, fade: 0, glow: 0), expected)
    }

    func testBlackAndWhitePrintControl() async throws {
        let frame = try await fixture()
        let session = Session(frame, savedData: nil)
        let negative = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "negative" })
        let bw = try XCTUnwrap(frame.stocks.firstIndex { $0.isBW })
        session.update { $0.selectStock(negative) }
        session.activate(.tint)
        session.update {
            $0.selectStock(bw)
            $0.manual = [.exposure: 0.75]
        }
        session.selectStage(.output)
        XCTAssertEqual(session.axis, .paper)
        session.activate(.paper)
        XCTAssertEqual(session.editingStage, .output)
        session.nudge(0.25)
        XCTAssertEqual(session.edit.offset(.paper), 0.25)
        XCTAssertEqual(session.edit.offset(.exposure), 0.75)
        session.undo()
        XCTAssertEqual(session.edit.offset(.paper), 0)
    }

    func testEditingStagesPreserveRecipeOutputAndUndo() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let session = Session(frame, savedData: nil)
        let ids = frame.stocks.map(\.id)
        let portra = try XCTUnwrap(ids.firstIndex(of: "negative"))
        let e100 = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let instant = try XCTUnwrap(ids.firstIndex(of: "fp100c"))
        let finish = ScanFinish(exposure: 0.25, midtones: 10)
        session.update {
            $0.selectStock(portra)
            $0.assisted = false
            $0.manual = [.exposure: 0.75, .paper: -0.4, .warmth: 0.08, .tint: -0.01]
            $0.storeScan(finish)
        }
        let initial = session.edit
        let before = try await cpu.develop(frame, initial)
        XCTAssertEqual(session.stageControls, [.exposure])
        session.preview(1.0)
        session.selectStage(.output)
        XCTAssertNil(session.audition)
        XCTAssertEqual(session.stageControls, [.paper, .warmth, .tint])
        XCTAssertEqual(session.current, -0.4)
        XCTAssertEqual(session.title(for: session.axis), "Print Exposure")
        session.activate(.warmth)
        session.selectStage(.develop)
        XCTAssertEqual(session.axis, .exposure)
        XCTAssertEqual(session.current, 0.75)
        session.selectStage(.output)
        XCTAssertEqual(session.axis, .warmth)
        session.chooseOutput(.endura)
        XCTAssertEqual(session.edit, initial)
        session.chooseOutput(.labScanM)
        XCTAssertEqual(session.title(for: .paper), "Scan Balance")
        XCTAssertEqual(session.edit.manual, initial.manual)
        XCTAssertNil(session.edit.activeScan)
        session.undo()
        XCTAssertEqual(session.edit, initial)
        session.chooseOutput(.kodak2383)
        XCTAssertEqual(session.title(for: .paper), "Printer Exposure")
        session.chooseOutput(.endura)
        session.selectStage(.develop)
        XCTAssertEqual(session.edit, initial)
        let after = try await cpu.develop(frame, session.edit)
        XCTAssertEqual(meanAbsDiff(before, after), 0)
        let original = session.edit
        session.selectStage(.output)
        let urls = try await cpu.export(frame, session.edit, format: .tiff, sidecar: true)
        let replay = try await cpu.readRecipe(urls[1], for: frame)
        XCTAssertEqual(original.activeScan, replay.activeScan)
        let replayImage = try await cpu.develop(frame, replay)
        XCTAssertEqual(meanAbsDiff(before, replayImage), 0)

        session.update { $0.selectStock(e100) }
        session.chooseSlideView(lightbox: false)
        session.applyScanDraft(finish)
        session.selectStage(.output)
        XCTAssertTrue(session.stageControls.isEmpty)
        let lab = session.edit
        let reference = session.slidePreview(lightbox: true)
        XCTAssertNil(reference.activeScan)
        XCTAssertEqual(session.edit, lab)
        session.chooseSlideView(lightbox: true)
        XCTAssertEqual(session.edit, reference)
        XCTAssertEqual(session.slidePreview(lightbox: false).activeScan, finish)
        session.chooseSlideView(lightbox: false)
        XCTAssertEqual(session.edit.activeScan, finish)
        session.activate(.warmth)
        XCTAssertEqual(session.editingStage, .develop)
        XCTAssertEqual(session.stageControls, [.warmth, .tint])
        session.selectStage(.output)
        session.update { $0.selectStock(instant) }
        XCTAssertEqual(session.editingStage, .develop)
        session.selectStage(.output)
        XCTAssertEqual(session.editingStage, .develop)
        let neutral = try XCTUnwrap(ids.firstIndex(of: "neutral"))
        session.update { $0.selectStock(neutral) }
        XCTAssertEqual(session.title(for: .exposure), "Exposure")
    }

    func testAdvancedSlideFilmCalibration() async throws {
        let frame = try await fixture()
        let ids = frame.stocks.map(\.id)
        let e100 = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let instant = try XCTUnwrap(ids.firstIndex(of: "fp100c"))
        var saved = Edit(index: e100, assisted: false)
        saved.manual = [.exposure: 0.5, .tint: -0.08]
        saved.slideView = "lab_scan"
        saved.storeScan(ScanFinish(exposure: 0.25))
        let session = Session(frame, savedData: try JSONEncoder().encode(saved))
        let original = session.edit
        let cpu = Darkroom(backend: .cpu)
        let before = try await cpu.develop(frame, original)
        XCTAssertTrue(session.hasFilmCalibration)
        XCTAssertEqual(session.stageControls, [.exposure])
        session.openFilmCalibration()
        XCTAssertEqual(session.axis, .tint)
        XCTAssertEqual(session.current, -0.08)
        XCTAssertEqual(session.stageControls, [.warmth, .tint])
        XCTAssertEqual(session.choices.count, 5)
        session.preview(0.1)
        session.activate(.exposure)
        XCTAssertNil(session.audition)
        XCTAssertFalse(session.canUndo)
        XCTAssertEqual(session.edit, original)
        session.openFilmCalibration()
        session.activate(.warmth)
        session.nudge(0.10)
        session.pin(.warmth)
        XCTAssertTrue(session.edit.pins.contains(.warmth))
        XCTAssertEqual(session.current, 0.10)
        session.selectStage(.output)
        XCTAssertFalse(session.calibratingFilm)
        XCTAssertTrue(session.stageControls.isEmpty)
        XCTAssertEqual(session.edit.activeScan, original.activeScan)
        session.selectStage(.develop)
        XCTAssertEqual(session.stageControls, [.exposure])
        XCTAssertEqual(session.current, 0.5)
        session.undo()
        session.undo()
        XCTAssertEqual(session.edit, original)
        let after = try await cpu.develop(frame, session.edit)
        XCTAssertEqual(meanAbsDiff(before, after), 0)
        let export = try await cpu.export(frame, session.edit, format: .tiff, sidecar: true)
        let replay = try await cpu.readRecipe(export[1], for: frame)
        XCTAssertEqual(replay.offset(.tint), -0.08)
        let replayImage = try await cpu.develop(frame, replay)
        XCTAssertEqual(meanAbsDiff(before, replayImage), 0)
        session.update { $0.manual[.tint] = 0 }
        XCTAssertFalse(session.hasFilmCalibration)
        session.pin(.warmth)
        XCTAssertTrue(session.hasFilmCalibration)
        session.update { $0.selectStock(instant) }
        session.activate(.tint)
        XCTAssertEqual(session.stageControls, [.exposure, .warmth, .tint])
        session.update { $0.selectStock(e100) }
        XCTAssertEqual(session.stageControls, [.exposure])
    }

    func testScanAppliesAllPaperDraftsInOneUndoStep() async throws {
        let frame = try await fixture()
        let session = Session(frame, savedData: nil)
        let portra = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "negative" })
        let otherKey = ScanSupport.outputKey(stockKey: "cinestill800t:area", outputID: "endura")
        let original = ScanFinish(exposure: 0.25)
        let crystal = ScanFinish(midtones: 18)
        let print = ScanFinish(contrast: -12)
        session.update {
            $0.selectStock(portra)
            $0.assisted = false
            $0.storeScan(original)
            $0.scans[otherKey] = original
        }
        let before = session.edit
        // Clear Endura, adjust two other papers and apply while viewing Kodak 2383.
        let drafts = ["crystal_archive": crystal, "kodak_2383": print]
        var visible = before
        visible.paper = "kodak_2383"
        visible.scan = print
        let snapshot = ScanDeck.scanSnapshot(visible, outputDrafts: drafts)
        let proof = try ProofCoding.decodeEdit(ProofCoding.encodeEdit(snapshot))
        XCTAssertEqual(session.edit, before)
        session.applyScanDraft(print, outputPaper: "kodak_2383", outputDrafts: drafts)
        let applied = session.edit
        XCTAssertEqual(proof, applied, "Proof and Apply must preserve the same paper finishes and resets")
        XCTAssertEqual(applied.activeScan, print)
        XCTAssertEqual(applied.scans[otherKey], original)
        session.undo()
        XCTAssertEqual(session.edit, before)
        session.redo()
        XCTAssertEqual(session.edit, applied)

        let reopened = Session(frame, savedData: try JSONEncoder().encode(applied))
        reopened.update { $0.paper = "crystal_archive" }
        XCTAssertEqual(reopened.edit.activeScan, crystal)
        reopened.update { $0.paper = nil }
        XCTAssertNil(reopened.edit.activeScan)
        reopened.update { $0.paper = "kodak_2383" }
        XCTAssertEqual(reopened.edit.activeScan, print)
    }

    func testScanMilestone4NegativeOutputsAndDye() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)
        let ids = frame.stocks.map(\.id)
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))
        let csIndex = try XCTUnwrap(ids.firstIndex(of: "cinestill800t"))
        let aeroIndex = try XCTUnwrap(ids.firstIndex(of: "aerocolor125"))

        func readPixels16(_ img: CGImage) -> [UInt16] {
            let w = img.width, h = img.height
            var buf = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            buf.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16,
                                       bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.interpolationQuality = .none
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let bufA = readPixels16(a)
            let bufB = readPixels16(b)
            var worst = 0
            for i in 0..<(a.width * a.height) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        let m4Scan = ScanFinish(
            exposure: 0.22, midtones: 14.0, contrast: 16.0, shadows: 12.0, highlights: -14.0,
            blacks: 1.5, whites: 97.5, shadow_rolloff: 18.0, highlight_rolloff: 26.0,
            warmth: -0.10, tint: 0.05, saturation: 112.0,
            shadows_warmth: 0.14, shadows_tint: -0.04,
            highlights_warmth: -0.08, highlights_tint: 0.03
        )
        let fixedFinish = Finish(grain: 0.85, halation: 0.65, diffusion: 0.9, gate_mm: 36.0, seed: 211)
        let fixedDecision = Decision(
            delta: ["film_ev": 0.18, "print_ev": -0.22, "warmth": 0.03, "tint": -0.01],
            reason: "Frozen Lab Tech for 4-output comparison",
            status: "apply",
            source: "scene"
        )
        let portraStock = frame.stocks[portraIndex]
        let virtualNeg = VirtualStock(
            name: "M4 Virtual Negative",
            parent: portraStock.parent,
            revision: portraStock.revision,
            renderer: portraStock.model,
            transform: Catalog.shared.transform,
            changes: ["r.shift": 0.12, "g.contrast": 4.0, "b.dye": -5.0, "interaction": 0.06]
        )
        XCTAssertTrue(virtualNeg.valid(for: portraStock))
        XCTAssertTrue(frame.stocks[csIndex].tungsten == true)
        XCTAssertEqual(frame.stocks[aeroIndex].defaultPaper, "lab_scan_m")

        // 1. All 4 negative outputs with fixed development/grain/Lab Tech totals + CPU vs Metal parity (<= 2 LSB)
        // on Portra 400, CineStill 800T (tungsten), Aerocolor 125, and a virtual negative.
        let targets: [(String, Int, VirtualStock?, NegativeOutputCode)] = [
            ("portra400", portraIndex, nil, .endura),
            ("cinestill800t", csIndex, nil, .endura),
            ("aerocolor125", aeroIndex, nil, .labScanM),
            ("virtual-portra400", portraIndex, virtualNeg, .endura),
        ]
        for (label, idx, virt, expectedNative) in targets {
            var edit = Edit(
                crop: [0.08, 0.08, 0.84, 0.84],
                finish: fixedFinish,
                virtual: virt,
                frozen: fixedDecision,
                index: idx,
                assisted: true
            )
            edit.manual = [.exposure: 0.15, .paper: -0.10, .warmth: 0.04, .tint: -0.02]
            edit.pins = [.exposure] // exposure locked; paper uses manual (-0.10) + frozen Lab Tech (-0.22) = -0.32 EV

            let cpuTiles = try await cpu.renderNegativeOutputGrid(
                frame: frame, edit: edit, decision: fixedDecision,
                compareMode: .same, draftScan: m4Scan
            )
            let gpuTiles = try await gpu.renderNegativeOutputGrid(
                frame: frame, edit: edit, decision: fixedDecision,
                compareMode: .same, draftScan: m4Scan
            )
            XCTAssertEqual(cpuTiles.map(\.code), NegativeOutputCode.allCases, label)
            XCTAssertEqual(gpuTiles.map(\.code), NegativeOutputCode.allCases, label)

            for (cTile, gTile) in zip(cpuTiles, gpuTiles) {
                XCTAssertEqual(cTile.isNative, cTile.code == expectedNative, "\(label) native mismatch on \(cTile.code.rawValue)")
                XCTAssertEqual(cTile.printEV, -0.32, accuracy: 1e-9, "\(label) printEV must hold frozen total across \(cTile.code.rawValue)")
                XCTAssertEqual(cTile.appliedScan, m4Scan, "\(label) same-settings mode must apply draftScan")
                let worst = maxChannelDiff(cTile.image, gTile.image)
                XCTAssertLessThanOrEqual(worst, 2, "M4 Metal parity failed for \(label) \(cTile.code.rawValue): worst=\(worst) LSB")

                // Exact agreement with direct develop() using identical frozen decision (proves zero re-metering)
                var direct = edit
                direct.paper = cTile.isNative ? nil : cTile.code.rawValue
                direct.frozen = fixedDecision
                direct.scan = m4Scan
                let directCPU = try await cpu.develop(frame, direct)
                XCTAssertEqual(maxChannelDiff(cTile.image, directCPU), 0, "\(label) \(cTile.code.rawValue) grid tile must match direct frozen develop")
            }

            // Confirm all 4 outputs are visually distinct under fixed development & grain seed
            for i in 0..<cpuTiles.count {
                for j in (i + 1)..<cpuTiles.count {
                    let diff = meanAbsDiff(cpuTiles[i].image, cpuTiles[j].image)
                    XCTAssertGreaterThan(diff, 100.0, "\(label) outputs \(cpuTiles[i].code.rawValue) and \(cpuTiles[j].code.rawValue) should differ")
                }
            }
        }

        // Verify Same settings vs Saved finishes comparison mode semantics
        let finishEndura = ScanFinish(exposure: -0.30, contrast: -12.0, warmth: 0.08)
        let finishCA = ScanFinish(exposure: 0.35, midtones: 22.0, warmth: -0.14, tint: 0.07)
        let finish2383 = ScanFinish(exposure: 0.12, contrast: 28.0, shadows: -10.0, saturation: 118.0)
        let finishScanM = ScanFinish(exposure: -0.15, highlights: -24.0, tint: -0.06)

        var compareEdit = Edit(finish: fixedFinish, paper: "kodak_2383", frozen: fixedDecision, index: portraIndex, assisted: true)
        let stockKey = compareEdit.scanStockKey
        compareEdit.scans[ScanSupport.outputKey(stockKey: stockKey, outputID: "endura")] = finishEndura
        compareEdit.scans[ScanSupport.outputKey(stockKey: stockKey, outputID: "crystal_archive")] = finishCA
        compareEdit.scans[ScanSupport.outputKey(stockKey: stockKey, outputID: "kodak_2383")] = finish2383

        let sameTiles = try await cpu.renderNegativeOutputGrid(
            frame: frame, edit: compareEdit, decision: fixedDecision,
            compareMode: .same, draftScan: finish2383
        )
        let savedTiles = try await cpu.renderNegativeOutputGrid(
            frame: frame, edit: compareEdit, decision: fixedDecision,
            compareMode: .saved, draftScan: finish2383
        )
        XCTAssertEqual(sameTiles.map(\.appliedScan), [finish2383, finish2383, finish2383, finish2383, finish2383])
        XCTAssertEqual(savedTiles.map(\.appliedScan), [finishEndura, finishCA, finish2383, nil, nil])
        XCTAssertEqual(savedTiles.map(\.hasSavedFinish), [true, true, true, false, false])
        XCTAssertEqual(savedTiles.map(\.isActive), [false, false, true, false, false])
        XCTAssertGreaterThan(meanAbsDiff(sameTiles[0].image, savedTiles[0].image), 150.0, "Endura must differ between Same and Saved modes")
        XCTAssertEqual(maxChannelDiff(sameTiles[2].image, savedTiles[2].image), 0, "Active Kodak 2383 must match between Same and Saved modes")

        // 2. Applying a finish to Crystal Archive, switching to Kodak 2383 & Lab Scan M, returning to Crystal Archive
        // recovers the exact edit; plus single-step Apply preserving frozen Lab Tech & undoable Re-evaluate Lab Tech.
        let session = Session(frame, savedData: nil)
        session.update {
            $0.selectStock(portraIndex)
            $0.assisted = true
            $0.manual = [.exposure: 0.10, .paper: -0.05]
        }
        try await session.meter()
        let entryDecision = try XCTUnwrap(session.stock.decision)

        // Commit output switch (Endura -> Crystal Archive) with finishCA in ONE undoable edit preserving Lab Tech totals
        session.applyScanDraft(finishCA, outputPaper: "crystal_archive", frozenDecision: entryDecision)
        XCTAssertEqual(session.edit.paper, "crystal_archive")
        XCTAssertEqual(session.edit.activeScan, finishCA)
        XCTAssertEqual(session.edit.frozen, entryDecision, "Switching output in Scan must preserve proofed Lab Tech totals")
        XCTAssertTrue(session.pendingLabTechReEvaluation)
        XCTAssertTrue(session.canReEvaluateLabTech)

        // Single undo restores Endura cleanly; redo restores Crystal Archive + finishCA + preserved frozen totals
        session.undo()
        XCTAssertNil(session.edit.paper)
        XCTAssertNil(session.edit.activeScan)
        XCTAssertNil(session.edit.frozen)
        XCTAssertFalse(session.pendingLabTechReEvaluation)
        session.redo()
        XCTAssertEqual(session.edit.paper, "crystal_archive")
        XCTAssertEqual(session.edit.activeScan, finishCA)
        XCTAssertEqual(session.edit.frozen, entryDecision)

        // Explicit Re-evaluate Lab Tech clears frozen as a separate undoable action
        session.reEvaluateLabTechForCurrentOutput()
        XCTAssertNil(session.edit.frozen, "reEvaluateLabTechForCurrentOutput must clear frozen for fresh metering")
        XCTAssertFalse(session.pendingLabTechReEvaluation)
        XCTAssertEqual(session.edit.paper, "crystal_archive")
        XCTAssertEqual(session.edit.activeScan, finishCA)
        session.undo()
        XCTAssertEqual(session.edit.frozen, entryDecision, "Undo after re-evaluation must restore preserved frozen decision")
        XCTAssertEqual(session.edit.paper, "crystal_archive")
        XCTAssertEqual(session.edit.activeScan, finishCA)
        session.redo()
        XCTAssertNil(session.edit.frozen)

        // Switch to Kodak 2383 (apply finish2383), then Lab Scan M (apply finishScanM), then return to Crystal Archive
        session.applyScanDraft(finish2383, outputPaper: "kodak_2383", frozenDecision: entryDecision)
        XCTAssertEqual(session.edit.paper, "kodak_2383")
        XCTAssertEqual(session.edit.activeScan, finish2383)
        session.applyScanDraft(finishScanM, outputPaper: "lab_scan_m", frozenDecision: entryDecision)
        XCTAssertEqual(session.edit.paper, "lab_scan_m")
        XCTAssertEqual(session.edit.activeScan, finishScanM)

        // Returning to Crystal Archive recovers the exact edit!
        session.update { $0.paper = "crystal_archive" }
        XCTAssertEqual(session.edit.activeScan, finishCA, "Returning to Crystal Archive must recover exact Scan finish")
        session.update { $0.paper = "kodak_2383" }
        XCTAssertEqual(session.edit.activeScan, finish2383, "Returning to Kodak 2383 must recover exact Scan finish")
        session.update { $0.paper = "lab_scan_m" }
        XCTAssertEqual(session.edit.activeScan, finishScanM, "Returning to Lab Scan M must recover exact Scan finish")

        // 3. filmcomputer.photo.2 export/replay with non-default paper (kodak_2383 and lab_scan_m),
        // virtual negative, crop, filter, and Lab Tech locked!
        for nonDefaultPaper in ["kodak_2383", "lab_scan_m"] {
            var richEdit = Edit(
                crop: [0.12, 0.08, 0.76, 0.80],
                finish: fixedFinish,
                lens_filter: .amber,
                paper: nonDefaultPaper,
                virtual: virtualNeg,
                index: portraIndex,
                assisted: true
            )
            richEdit.manual = [.exposure: 0.25, .paper: -0.15, .warmth: 0.04, .tint: -0.02]
            richEdit.pins = [.exposure, .paper]
            richEdit.storeScan(m4Scan)

            let exported = try await cpu.export(frame, richEdit, format: .tiff, sidecar: true)
            defer { try? FileManager.default.removeItem(at: exported[0].deletingLastPathComponent()) }
            let rawObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: exported[1])) as? [String: Any])
            XCTAssertEqual(rawObj["schema"] as? String, ScanFinish.schemaV2)
            let settingsDict = try XCTUnwrap(rawObj["settings"] as? [String: Any])
            XCTAssertEqual(settingsDict["paper"] as? String, nonDefaultPaper)
            XCTAssertEqual(settingsDict["lens_filter"] as? String, "85B")
            XCTAssertEqual(settingsDict["crop"] as? [Double], [0.12, 0.08, 0.76, 0.80])
            XCTAssertEqual(Set(settingsDict["locks"] as? [String] ?? []), Set(["film_ev", "print_ev"]))
            XCTAssertNotNil(settingsDict["virtual"])
            let scanDict = try XCTUnwrap(rawObj["scan"] as? [String: Any])
            XCTAssertEqual(scanDict["output"] as? String, nonDefaultPaper)

            let replayed = try await cpu.readRecipe(exported[1], for: frame)
            XCTAssertEqual(replayed.paper, nonDefaultPaper)
            XCTAssertEqual(replayed.virtual, virtualNeg)
            XCTAssertEqual(replayed.crop, [0.12, 0.08, 0.76, 0.80])
            XCTAssertEqual(replayed.lens, .amber)
            XCTAssertEqual(replayed.pins, [.exposure, .paper])
            XCTAssertEqual(replayed.activeScan, m4Scan)
            XCTAssertNotNil(replayed.frozen)

            let origCPU = try await cpu.develop(frame, richEdit)
            let replayCPU = try await cpu.develop(frame, replayed)
            let replayGPU = try await gpu.develop(frame, replayed)
            XCTAssertEqual(maxChannelDiff(origCPU, replayCPU), 0, "Replay CPU mismatch for \(nonDefaultPaper)")
            XCTAssertLessThanOrEqual(maxChannelDiff(replayCPU, replayGPU), 2, "Replay Metal parity mismatch for \(nonDefaultPaper)")
        }

        // 4. ExperimentalDyeControls zero restoration & Stock Lab LabSession.applyDyeStudy / resetDyeStudy
        // integration with PadStockLab.
        let axes = try XCTUnwrap(portraStock.axes)
        let limits = Dictionary(uniqueKeysWithValues: axes.map { ($0.key, ($0.value.lo, $0.value.hi, $0.value.step)) })
        var dye = ExperimentalDyeControls()
        XCTAssertTrue(dye.isZero)
        XCTAssertTrue(dye.resolvedDeltas(limits: limits).isEmpty)

        dye = ExperimentalDyeControls(dyeSaturation: 45, purity: 25, overlap: 20)
        XCTAssertFalse(dye.isZero)
        let deltas = dye.resolvedDeltas(limits: limits)
        XCTAssertFalse(deltas.isEmpty)
        for (k, v) in deltas {
            let axis = try XCTUnwrap(axes[k], "ExperimentalDyeControls emitted unknown Stock Lab axis \(k)")
            XCTAssertTrue((axis.lo...axis.hi).contains(v), "Delta \(k)=\(v) outside [\(axis.lo), \(axis.hi)]")
        }
        let zeroed = ExperimentalDyeControls(dyeSaturation: 0, purity: 0, overlap: 0)
        XCTAssertTrue(zeroed.isZero)
        XCTAssertTrue(zeroed.resolvedDeltas(limits: limits).isEmpty)

        let s = Session(frame, savedData: nil)
        s.update { $0.selectStock(portraIndex); $0.assisted = false }
        let host = LabHost(s)
        _ = PadStockLab(session: s)
        let baseChanges: [String: Double] = ["r.shift": 0.15]
        let lab = LabSession(baseChanges)

        lab.applyDyeStudy(dye, axes: axes)
        XCTAssertFalse(lab.dyeStudy.isZero)
        XCTAssertEqual(lab.changes["r.shift"], 0.15, "Dye study must preserve non-dye Stock Lab edits")
        XCTAssertTrue(lab.modified)
        XCTAssertFalse(lab.past.isEmpty)
        for (k, v) in lab.changes {
            let axis = try XCTUnwrap(axes[k])
            XCTAssertTrue((axis.lo...axis.hi).contains(v), "Merged dye change \(k)=\(v) out of bounds")
        }
        let appliedChanges = lab.changes

        let job = LabRequest(key: "r.dye", changes: appliedChanges)
        let proof = try await host.stockLabFrames(job, previous: nil)
        XCTAssertEqual(proof.frames.count, 5)
        try host.applyVariation(proof.frozen, name: "Dye Study Film", save: false)
        XCTAssertEqual(s.edit.virtual?.changes, appliedChanges)
        XCTAssertTrue(s.edit.virtual?.valid(for: s.stock) == true)

        // Reset dye study restores exact pre-dye-study changes & zero state
        lab.resetDyeStudy()
        XCTAssertTrue(lab.dyeStudy.isZero)
        XCTAssertEqual(lab.changes, baseChanges, "resetDyeStudy must restore exact pre-dye-study changes")

        // Undo/redo in LabSession restores and re-resets dye study changes cleanly
        lab.undo()
        XCTAssertEqual(lab.changes, appliedChanges)
        lab.undo(true)
        XCTAssertEqual(lab.changes, baseChanges)

        let dyeVirtualEdit = s.edit
        let dyeCPU = try await cpu.develop(frame, dyeVirtualEdit)
        let dyeGPU = try await gpu.develop(frame, dyeVirtualEdit)
        XCTAssertLessThanOrEqual(maxChannelDiff(dyeCPU, dyeGPU), 2, "Dye study virtual stock Metal parity failed")
        let dyeRecipe = Recipe(frame, edit: dyeVirtualEdit, decision: try XCTUnwrap(dyeVirtualEdit.frozen))
        let dyeReplayed = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(dyeRecipe)).replay(on: frame)
        XCTAssertEqual(dyeReplayed.virtual, dyeVirtualEdit.virtual)
    }

    func testScanMilestone5DetailAndScopes() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let autoRoom = Darkroom(backend: .automatic)
        let ids = frame.stocks.map(\.id)
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))
        let e100Index = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))

        func readPixels16(_ img: CGImage) -> [UInt16] {
            let w = img.width, h = img.height
            var buf = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            buf.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16,
                                       bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.interpolationQuality = .none
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let bufA = readPixels16(a)
            let bufB = readPixels16(b)
            var worst = 0
            for i in 0..<(a.width * a.height) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        // 1. Detail presets (Off | Gentle | Crisp), detail_margin, Detail off == identity, and grain seed independence.
        let offPreset = ScanDetailPreset.off.apply(to: .identity)
        XCTAssertTrue(offPreset.isIdentity)
        XCTAssertFalse(offPreset.hasDetail)
        XCTAssertEqual(pad_scan_detail_margin(offPreset.params28()), 0)

        let gentlePreset = ScanDetailPreset.gentle.apply(to: .identity)
        let crispPreset = ScanDetailPreset.crisp.apply(to: .identity)
        XCTAssertTrue(gentlePreset.hasDetail)
        XCTAssertTrue(crispPreset.hasDetail)
        XCTAssertGreaterThan(crispPreset.sharpen_amount, gentlePreset.sharpen_amount)

        let detailScan = ScanFinish(
            exposure: 0.15, contrast: 12.0, warmth: -0.06,
            sharpen_amount: 55.0, sharpen_radius: 1.2, sharpen_threshold: 0.015,
            grain_smooth: 25.0, chroma_smooth: 35.0
        )
        XCTAssertTrue(detailScan.hasDetail)
        XCTAssertEqual(pad_scan_detail_margin(detailScan.params28()), 14)

        let baseFinish = Finish(grain: 1.0, halation: 0.75, diffusion: 1.1, gate_mm: 36.0, seed: 137)
        let baseNeg = Edit(finish: baseFinish, index: portraIndex, assisted: false)
        var offNeg = baseNeg
        offNeg.storeScan(offPreset)
        XCTAssertNil(offNeg.activeScan)
        let legacyNegImg = try await cpu.develop(frame, baseNeg, resolution: .native)
        let offNegImg = try await cpu.develop(frame, offNeg, resolution: .native)
        XCTAssertEqual(maxChannelDiff(legacyNegImg, offNegImg), 0, "Detail Off must match legacy bit-for-bit")

        // Resetting detail on an edited ScanFinish restores exact tone+color-only output and preserves grain seed.
        var detailOnlyToneColor = detailScan
        detailOnlyToneColor.resetDetail()
        XCTAssertFalse(detailOnlyToneColor.hasDetail)
        XCTAssertEqual(detailOnlyToneColor.exposure, detailScan.exposure, accuracy: 1e-9)
        XCTAssertEqual(detailOnlyToneColor.contrast, detailScan.contrast, accuracy: 1e-9)
        XCTAssertEqual(detailOnlyToneColor.warmth, detailScan.warmth, accuracy: 1e-9)

        var withDetail = baseNeg
        withDetail.storeScan(detailScan)
        var withoutDetail = baseNeg
        withoutDetail.storeScan(detailOnlyToneColor)
        let withDetailImg = try await cpu.develop(frame, withDetail, resolution: .native)
        let withoutDetailImg = try await cpu.develop(frame, withoutDetail, resolution: .native)
        XCTAssertGreaterThan(meanAbsDiff(withDetailImg, withoutDetailImg), 50.0, "Manual detail must visibly affect pixels")
        XCTAssertEqual(withDetail.finish.seed, baseFinish.seed, "Enabling Detail must never alter simulated grain seed")

        // Different grain seed produces different output with Detail active (proves grain seed remains active/unaffected).
        var altSeedDetail = withDetail
        altSeedDetail.finish.seed = 991
        let altSeedImg = try await cpu.develop(frame, altSeedDetail, resolution: .native)
        XCTAssertGreaterThan(meanAbsDiff(withDetailImg, altSeedImg), 20.0, "Simulated film grain seed must remain active with Detail")

        // Recipe round-trip preserves all 5 Detail fields identically.
        let detailRecipe = Recipe(frame, edit: withDetail, decision: Decision())
        let detailReplayed = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(detailRecipe)).replay(on: frame)
        XCTAssertEqual(detailReplayed.activeScan, detailScan)

        // 2. Native 1:1 crop matches full-frame export crop with Detail enabled (zero seams at ALL edges, exact pixel match!).
        let cropConfigs: [(String, Int, String?, [Double]?)] = [
            ("portra400-uncropped", portraIndex, nil, nil),
            ("portra400-cropped", portraIndex, nil, [0.15, 0.12, 0.70, 0.72]),
            ("ektachrome100-cropped", e100Index, "lab_scan", [0.12, 0.14, 0.74, 0.70]),
        ]
        let testRegions: [(String, CGRect)] = [
            ("interior", CGRect(x: 0.25, y: 0.20, width: 0.35, height: 0.35)),
            ("top-left-edge", CGRect(x: 0.0, y: 0.0, width: 0.35, height: 0.35)),
            ("bottom-right-edge", CGRect(x: 0.65, y: 0.65, width: 0.35, height: 0.35)),
        ]
        for (label, stockIdx, slideView, crop) in cropConfigs {
            var edit = Edit(crop: crop, finish: baseFinish, slideView: slideView, index: stockIdx, assisted: false)
            edit.storeScan(detailScan)
            let fullExport = try await cpu.develop(frame, edit, resolution: .native)

            for (rName, visibleRect) in testRegions {
                for (bName, room) in [("cpu", cpu), ("auto", autoRoom)] {
                    let (covered, tile) = try await room.developRegion(frame, edit, visible: visibleRect)
                    let pxRect = CGRect(
                        x: (covered.minX * CGFloat(fullExport.width)).rounded(),
                        y: (covered.minY * CGFloat(fullExport.height)).rounded(),
                        width: CGFloat(tile.width),
                        height: CGFloat(tile.height)
                    )
                    let refCrop = try XCTUnwrap(fullExport.cropping(to: pxRect))
                    let worst = maxChannelDiff(refCrop, tile)
                    XCTAssertEqual(worst, 0,
                                   "Native 1:1 crop mismatch for \(label)/\(rName)/\(bName): worst=\(worst) LSB")
                }
            }
        }

        // Also check independent .fcv variant native crop parity with Detail enabled (when bundled).
        let releasedE100 = Edit(slideView: "lab_scan", index: e100Index, assisted: false)
        if let variantID = releasedE100.versions.experiments.compactMap(\.variant).first {
            var varDetail = Edit(crop: [0.10, 0.10, 0.80, 0.80],
                                 finish: Finish(grain: 0.6, halation: 0.5, diffusion: 0.5, gate_mm: 36.0, seed: 137),
                                 slideView: "lab_scan", stockVariant: variantID, index: e100Index, assisted: false)
            varDetail.storeScan(detailScan)
            let fullVar = try await cpu.develop(frame, varDetail, resolution: .native)
            let (covered, tile) = try await autoRoom.developRegion(frame, varDetail, visible: CGRect(x: 0.20, y: 0.20, width: 0.40, height: 0.40))
            let pxRect = CGRect(
                x: (covered.minX * CGFloat(fullVar.width)).rounded(),
                y: (covered.minY * CGFloat(fullVar.height)).rounded(),
                width: CGFloat(tile.width),
                height: CGFloat(tile.height)
            )
            let refCrop = try XCTUnwrap(fullVar.cropping(to: pxRect))
            XCTAssertLessThanOrEqual(maxChannelDiff(refCrop, tile), 1, ".fcv variant native crop mismatch with Detail")
        }

        // 3. Scopes on left-to-right ramp (waveform rises left->right) and neutral step chart (vectorscope centered, chroma ~0).
        func runScopesC(_ rgb: [Float], w: Int, h: Int, finish: ScanFinish = .identity) -> (
            histL: [Float], wfLuma: [Float], wfR: [Float], wfG: [Float], wfB: [Float], vec: [Float], casts: [Float]
        ) {
            var hr = [Float](repeating: 0, count: 64)
            var hg = [Float](repeating: 0, count: 64)
            var hb = [Float](repeating: 0, count: 64)
            var hl = [Float](repeating: 0, count: 64)
            var hi = [Float](repeating: 0, count: 64)
            var wfl = [Float](repeating: 0, count: 64 * 32)
            var wfr = [Float](repeating: 0, count: 64 * 32)
            var wfg = [Float](repeating: 0, count: 64 * 32)
            var wfb = [Float](repeating: 0, count: 64 * 32)
            var vg = [Float](repeating: 0, count: 40 * 40)
            var zc = [Float](repeating: 0, count: 6)
            let params = finish.params28()
            let ok = pad_scan_scopes(rgb, rgb, Int32(w), Int32(h), params,
                                     &hr, &hg, &hb, &hl, &hi, &wfl, &wfr, &wfg, &wfb, &vg, &zc)
            XCTAssertEqual(ok, 1)
            return (hl, wfl, wfr, wfg, wfb, vg, zc)
        }

        // 3a. Left-to-right ramp
        let rw = 128, rh = 96
        var ramp = [Float](repeating: 0, count: rw * rh * 3)
        for y in 0..<rh {
            for x in 0..<rw {
                let v = Float(x) / Float(rw - 1)
                let i = (y * rw + x) * 3
                ramp[i] = v; ramp[i + 1] = v; ramp[i + 2] = v
            }
        }
        let rampScopes = runScopesC(ramp, w: rw, h: rh)
        func meanWaveformRow(_ wf: [Float], cols: Range<Int>) -> Double {
            var num = 0.0, den = 0.0
            for row in 0..<32 {
                for col in cols {
                    let v = Double(wf[row * 64 + col])
                    num += Double(row) * v
                    den += v
                }
            }
            return den > 0 ? num / den : 0
        }
        let leftMean = meanWaveformRow(rampScopes.wfLuma, cols: 0..<16)
        let midMean = meanWaveformRow(rampScopes.wfLuma, cols: 24..<40)
        let rightMean = meanWaveformRow(rampScopes.wfLuma, cols: 48..<64)
        XCTAssertLessThan(leftMean, midMean, "Waveform must rise left -> mid on L->R ramp")
        XCTAssertLessThan(midMean, rightMean, "Waveform must rise mid -> right on L->R ramp")
        XCTAssertGreaterThan(rightMean - leftMean, 12.0, "Waveform should span low to high across L->R ramp")
        XCTAssertEqual(rampScopes.wfR, rampScopes.wfG)
        XCTAssertEqual(rampScopes.wfG, rampScopes.wfB)
        XCTAssertEqual(rampScopes.histL.max() ?? 0, 1.0, accuracy: 1e-5)

        // 3b. Neutral step chart
        let stepVals: [Float] = [0.02, 0.08, 0.18, 0.32, 0.50, 0.68, 0.84, 0.96]
        var chart = [Float](repeating: 0, count: rw * rh * 3)
        for y in 0..<rh {
            let v = stepVals[min(stepVals.count - 1, y / (rh / stepVals.count))]
            for x in 0..<rw {
                let i = (y * rw + x) * 3
                chart[i] = v; chart[i + 1] = v; chart[i + 2] = v
            }
        }
        let chartScopes = runScopesC(chart, w: rw, h: rh)
        XCTAssertEqual(chartScopes.vec[20 * 40 + 20], 1.0, accuracy: 1e-5, "Vectorscope must peak at exact center (20,20) on neutral step chart")
        for row in 0..<40 {
            for col in 0..<40 where abs(row - 20) > 1 || abs(col - 20) > 1 {
                XCTAssertEqual(chartScopes.vec[row * 40 + col], 0.0, accuracy: 1e-6, "Neutral step chart must have zero off-center vectorscope energy")
            }
        }
        for z in 0..<3 {
            let cb = Double(chartScopes.casts[2 * z])
            let cr = Double(chartScopes.casts[2 * z + 1])
            XCTAssertLessThan(hypot(cb, cr), 1e-4, "Zone \(z) chroma must be ~0 on neutral step chart")
        }

        // 3c. Darkroom.scanScopes labels (Frame vs Crop, Draft vs Settled) & buffers
        let frameScopes = try await cpu.scanScopes(frame: frame, edit: withDetail, decision: Decision(),
                                                   scan: detailScan, settled: false)
        XCTAssertEqual(frameScopes.inputLabel, "Output · sRGB")
        XCTAssertEqual(frameScopes.scopeLabel, "Frame")
        XCTAssertEqual(frameScopes.statusLabel, "Draft")
        XCTAssertEqual(frameScopes.histLuma.count, 64)
        XCTAssertEqual(frameScopes.histInput.count, 64)
        XCTAssertEqual(frameScopes.wfLuma.count, 64 * 32)
        XCTAssertEqual(frameScopes.vecGrid.count, 40 * 40)

        var croppedDetail = withDetail
        croppedDetail.crop = [0.15, 0.15, 0.70, 0.70]
        let cropScopes = try await cpu.scanScopes(frame: frame, edit: croppedDetail, decision: Decision(),
                                                  scan: detailScan, settled: true)
        XCTAssertEqual(cropScopes.inputLabel, "Output · sRGB")
        XCTAssertEqual(cropScopes.scopeLabel, "Crop")
        XCTAssertEqual(cropScopes.statusLabel, "Settled")

        // 4. Changing Surround, Loupe, or Scopes NEVER alters Edit or exported pixels!
        let session = Session(frame, savedData: nil)
        session.update {
            $0.selectStock(portraIndex)
            $0.assisted = false
            $0.finish = baseFinish
            $0.crop = [0.10, 0.10, 0.80, 0.80]
            $0.storeScan(detailScan)
        }
        let editBefore = session.edit
        let exportBefore = try await cpu.export(frame, editBefore, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: exportBefore[0].deletingLastPathComponent()) }
        let pixelsBefore = readPixels16(try await cpu.develop(frame, editBefore, resolution: .native))
        let sidecarBefore = try Data(contentsOf: exportBefore[1])

        // Exercise Surround options, Scope kinds, Darkroom.scanScopes, and Movable Native Loupe region renders.
        XCTAssertEqual(ScanSurround.allCases, [.dark, .midGray, .light])
        for surround in ScanSurround.allCases { _ = surround.backgroundColor }
        for kind in ScanScopeKind.allCases { _ = kind.rawValue }
        _ = try await autoRoom.scanScopes(frame: frame, edit: session.edit, decision: Decision(),
                                          scan: session.edit.activeScan, settled: true)
        for pt in [CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.65)] {
            let loupeRect = CGRect(x: pt.x - 0.10, y: pt.y - 0.10, width: 0.20, height: 0.20)
            _ = try await autoRoom.developRegion(frame, session.edit, visible: loupeRect)
        }

        XCTAssertEqual(session.edit, editBefore, "Surround, Loupe, and Scopes must never alter Edit")
        let exportAfter = try await cpu.export(frame, session.edit, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: exportAfter[0].deletingLastPathComponent()) }
        let pixelsAfter = readPixels16(try await cpu.develop(frame, session.edit, resolution: .native))
        let sidecarAfter = try Data(contentsOf: exportAfter[1])
        XCTAssertEqual(pixelsBefore, pixelsAfter, "Surround, Loupe, and Scopes must never alter exported pixels")
        XCTAssertEqual(sidecarBefore, sidecarAfter, "Surround, Loupe, and Scopes must never alter recipe sidecar")
    }

    func testScanMilestone6HistoryProofsAndPresets() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let ids = frame.stocks.map(\.id)
        let e100Index = try XCTUnwrap(ids.firstIndex(of: "ektachrome100"))
        let proviaIndex = try XCTUnwrap(ids.firstIndex(of: "provia100f"))
        let portraIndex = try XCTUnwrap(ids.firstIndex(of: "negative"))

        func readPixels16(_ img: CGImage) -> [UInt16] {
            let w = img.width, h = img.height
            var buf = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            buf.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16,
                                       bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.interpolationQuality = .none
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let bufA = readPixels16(a)
            let bufB = readPixels16(b)
            var worst = 0
            for i in 0..<(a.width * a.height) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        // Verify test isolation of default persistent URLs under Frame.root
        XCTAssertTrue(Session.testing)
        XCTAssertTrue(ProofStore.defaultURL.path.hasPrefix(Frame.root.path))
        XCTAssertTrue(PresetStore.defaultURL.path.hasPrefix(Frame.root.path))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-m6-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("proof-history-v1.json")
        let presetsURL = tempDir.appendingPathComponent("scan-presets-v1.json")
        let proofStore = ProofStore(fileURL: historyURL)
        let presetStore = PresetStore(fileURL: presetsURL)

        // MARK: (a) Tone-only preset + non-cumulative strength + delete + recipe replay
        let toneSource = ScanFinish(exposure: 0.6, contrast: 24.0)
        let createdTone = try presetStore.createPreset(
            name: "Bright Punch Tone",
            group: "Portrait",
            from: toneSource,
            groups: [.tone]
        )
        XCTAssertFalse(createdTone.renamed)
        let tonePreset = createdTone.preset
        XCTAssertEqual(Set(tonePreset.fields), Set(ScanFieldGroup.tone.fields))
        XCTAssertFalse(tonePreset.includedFieldSet.contains("warmth"))
        XCTAssertFalse(tonePreset.includedFieldSet.contains("sharpen_amount"))
        XCTAssertNil(tonePreset.preferred_output)

        // Verify exported preset JSON is portable and free of source-bound keys
        let exportedPresetJSON = try presetStore.exportJSON(for: tonePreset)
        let rawPresetObj = try XCTUnwrap(JSONSerialization.jsonObject(with: exportedPresetJSON) as? [String: Any])
        XCTAssertEqual(rawPresetObj["schema"] as? String, FinishPreset.currentSchema)
        XCTAssertTrue(Set(rawPresetObj.keys).isDisjoint(with: ScanFieldGroup.forbiddenSourceKeys))

        // Photograph already has non-zero color (warmth +0.12) & detail (sharpen 30)
        let entryFinish = ScanFinish(warmth: 0.12, sharpen_amount: 30.0)

        // Repeated non-cumulative drags (100% -> 25% -> 50% -> 0% -> 50%) relative to entryFinish
        let at100 = tonePreset.apply(to: entryFinish, strength: 1.0)
        let at25 = tonePreset.apply(to: entryFinish, strength: 0.25)
        let at50 = tonePreset.apply(to: entryFinish, strength: 0.50)
        let at0 = tonePreset.apply(to: entryFinish, strength: 0.0)
        let at50Again = tonePreset.apply(to: entryFinish, strength: 0.50)

        XCTAssertEqual(at100.exposure, 0.60, accuracy: 1e-6)
        XCTAssertEqual(at100.contrast, 24.0, accuracy: 1e-6)
        XCTAssertEqual(at25.exposure, 0.15, accuracy: 1e-6)
        XCTAssertEqual(at25.contrast, 6.0, accuracy: 1e-6)
        XCTAssertEqual(at50.exposure, 0.30, accuracy: 1e-6)
        XCTAssertEqual(at50.contrast, 12.0, accuracy: 1e-6)
        XCTAssertEqual(at50.warmth, 0.12, accuracy: 1e-9, "Tone-only preset must leave warmth untouched")
        XCTAssertEqual(at50.sharpen_amount, 30.0, accuracy: 1e-9, "Tone-only preset must leave detail sharpen untouched")
        XCTAssertEqual(at0, entryFinish, "0% strength must return exact entry finish")
        XCTAssertEqual(at50, at50Again, "Strength evaluation must be strictly non-cumulative")

        // Verify Modified detection, Update, Rename, Save As
        XCTAssertFalse(tonePreset.isModified(in: at50, relativeTo: entryFinish, strength: 0.50))
        var tweaked = at50
        tweaked.contrast = 32.0
        XCTAssertTrue(tonePreset.isModified(in: tweaked, relativeTo: entryFinish, strength: 0.50))

        let sessionA = Session(frame, savedData: nil, proofStore: proofStore)
        sessionA.update {
            $0.selectStock(e100Index)
            $0.slideView = "lab_scan"
            $0.assisted = false
            $0.finish = Finish(grain: 0.8, halation: 0.6, diffusion: 0.5, gate_mm: 36.0, seed: 137)
        }
        sessionA.applyScanDraft(at50)
        let editBeforePresetDelete = sessionA.edit
        let expectedExportPixels = try await cpu.develop(frame, editBeforePresetDelete, resolution: .native)
        let exportedV2 = try await cpu.export(frame, editBeforePresetDelete, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: exportedV2[0].deletingLastPathComponent()) }
        let exportedObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: exportedV2[1])) as? [String: Any])
        XCTAssertEqual(exportedObj["schema"] as? String, ScanFinish.schemaV2)

        // Delete preset and reload store from disk -> working edit & recipe replay must stay bit-exact!
        presetStore.deletePreset(id: tonePreset.id)
        XCTAssertFalse(presetStore.presets.contains(where: { $0.id == tonePreset.id }))
        let reloadedPresetsAfterDelete = PresetStore(fileURL: presetsURL)
        XCTAssertTrue(reloadedPresetsAfterDelete.presets.isEmpty)
        XCTAssertEqual(sessionA.edit, editBeforePresetDelete, "Deleting a preset must never alter saved edits")

        let replayedV2 = try await cpu.readRecipe(exportedV2[1], for: frame)
        let replayedScan = try XCTUnwrap(replayedV2.activeScan)
        XCTAssertEqual(replayedScan.exposure, 0.30, accuracy: 1e-6)
        XCTAssertEqual(replayedScan.contrast, 12.0, accuracy: 1e-6)
        XCTAssertEqual(replayedScan.warmth, 0.12, accuracy: 1e-6)
        XCTAssertEqual(replayedScan.sharpen_amount, 30.0, accuracy: 1e-6)
        let replayedPixels = try await cpu.develop(frame, replayedV2, resolution: .native)
        XCTAssertEqual(maxChannelDiff(expectedExportPixels, replayedPixels), 0,
                       "Recipe replay after deleting source preset must match exported pixels bit-for-bit")

        // MARK: (b) Invalid/unsupported preset rejection & duplicate name rename on conflict
        let importedGood = try presetStore.importData(exportedPresetJSON)
        XCTAssertFalse(importedGood.renamed)
        XCTAssertEqual(importedGood.preset.name, "Bright Punch Tone")
        let importedDup = try presetStore.importData(exportedPresetJSON)
        XCTAssertTrue(importedDup.renamed, "Importing duplicate preset name must create renamed copy")
        XCTAssertEqual(importedDup.preset.name, "Bright Punch Tone (2)")
        XCTAssertEqual(presetStore.presets.count, 2)

        let presetsSnapshot = presetStore.presets
        let workingEditSnapshot = sessionA.edit

        // 1. Unsupported schema filmcomputer.preset.99
        let badSchemaJSON = """
        {
          "schema": "filmcomputer.preset.99",
          "id": "bad-schema",
          "name": "Future Preset",
          "group": "General",
          "fields": ["exposure"],
          "values": {"exposure": 0.5},
          "compatible_outputs": ["lab_scan"],
          "scan_version": 1
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try presetStore.importData(badSchemaJSON)) { err in
            XCTAssertEqual(err as? FinishPresetError, .unsupportedSchema("filmcomputer.preset.99"))
        }

        // 2. Source-bound polluted preset containing source / crop / seed
        let pollutedJSON = """
        {
          "schema": "filmcomputer.preset.1",
          "id": "polluted",
          "name": "Polluted",
          "group": "General",
          "fields": ["exposure"],
          "values": {"exposure": 0.5},
          "compatible_outputs": ["lab_scan"],
          "scan_version": 1,
          "source": "portrait.raf",
          "crop": [0.1, 0.1, 0.8, 0.8],
          "seed": 137
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try presetStore.importData(pollutedJSON)) { err in
            XCTAssertEqual(err as? FinishPresetError, .forbiddenSourceData(["crop", "seed", "source"]))
        }

        // 3. Inverted bounds preset (shadow_end >= highlight_start)
        let invertedJSON = """
        {
          "schema": "filmcomputer.preset.1",
          "id": "inverted",
          "name": "Inverted",
          "group": "General",
          "fields": ["shadow_end", "highlight_start"],
          "values": {"shadow_end": 0.55, "highlight_start": 0.45},
          "compatible_outputs": ["lab_scan"],
          "scan_version": 1
        }
        """.data(using: .utf8)!
        XCTAssertThrowsError(try presetStore.importData(invertedJSON)) { err in
            guard case .invertedBounds = err as? FinishPresetError else {
                XCTFail("Expected FinishPresetError.invertedBounds, got \(err)")
                return
            }
        }

        // 4. Invalid JSON
        XCTAssertThrowsError(try presetStore.importData(Data("{broken".utf8))) { err in
            XCTAssertEqual(err as? FinishPresetError, .invalidJSON)
        }

        XCTAssertEqual(presetStore.presets, presetsSnapshot, "Rejected presets must leave preset store 100% intact")
        XCTAssertEqual(sessionA.edit, workingEditSnapshot, "Rejected presets must leave working edit 100% intact")

        // MARK: (c) Named proof persistence across stock/output change, preset removal & restart
        let portraitFinish = ScanFinish(exposure: 0.40, midtones: 16.0, contrast: 14.0, warmth: 0.08, tint: -0.02)
        let sourcePresetForProof = try presetStore.createPreset(
            name: "Portrait E100 Base",
            group: "Portrait",
            from: portraitFinish,
            groups: [.tone, .color],
            preferredOutput: "lab_scan"
        ).preset

        let sessionC = Session(frame, savedData: nil, proofStore: proofStore)
        sessionC.update {
            $0.selectStock(e100Index)
            $0.slideView = "lab_scan"
            $0.assisted = true
            $0.manual = [.exposure: 0.15]
            $0.finish = Finish(grain: 0.85, halation: 0.7, diffusion: 0.6, gate_mm: 36.0, seed: 137)
        }
        try await sessionC.meter()
        let meteredDecision = try XCTUnwrap(sessionC.stock.decision)
        let appliedPortraitFinish = sourcePresetForProof.apply(to: .identity, strength: 1.0)
        sessionC.applyScanDraft(appliedPortraitFinish, frozenDecision: meteredDecision)

        let baselineProofEdit = sessionC.edit
        let baselineProofImg = try await cpu.develop(frame, baselineProofEdit)

        let savedProof = try XCTUnwrap(sessionC.saveNamedProof(name: "Portrait E100 Lab Scan"))
        XCTAssertEqual(savedProof.stockID, "ektachrome100")
        XCTAssertEqual(savedProof.outputID, "lab_scan")
        XCTAssertEqual(savedProof.schemaVersion, 2)
        XCTAssertTrue(savedProof.hasScan)
        XCTAssertNotNil(savedProof.decisionData)

        // Rename, duplicate, and delete duplicate on Named Proofs
        sessionC.renameNamedProof(id: savedProof.id, to: "Portrait E100 Approved")
        XCTAssertEqual(sessionC.historyRecord.proofs.first(where: { $0.id == savedProof.id })?.name, "Portrait E100 Approved")
        let duplicated = try XCTUnwrap(sessionC.duplicateNamedProof(id: savedProof.id))
        XCTAssertEqual(duplicated.name, "Portrait E100 Approved copy")
        sessionC.deleteNamedProof(id: duplicated.id)
        XCTAssertEqual(sessionC.historyRecord.proofs.count, 1)

        // Pin the Named Proof before switching stock & output
        let approvedProof = try XCTUnwrap(sessionC.historyRecord.proofs.first(where: { $0.id == savedProof.id }))
        sessionC.pinNamedProof(approvedProof)
        let pinnedBeforeEdits = try XCTUnwrap(sessionC.pinnedProof)
        XCTAssertTrue(pinnedBeforeEdits.sameComposition)
        XCTAssertTrue(sessionC.pinnedLinkedView)
        let pinnedImgBeforeEdits = try await sessionC.renderPinnedProof(using: cpu)
        XCTAssertEqual(maxChannelDiff(baselineProofImg, pinnedImgBeforeEdits), 0,
                       "Pinned proof must render identically to baseline E100 Lab Scan proof")

        // Change working frame stock & output (Provia Lightbox -> Portra 400 Endura) & delete source preset
        sessionC.update {
            $0.selectStock(proviaIndex)
            $0.slideView = "lightbox"
            $0.manual = [.exposure: -0.40]
        }
        sessionC.update {
            $0.selectStock(portraIndex)
            $0.paper = nil // Endura
            $0.assisted = false
            $0.manual = [.exposure: -0.20, .paper: 0.25]
        }
        sessionC.applyScanDraft(ScanFinish(exposure: -0.35, contrast: -15.0, saturation: 85.0))
        presetStore.deletePreset(id: sourcePresetForProof.id)

        // Verify pinned proof was NEVER overwritten during edits and still renders identically
        XCTAssertEqual(sessionC.pinnedProof, pinnedBeforeEdits, "Editing working frame must NEVER overwrite pinned proof")
        let pinnedImgAfterEdits = try await sessionC.renderPinnedProof(using: cpu)
        XCTAssertEqual(maxChannelDiff(baselineProofImg, pinnedImgAfterEdits), 0,
                       "Pinned proof pixels must remain identical after changing stock/output and deleting preset")

        // Simulate app restart by reloading ProofHistoryStore from disk
        let reloadedHistoryStore = ProofHistoryStore.load(from: historyURL)
        let reloadedProofStore = ProofStore(fileURL: historyURL)
        XCTAssertEqual(reloadedHistoryStore, reloadedProofStore.store)
        let reloadedProof = try XCTUnwrap(reloadedProofStore.record(for: frame.id).proofs.first(where: { $0.id == savedProof.id }))
        XCTAssertEqual(reloadedProof.name, "Portrait E100 Approved")
        XCTAssertTrue(reloadedProofStore.availability(for: reloadedProof, frame: frame).isAvailable)

        let decodedProofEdit = try ProofCoding.decodeEdit(reloadedProof.editData)
        let decodedProofDecision = try ProofCoding.decodeDecision(try XCTUnwrap(reloadedProof.decisionData))
        XCTAssertEqual(decodedProofEdit.parentStock.id, "ektachrome100")
        XCTAssertEqual(decodedProofEdit.scanOutputID, "lab_scan")
        XCTAssertEqual(decodedProofEdit.activeScan, appliedPortraitFinish)
        XCTAssertEqual(decodedProofDecision, meteredDecision)
        let restartedRender = try await cpu.develop(frame, decodedProofEdit)
        XCTAssertEqual(maxChannelDiff(baselineProofImg, restartedRender), 0,
                       "Reloaded Named Proof must render identically from original + frozen decision after restart")

        // Restore proof as a NEW undoable edit, then Undo -> verify intervening Portra 400 Endura edit returns!
        let interveningEdit = sessionC.edit
        XCTAssertEqual(interveningEdit.parentStock.id, "negative")
        try sessionC.restoreNamedProof(reloadedProof)
        XCTAssertEqual(sessionC.edit.parentStock.id, "ektachrome100")
        XCTAssertEqual(sessionC.edit.scanOutputID, "lab_scan")
        XCTAssertEqual(sessionC.edit.activeScan, appliedPortraitFinish)
        XCTAssertEqual(sessionC.edit.frozen, meteredDecision)
        let restoredImg = try await cpu.develop(frame, sessionC.edit)
        XCTAssertEqual(maxChannelDiff(baselineProofImg, restoredImg), 0)

        XCTAssertTrue(sessionC.canUndo)
        sessionC.undo()
        XCTAssertEqual(sessionC.edit, interveningEdit, "Undo after restoring Named Proof must return the intervening working edit")
        sessionC.redo()
        XCTAssertEqual(sessionC.edit.parentStock.id, "ektachrome100")
        XCTAssertEqual(sessionC.edit.activeScan, appliedPortraitFinish)

        // MARK: (d) History drag coalescing, persistence, ProofAvailability, and active-export invariance
        let dragHistoryURL = tempDir.appendingPathComponent("drag-history-v1.json")
        let dragProofStore = ProofStore(fileURL: dragHistoryURL)
        let sessionD = Session(frame, savedData: nil, proofStore: dragProofStore)

        // 1. Explicit drag session collapses multiple continuous updates into ONE undo + ONE history entry
        sessionD.beginDrag(coalesceKey: "develop:film_ev")
        for step in 1...8 {
            let ev = Double(step) * 0.1
            sessionD.update(historyLabel: "Exposure \(String(format: "%+.2f", ev))", coalesceKey: "develop:film_ev") {
                $0.manual[.exposure] = ev
            }
        }
        sessionD.endDrag()
        XCTAssertEqual(sessionD.historyRecord.entries.count, 1, "Continuous drag session must collapse into 1 history entry")
        XCTAssertEqual(sessionD.edit.offset(.exposure), 0.8, accuracy: 1e-6)

        // 2. Time-window drag coalescing via recordHistory(label:coalesceKey:timestamp:)
        let t0 = Date()
        for step in 1...4 {
            var e = sessionD.edit
            e.manual[.warmth] = Double(step) * 0.05
            sessionD.recordHistory(
                label: "Warmth +\(step)",
                coalesceKey: "develop:warmth",
                timestamp: t0.addingTimeInterval(Double(step) * 0.4),
                editOverride: e
            )
        }
        XCTAssertEqual(sessionD.historyRecord.entries.count, 2, "Updates within dragCoalesceWindow must collapse to 1 entry")
        // Update past dragCoalesceWindow (> 2.5s) creates a new entry
        var laterEdit = sessionD.edit
        laterEdit.manual[.warmth] = 0.30
        sessionD.recordHistory(
            label: "Warmth later",
            coalesceKey: "develop:warmth",
            timestamp: t0.addingTimeInterval(10.0),
            editOverride: laterEdit
        )
        XCTAssertEqual(sessionD.historyRecord.entries.count, 3)

        // Persist & reload across simulated restart
        let reloadedDragStore = ProofStore(fileURL: dragHistoryURL)
        XCTAssertEqual(reloadedDragStore.record(for: frame.id).entries.count, 3)

        // 3. ProofAvailability diagnostics (missing original, missing stock, missing variant, incompatible virtual)
        let availProof = try XCTUnwrap(sessionD.saveNamedProof(name: "Avail Test"))
        let missingOrig = sessionD.availability(for: availProof, originalExistsOverride: false)
        XCTAssertFalse(missingOrig.isAvailable)
        XCTAssertNotNil(missingOrig.reason)

        let missingStock = sessionD.availability(for: availProof, knownStockIDsOverride: [])
        XCTAssertFalse(missingStock.isAvailable)
        XCTAssertNotNil(missingStock.reason)

        var missingVariantProof = availProof
        missingVariantProof.variantID = "e100_nonexistent_pack_v99"
        let missingVariant = sessionD.availability(for: missingVariantProof)
        XCTAssertFalse(missingVariant.isAvailable)
        XCTAssertTrue(missingVariant.reason?.contains("e100_nonexistent_pack_v99") == true)

        // Attempting to restore an unavailable proof throws cleanly without altering working edit
        let editBeforeFailedRestore = sessionD.edit
        XCTAssertThrowsError(try sessionD.restoreNamedProof(missingVariantProof))
        XCTAssertEqual(sessionD.edit, editBeforeFailedRestore, "Unavailable proof restore must leave working edit intact")

        // 4. Pinning/viewing a history step or another frame leaves active edit & export untouched
        let activeEditBeforeCompare = sessionD.edit
        let activePixelsBeforeCompare = try await cpu.develop(frame, activeEditBeforeCompare, resolution: .native)
        let activeExportBefore = try await cpu.export(frame, activeEditBeforeCompare, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: activeExportBefore[0].deletingLastPathComponent()) }
        let activeSidecarBefore = try Data(contentsOf: activeExportBefore[1])

        // Pin a history step and cycle all ProofCompareLayout options
        let historyStep = try XCTUnwrap(sessionD.historyRecord.entries.last)
        sessionD.pinHistoryEntry(historyStep)
        XCTAssertEqual(sessionD.pinnedProof?.kind, .historyStep)
        _ = try await sessionD.renderPinnedProof(using: cpu)
        for layoutOption in ProofCompareLayout.allCases {
            sessionD.pinnedLayout = layoutOption
        }
        sessionD.pinnedLinkedView = false

        // Pin another frame (different composition -> independent view)
        let otherFrame: Frame
        if let sample = Catalog.shared.examples.first(where: { $0.id != frame.id }) {
            otherFrame = sample
        } else {
            let otherURL = tempDir.appendingPathComponent("other-frame.png")
            let chart = UIGraphicsImageRenderer(size: CGSize(width: 96, height: 72)).pngData { ctx in
                UIColor(red: 0.35, green: 0.55, blue: 0.72, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 96, height: 72))
            }
            try chart.write(to: otherURL)
            otherFrame = try await Darkroom.shared.importPhoto(otherURL)
        }
        let otherEdit = Edit(slideView: "lightbox", index: proviaIndex, assisted: false)
        sessionD.pinOtherFrame(frame: otherFrame, edit: otherEdit)
        XCTAssertEqual(sessionD.pinnedProof?.kind, .otherFrame)
        XCTAssertEqual(sessionD.pinnedProof?.sameComposition, false)
        XCTAssertFalse(sessionD.pinnedLinkedView)
        let otherRendered = try await sessionD.renderPinnedProof(
            using: cpu,
            framesByID: [otherFrame.id: otherFrame]
        )
        XCTAssertGreaterThan(otherRendered.width, 0)

        // Confirm active edit, native pixels, and exported sidecar are 100% untouched
        XCTAssertEqual(sessionD.edit, activeEditBeforeCompare)
        let activePixelsAfterCompare = try await cpu.develop(frame, sessionD.edit, resolution: .native)
        XCTAssertEqual(maxChannelDiff(activePixelsBeforeCompare, activePixelsAfterCompare), 0)
        let activeExportAfter = try await cpu.export(frame, sessionD.edit, format: .tiff, sidecar: true)
        defer { try? FileManager.default.removeItem(at: activeExportAfter[0].deletingLastPathComponent()) }
        let activeSidecarAfter = try Data(contentsOf: activeExportAfter[1])
        XCTAssertEqual(activeSidecarBefore, activeSidecarAfter,
                       "Viewing or pinning another frame or history step must leave active export untouched")

        // MARK: (e) Personal default opt-in & reversibility
        let stockDefaultBefore = Edit.fresh(for: frame)
        let identityBefore = ScanFinish.identity
        let existingSavedScan = ScanFinish(exposure: -0.25, contrast: 10.0)

        let defaultPreset = try presetStore.createPreset(
            name: "Gentle Lab Start",
            group: "Defaults",
            from: ScanFinish(midtones: 8.0, contrast: 6.0),
            groups: [.tone]
        ).preset
        presetStore.setPersonalDefault(id: defaultPreset.id)
        XCTAssertEqual(presetStore.personalDefaultID, defaultPreset.id)

        // Reload PresetStore from disk to confirm persistence of personal default
        let reloadedDefaultStore = PresetStore(fileURL: presetsURL)
        XCTAssertEqual(reloadedDefaultStore.personalDefaultID, defaultPreset.id)

        // Stock defaults & existing edits must remain completely untouched
        XCTAssertEqual(Edit.fresh(for: frame), stockDefaultBefore, "Personal default must never alter stock defaults")
        XCTAssertEqual(ScanFinish.identity, identityBefore, "Personal default must never alter ScanFinish.identity")
        let existingResolved = reloadedDefaultStore.resolveInitialScan(forOutput: "lab_scan", existing: existingSavedScan)
        XCTAssertEqual(existingResolved.finish, existingSavedScan, "Personal default must never alter existing Scan edits")
        XCTAssertNil(existingResolved.appliedDefault)

        // Future fresh untouched scan receives personal default
        let freshResolved = reloadedDefaultStore.resolveInitialScan(forOutput: "lab_scan", existing: nil)
        XCTAssertEqual(freshResolved.appliedDefault?.id, defaultPreset.id)
        XCTAssertEqual(freshResolved.finish.midtones, 8.0, accuracy: 1e-6)
        XCTAssertEqual(freshResolved.finish.contrast, 6.0, accuracy: 1e-6)

        // Clearing personal default restores exact identity
        reloadedDefaultStore.setPersonalDefault(id: nil)
        XCTAssertNil(reloadedDefaultStore.personalDefaultID)
        let clearedResolved = reloadedDefaultStore.resolveInitialScan(forOutput: "lab_scan", existing: nil)
        XCTAssertEqual(clearedResolved.finish, .identity, "Clearing personal default must restore exact identity")
        XCTAssertNil(clearedResolved.appliedDefault)
    }

    /// Milestone 7 acceptance check: 12-frame mixed-roll contact-sheet editing, primary navigation
    /// preserving selection, selective Copy/Paste & Sync, Match Reference Finish (with cross-family
    /// skip & opt-in output), Relative Adjust with limit clamping, Protection Masks, Stale-Revision
    /// Recheck, Atomic Rollback, Single-Step Group Undo/Redo preserving newer work, and Independent
    /// Export after roll removal.
    func testScanMilestone7ContactSheetAndSync() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("fc-m7-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let cpu = Darkroom(backend: .cpu)
        let portraIndex = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "negative" })
        let e100Index = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "ektachrome100" })
        let portraStock = Catalog.shared.stocks[portraIndex]

        func readPixels16(_ img: CGImage) -> [UInt16] {
            let w = img.width, h = img.height
            var buf = [UInt16](repeating: 0, count: w * h * 4)
            let info = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            buf.withUnsafeMutableBytes { p in
                if let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 16,
                                       bytesPerRow: w * 8, space: cs, bitmapInfo: info) {
                    ctx.interpolationQuality = .none
                    ctx.setBlendMode(.copy)
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }

        func maxChannelDiff(_ a: CGImage, _ b: CGImage) -> Int {
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            let bufA = readPixels16(a)
            let bufB = readPixels16(b)
            var worst = 0
            for i in 0..<(a.width * a.height) {
                for c in 0..<3 {
                    worst = max(worst, abs(Int(bufA[i * 4 + c]) - Int(bufB[i * 4 + c])))
                }
            }
            return worst
        }

        func makeLocalFrame(name: String, seedIndex: Int) async throws -> Frame {
            let url = tempDir.appendingPathComponent("\(name)-\(seedIndex).png")
            let data = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 48)).pngData { ctx in
                let r = CGFloat(25 + (seedIndex * 17) % 180) / 255.0
                let g = CGFloat(45 + (seedIndex * 29) % 165) / 255.0
                let b = CGFloat(60 + (seedIndex * 37) % 150) / 255.0
                UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 72, height: 48))
                UIColor(red: min(1, r + 0.25), green: max(0, g - 0.15), blue: min(1, b + 0.2), alpha: 1).setFill()
                ctx.fill(CGRect(x: 16, y: 10, width: 40, height: 28))
            }
            try data.write(to: url)
            return try await Darkroom.shared.importPhoto(url, name: name)
        }

        let names = [
            "Daylight 1", "Daylight 2", "Daylight 3", "Daylight 4",
            "Indoor 1", "Indoor 2", "Indoor 3",
            "Sunset", "Silhouette", "Preserve", "Custom Stock", "Locked",
            "Slide Lab Scan", "Slide Lightbox"
        ]
        var frames: [Frame] = []
        for (idx, name) in names.enumerated() {
            frames.append(try await makeLocalFrame(name: name, seedIndex: idx + 1))
        }
        defer {
            for f in frames where !f.example && Session.testing {
                try? fm.removeItem(at: f.folder)
            }
        }

        let libraryFile = tempDir.appendingPathComponent("library-m7.json")
        let proofStore = ProofStore(fileURL: tempDir.appendingPathComponent("proof-history-m7.json"))
        let presetStore = PresetStore(fileURL: tempDir.appendingPathComponent("scan-presets-m7.json"))
        let library = PhotoLibrary(file: libraryFile, proofStore: proofStore, presetStore: presetStore)
        try library.load(frames)

        let rollSessions = Array(library.sessions.prefix(12))
        let slideLabSession = library.sessions[12]
        let slideLightboxSession = library.sessions[13]

        // Group the 12 frames into one mixed Portra 400 roll
        library.group(rollSessions, name: "Mixed Roll 12", stockID: portraStock.id, fresh: Set(rollSessions.map(\.id)))
        let roll = try XCTUnwrap(library.sheet)
        XCTAssertEqual(roll.frames.count, 12)

        let daylight = Array(rollSessions[0..<4])
        let indoor = Array(rollSessions[4..<7])
        let sunset = rollSessions[7]
        let silhouette = rollSessions[8]
        let preserve = rollSessions[9]
        let customStock = rollSessions[10]
        let locked = rollSessions[11]

        // Configure 4 daylight frames with distinct source-bound values and distinct initial Scan warmth
        let daylightWarmths: [Double] = [-0.02, 0.00, 0.58, 0.04]
        let daylightFilmEVs: [Double] = [0.20, -0.35, 0.45, -0.10]
        let daylightCrops: [[Double]] = [
            [0.05, 0.05, 0.90, 0.90],
            [0.08, 0.04, 0.84, 0.92],
            [0.02, 0.06, 0.96, 0.88],
            [0.10, 0.10, 0.80, 0.80]
        ]
        for i in 0..<4 {
            let dec = Decision(delta: ["film_ev": 0.05 * Double(i + 1), "warmth": -0.02 * Double(i)],
                               reason: "Daylight \(i + 1) meter", status: "apply")
            daylight[i].update(preserveFrozen: true) {
                $0.selectStock(portraIndex)
                $0.paper = nil // Endura
                $0.assisted = true
                $0.frozen = dec
                $0.manual = [.exposure: daylightFilmEVs[i], .paper: 0.10 * Double(i)]
                $0.crop = daylightCrops[i]
                $0.finish = Finish(grain: 0.9, halation: 0.7, diffusion: 0.5, gate_mm: 36.0, seed: UInt32(101 + i))
                $0.storeScan(ScanFinish(warmth: daylightWarmths[i]))
            }
        }

        // Configure 3 indoor/tungsten frames (Indoor 1 has reference Crystal Archive finish; Indoor 2 & 3 on Endura)
        let referenceFinish = ScanFinish(
            exposure: 0.25,
            midtones: 14.0,
            contrast: 12.0,
            highlight_rolloff: 24.0,
            warmth: -0.18,
            tint: 0.06,
            saturation: 92.0
        )
        for i in 0..<3 {
            let dec = Decision(delta: ["film_ev": -0.15 * Double(i + 1), "warmth": -0.06],
                               reason: "Indoor \(i + 1) meter", status: "apply")
            indoor[i].update(preserveFrozen: true) {
                $0.selectStock(portraIndex)
                $0.paper = (i == 0) ? "crystal_archive" : nil
                $0.assisted = true
                $0.frozen = dec
                $0.manual = [.exposure: -0.25 * Double(i + 1), .paper: 0.15]
                $0.crop = [0.06, 0.06, 0.88, 0.88]
                $0.finish = Finish(grain: 1.1, halation: 0.8, diffusion: 0.4, gate_mm: 36.0, seed: UInt32(201 + i))
                if i == 0 {
                    $0.storeScan(referenceFinish)
                } else {
                    $0.storeScan(ScanFinish(exposure: -0.10, warmth: 0.08))
                }
            }
        }

        // Configure 5 protected frames: sunset (manual), silhouette, preserve, custom virtual stock, locked edit
        sunset.update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.assisted = false
            $0.storeScan(ScanFinish(warmth: 0.22, saturation: 115.0))
        }
        library.toggleFrameProtection(sunset.id)
        XCTAssertTrue(library.protectionPolicy.isFrameProtected(sunset.id))

        // Verify protection policy persistence across PhotoLibrary reload
        let policyReloaded = PhotoLibrary(file: libraryFile, proofStore: proofStore, presetStore: presetStore)
        XCTAssertTrue(policyReloaded.protectionPolicy.isFrameProtected(sunset.id))

        silhouette.update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.intent = .silhouette
            $0.assisted = false
            $0.storeScan(ScanFinish(contrast: 20.0))
        }

        preserve.update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.intent = .preserve
            $0.assisted = false
            $0.storeScan(ScanFinish(midtones: -12.0))
        }

        let virtualStock = VirtualStock(
            name: "Custom Portra M7",
            parent: portraStock.parent,
            revision: portraStock.revision,
            renderer: portraStock.model,
            transform: Catalog.shared.transform,
            changes: ["r.peak": -5]
        )
        customStock.update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.virtual = virtualStock
            $0.assisted = false
            $0.storeScan(ScanFinish(saturation: 108.0))
        }

        locked.update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.assisted = true
            $0.manual = [.exposure: 0.30]
            $0.pins = [.exposure] // locks = ["film_ev"]
            $0.storeScan(ScanFinish(warmth: -0.05))
        }

        // Configure standalone reversal frames for cross-family skip tests
        slideLabSession.update {
            $0.selectStock(e100Index)
            $0.slideView = "lab_scan"
            $0.assisted = false
            $0.storeScan(ScanFinish(contrast: 8.0))
        }
        slideLightboxSession.update {
            $0.selectStock(e100Index)
            $0.slideView = "lightbox"
            $0.assisted = false
        }

        // Verify eligible target count on the 12-frame mixed roll: 4 daylight + 3 indoor = 7 eligible
        XCTAssertEqual(library.eligibleTargetCount(in: roll.frames), 7)

        let protectedSnapshotsBefore = [sunset, silhouette, preserve, customStock, locked].map(\.edit)

        // MARK: 1. Primary navigation preserves selectedIDs; editing primary alters ONLY primary
        let initialSelection: Set<String> = Set(daylight.map(\.id) + [sunset.id, locked.id])
        library.selectedIDs = initialSelection
        library.setPrimary(daylight[0].id)
        XCTAssertEqual(library.primaryFrameID, daylight[0].id)
        XCTAssertEqual(library.selectedIDs, initialSelection)

        library.movePrimary(by: 1, in: rollSessions)
        XCTAssertEqual(library.primaryFrameID, daylight[1].id)
        XCTAssertEqual(library.selectedIDs, initialSelection, "Moving primary must preserve selectedIDs")

        library.open(daylight[2])
        XCTAssertEqual(library.primaryFrameID, daylight[2].id)
        XCTAssertEqual(library.selectedIDs, initialSelection, "Opening another frame must preserve selectedIDs")
        library.close()

        let othersBeforePrimaryEdit = rollSessions.filter { $0.id != daylight[2].id }.map(\.edit)
        daylight[2].applyScanDraft(ScanFinish(midtones: 4.0, warmth: 0.58))
        XCTAssertEqual(daylight[2].edit.activeScan?.midtones, 4.0)
        XCTAssertEqual(rollSessions.filter { $0.id != daylight[2].id }.map(\.edit), othersBeforePrimaryEdit,
                       "Editing primary must alter ONLY primary")
        // Restore daylight[2] back to clean baseline before batch sequence
        daylight[2].applyScanDraft(ScanFinish(warmth: 0.58))

        // MARK: 2. Copy & Paste single field (highlight_rolloff) + Sync selected settings (contrast, saturation)
        library.copyScanSettings(from: indoor[0], fields: ["highlight_rolloff"])
        let clip = try XCTUnwrap(library.clipboard)
        XCTAssertEqual(clip.fields, ["highlight_rolloff"])

        let d0BeforePaste = daylight[0].edit
        var pasteProposal = try XCTUnwrap(library.proposePaste(to: [daylight[0].id, sunset.id]))
        XCTAssertEqual(pasteProposal.changedCount, 1)
        XCTAssertEqual(pasteProposal.skippedCount, 1)
        let pasteOp = try XCTUnwrap(try library.commitBatchProposal(&pasteProposal))
        XCTAssertEqual(pasteOp.deltas.count, 1)
        XCTAssertEqual(daylight[0].edit.activeScan?.highlight_rolloff, 24.0)
        XCTAssertEqual(daylight[0].edit.activeScan?.warmth, -0.02, "Paste must only change copied field")
        XCTAssertEqual(daylight[0].edit.offset(.exposure), d0BeforePaste.offset(.exposure))
        XCTAssertEqual(daylight[0].edit.crop, d0BeforePaste.crop)
        XCTAssertEqual(daylight[0].edit.finish.seed, d0BeforePaste.finish.seed)
        XCTAssertEqual(daylight[0].activeDecision, d0BeforePaste.frozen)
        XCTAssertEqual(sunset.edit, protectedSnapshotsBefore[0])

        // Undo paste so daylight[0] returns to clean baseline
        let pasteUndo = library.undoLastBatch()
        XCTAssertEqual(pasteUndo.undone, 1)
        XCTAssertEqual(daylight[0].edit, d0BeforePaste)

        // Test Sync selected settings (contrast, saturation) + per-group protection on daylight[1]
        library.toggleGroupProtection(.color, for: daylight[1].id)
        let d0BeforeSync = daylight[0].edit
        let d1BeforeSync = daylight[1].edit
        var syncProposal = try XCTUnwrap(library.proposeSyncSelected(
            from: indoor[0].id,
            to: [indoor[0].id, daylight[0].id, daylight[1].id, sunset.id, silhouette.id],
            fields: ["contrast", "saturation"]
        ))
        // Primary (indoor[0]) is excluded as source; daylight[0] gets both; daylight[1] gets contrast only (color group protected); sunset & silhouette skipped
        XCTAssertEqual(syncProposal.items.count, 4)
        XCTAssertEqual(syncProposal.changedCount, 2)
        XCTAssertEqual(syncProposal.skippedCount, 2)
        let d1SyncItem = try XCTUnwrap(syncProposal.items.first { $0.frameID == daylight[1].id })
        XCTAssertTrue(d1SyncItem.protectedFields.contains("saturation"))
        XCTAssertEqual(d1SyncItem.afterScan.contrast, 12.0)
        XCTAssertEqual(d1SyncItem.afterScan.saturation, 100.0, "Group-protected Color field must stay untouched")

        // Also test per-frame exclusion in review before applying
        if let idx = syncProposal.items.firstIndex(where: { $0.frameID == daylight[1].id }) {
            syncProposal.items[idx].excluded = true
        }
        XCTAssertEqual(syncProposal.excludedCount, 1)
        XCTAssertEqual(syncProposal.applyCount, 1)
        _ = try library.commitBatchProposal(&syncProposal)
        XCTAssertEqual(daylight[0].edit.activeScan?.contrast, 12.0)
        XCTAssertEqual(daylight[0].edit.activeScan?.saturation, 92.0)
        XCTAssertEqual(daylight[0].edit.offset(.exposure), d0BeforeSync.offset(.exposure))
        XCTAssertEqual(daylight[0].edit.crop, d0BeforeSync.crop)
        XCTAssertEqual(daylight[0].edit.finish.seed, d0BeforeSync.finish.seed)
        XCTAssertEqual(daylight[0].activeDecision, d0BeforeSync.frozen)
        XCTAssertEqual(daylight[1].edit, d1BeforeSync, "Excluded frame must not be modified")

        // Clean up group protection & undo sync before main mixed-roll workflow
        library.toggleGroupProtection(.color, for: daylight[1].id)
        _ = library.undoLastBatch()
        XCTAssertEqual(daylight[0].edit, d0BeforeSync)

        // MARK: 3. Match reference finish on indoor frames (cross-family skip + opt-in includeOutput)
        library.pinReferenceFinish(from: indoor[0])
        let pinned = try XCTUnwrap(library.pinnedReference)
        XCTAssertEqual(pinned.frameID, indoor[0].id)
        XCTAssertEqual(pinned.outputID, "crystal_archive")
        XCTAssertEqual(pinned.finish, referenceFinish)

        // Verify reference is truly frozen even if source frame is subsequently tweaked
        let indoor0SavedEdit = indoor[0].edit
        indoor[0].applyScanDraft(ScanFinish(exposure: -0.50, warmth: 0.40), outputPaper: "crystal_archive")
        XCTAssertEqual(library.pinnedReference?.finish, referenceFinish, "Pinned reference finish must remain frozen")
        indoor[0].update(replay: true, preserveFrozen: true, manageScan: false) { $0 = indoor0SavedEdit }

        // Default includeOutput = false keeps targets on Endura and skips slide frames across families
        let matchNoOutput = try XCTUnwrap(library.proposeMatchReference(
            to: [indoor[1].id, indoor[2].id, slideLabSession.id, slideLightboxSession.id, sunset.id, customStock.id],
            includeOutput: false
        ))
        XCTAssertEqual(matchNoOutput.changedCount, 2)
        XCTAssertEqual(matchNoOutput.skippedCount, 4)
        let slideLabItem = try XCTUnwrap(matchNoOutput.items.first { $0.frameID == slideLabSession.id })
        if case .skipped(let reason) = slideLabItem.outcome {
            XCTAssertTrue(reason.contains("Incompatible material"), "Slide on Lab Scan must be skipped across material family: \(reason)")
        } else {
            XCTFail("Expected slideLabSession to be skipped")
        }
        let slideLightboxItem = try XCTUnwrap(matchNoOutput.items.first { $0.frameID == slideLightboxSession.id })
        if case .skipped(let reason) = slideLightboxItem.outcome {
            XCTAssertTrue(reason.contains("Lightbox"), "Slide on Lightbox must be skipped: \(reason)")
        } else {
            XCTFail("Expected slideLightboxSession to be skipped")
        }
        let indoor1NoOutItem = try XCTUnwrap(matchNoOutput.items.first { $0.frameID == indoor[1].id })
        XCTAssertEqual(indoor1NoOutItem.afterOutputID, "endura", "Output must stay unchanged when includeOutput is false")
        XCTAssertEqual(indoor1NoOutItem.afterScan, referenceFinish)

        // Explicit opt-in includeOutput = true switches indoor[1] & indoor[2] to Crystal Archive + matched finish
        let indoor1Before = indoor[1].edit
        let indoor2Before = indoor[2].edit
        var matchWithOutput = try XCTUnwrap(library.proposeMatchReference(
            to: [indoor[1].id, indoor[2].id, slideLabSession.id],
            includeOutput: true
        ))
        XCTAssertEqual(matchWithOutput.includeOutput, true)
        XCTAssertEqual(matchWithOutput.changedCount, 2)
        XCTAssertEqual(matchWithOutput.skippedCount, 1)
        let indoorMatchOp = try XCTUnwrap(try library.commitBatchProposal(&matchWithOutput))
        XCTAssertEqual(indoorMatchOp.deltas.count, 2)
        for (session, before) in [(indoor[1], indoor1Before), (indoor[2], indoor2Before)] {
            XCTAssertEqual(session.edit.scanOutputID, "crystal_archive")
            XCTAssertEqual(session.edit.activeScan, referenceFinish)
            XCTAssertEqual(session.edit.offset(.exposure), before.offset(.exposure))
            XCTAssertEqual(session.edit.crop, before.crop)
            XCTAssertEqual(session.edit.finish.seed, before.finish.seed)
            XCTAssertEqual(session.activeDecision, before.frozen, "Lab Tech decision must be preserved across output match")
        }
        let indoor1MatchedEdit = indoor[1].edit
        let indoor2MatchedEdit = indoor[2].edit

        // MARK: 4. Preview & Cancel + Stale-Revision Recheck + Atomic Rollback
        let daylightAndProtectedIDs = (daylight + [sunset, silhouette, preserve, customStock, locked]).map(\.id)
        let allEditsBeforeDaylight = rollSessions.map(\.edit)

        // Preview & Cancel (never commit)
        let previewCancelled = library.proposeAdjustSelection(
            targetIDs: daylightAndProtectedIDs,
            deltas: ["warmth": 0.05],
            sourceLabel: "Daylight +0.05 warmth"
        )
        XCTAssertEqual(previewCancelled.changedCount, 3)
        XCTAssertEqual(previewCancelled.limitedCount, 1)
        XCTAssertEqual(previewCancelled.skippedCount, 5)
        XCTAssertEqual(rollSessions.map(\.edit), allEditsBeforeDaylight, "Preview & Cancel must leave every frame untouched")

        // Stale-revision recheck: mutate daylight[1] after proposal creation -> commit must refuse!
        var staleProposal = library.proposeAdjustSelection(
            targetIDs: daylightAndProtectedIDs,
            deltas: ["warmth": 0.05],
            sourceLabel: "Daylight +0.05 warmth"
        )
        let d1CleanEdit = daylight[1].edit
        daylight[1].applyScanDraft(ScanFinish(midtones: 9.0, warmth: 0.00))
        let liveMap = Dictionary(uniqueKeysWithValues: rollSessions.map { ($0.id, library.batchSnapshot(for: $0)) })
        let detectedStale = staleProposal.recheckRevisions(against: liveMap)
        XCTAssertEqual(detectedStale, [daylight[1].id])
        XCTAssertThrowsError(try library.commitBatchProposal(&staleProposal)) { err in
            XCTAssertEqual(err as? BatchCommitError, .staleRevisions([daylight[1].id]))
        }
        // Verify ZERO frames were overwritten by the refused commit
        XCTAssertEqual(daylight[0].edit.activeScan?.warmth ?? 0, -0.02, accuracy: 1e-6)
        XCTAssertEqual(daylight[1].edit.activeScan?.midtones ?? 0, 9.0, accuracy: 1e-6)
        XCTAssertEqual(daylight[2].edit.activeScan?.warmth ?? 0, 0.58, accuracy: 1e-6)
        // Restore daylight[1] before atomic rollback & final commit
        daylight[1].update(replay: true, preserveFrozen: true, manageScan: false) { $0 = d1CleanEdit }

        // Verify atomic rollback if a write fails mid-batch
        let undoCountBeforeFail = library.batchUndoStack.count
        var failingProposal = library.proposeAdjustSelection(
            targetIDs: daylightAndProtectedIDs,
            deltas: ["warmth": 0.05],
            sourceLabel: "Daylight +0.05 warmth"
        )
        var writesAttempted = 0
        library.batchWriteValidator = { _, _ in
            writesAttempted += 1
            if writesAttempted == 2 { throw Failure("Simulated disk full") }
        }
        XCTAssertThrowsError(try library.commitBatchProposal(&failingProposal)) { err in
            guard case .commitFailed = err as? BatchCommitError else {
                XCTFail("Expected BatchCommitError.commitFailed, got \(err)")
                return
            }
        }
        library.batchWriteValidator = nil
        XCTAssertEqual(rollSessions.map(\.edit), allEditsBeforeDaylight, "Failed commit must atomically roll back all staged frames")
        XCTAssertEqual(library.batchUndoStack.count, undoCountBeforeFail)

        // MARK: 5. Adjust selection (+0.05 scan warmth) on daylight + all 5 protected frames
        let historyCountsBefore = daylight.map { $0.historyRecord.entries.count }
        var daylightProposal = library.proposeAdjustSelection(
            targetIDs: daylightAndProtectedIDs,
            deltas: ["warmth": 0.05],
            sourceLabel: "Daylight +0.05 warmth"
        )
        XCTAssertEqual(daylightProposal.changedCount, 3)
        XCTAssertEqual(daylightProposal.limitedCount, 1)
        XCTAssertEqual(daylightProposal.skippedCount, 5)
        let limitedItem = try XCTUnwrap(daylightProposal.items.first { $0.frameID == daylight[2].id })
        XCTAssertEqual(limitedItem.outcome, .limited)
        let limitDetail = try XCTUnwrap(limitedItem.limitedFields.first { $0.field == "warmth" })
        XCTAssertEqual(limitDetail.requested, 0.63, accuracy: 1e-6)
        XCTAssertEqual(limitDetail.effective, 0.60, accuracy: 1e-6)

        let daylightOp = try XCTUnwrap(try library.commitBatchProposal(&daylightProposal))
        XCTAssertEqual(daylightOp.deltas.count, 4)
        XCTAssertEqual(library.batchAuditLog.first?.affectedFrames, 4)

        XCTAssertEqual(daylight[0].edit.activeScan?.warmth ?? 0, 0.03, accuracy: 1e-6)
        XCTAssertEqual(daylight[1].edit.activeScan?.warmth ?? 0, 0.05, accuracy: 1e-6)
        XCTAssertEqual(daylight[2].edit.activeScan?.warmth ?? 0, 0.60, accuracy: 1e-6)
        XCTAssertEqual(daylight[3].edit.activeScan?.warmth ?? 0, 0.09, accuracy: 1e-6)
        // Verify persistent history recorded on each modified frame
        for i in 0..<4 {
            XCTAssertGreaterThan(daylight[i].historyRecord.entries.count, historyCountsBefore[i])
        }
        // Verify ALL 5 protected frames (sunset, silhouette, preserve, custom stock, locked) are 100% untouched
        XCTAssertEqual([sunset, silhouette, preserve, customStock, locked].map(\.edit), protectedSnapshotsBefore,
                       "All 5 protected frames must stay 100% untouched by batch adjustments")

        // Verify Hold Bypass renders unadjusted image distinct from Scan-adjusted image
        library.contactBypassHeld = true
        let finishedImg = try await cpu.develop(daylight[2].frame, daylight[2].edit)
        let bypassedImg = try await cpu.develop(daylight[2].frame, daylight[2].edit.withScanBypassed)
        XCTAssertGreaterThan(maxChannelDiff(finishedImg, bypassedImg), 0, "Bypassed contact preview must differ from Scan finish")
        library.contactBypassHeld = false

        // MARK: 6. Single-step Group Undo + Redo (and preserving newer unrelated edits)
        let undoDaylight = library.undoLastBatch()
        XCTAssertEqual(undoDaylight.undone, 4)
        XCTAssertTrue(undoDaylight.preservedNewer.isEmpty)
        XCTAssertEqual(daylight[0].edit.activeScan?.warmth ?? 0, -0.02, accuracy: 1e-6)
        XCTAssertEqual(daylight[1].edit.activeScan?.warmth ?? 0, 0.00, accuracy: 1e-6)
        XCTAssertEqual(daylight[2].edit.activeScan?.warmth ?? 0, 0.58, accuracy: 1e-6)
        XCTAssertEqual(daylight[3].edit.activeScan?.warmth ?? 0, 0.04, accuracy: 1e-6)
        // Verify indoor match STILL remains intact after undoing daylight batch!
        XCTAssertEqual(indoor[1].edit, indoor1MatchedEdit, "Indoor match must remain intact after undoing daylight nudge")
        XCTAssertEqual(indoor[2].edit, indoor2MatchedEdit, "Indoor match must remain intact after undoing daylight nudge")

        // Redo daylight batch in ONE step
        let redoDaylight = library.redoLastBatch()
        XCTAssertEqual(redoDaylight.redone, 4)
        XCTAssertTrue(redoDaylight.preservedNewer.isEmpty)
        XCTAssertEqual(daylight[0].edit.activeScan?.warmth ?? 0, 0.03, accuracy: 1e-6)
        XCTAssertEqual(daylight[1].edit.activeScan?.warmth ?? 0, 0.05, accuracy: 1e-6)
        XCTAssertEqual(daylight[2].edit.activeScan?.warmth ?? 0, 0.60, accuracy: 1e-6)
        XCTAssertEqual(daylight[3].edit.activeScan?.warmth ?? 0, 0.09, accuracy: 1e-6)

        // Newer unrelated edit on daylight[0] must be preserved if the earlier daylight batch is undone
        var newerScan = daylight[0].edit.activeScan ?? .identity
        newerScan.midtones = 18.0
        daylight[0].applyScanDraft(newerScan)
        let partialUndo = library.undoLastBatch()
        XCTAssertEqual(partialUndo.undone, 3)
        XCTAssertEqual(partialUndo.preservedNewer, [daylight[0].id])
        XCTAssertEqual(daylight[0].edit.activeScan?.warmth ?? 0, 0.03, accuracy: 1e-6, "Newer edit on daylight[0] must be preserved")
        XCTAssertEqual(daylight[0].edit.activeScan?.midtones ?? 0, 18.0, accuracy: 1e-6)
        XCTAssertEqual(daylight[1].edit.activeScan?.warmth ?? 0, 0.00, accuracy: 1e-6)
        XCTAssertEqual(daylight[2].edit.activeScan?.warmth ?? 0, 0.58, accuracy: 1e-6)
        XCTAssertEqual(daylight[3].edit.activeScan?.warmth ?? 0, 0.04, accuracy: 1e-6)

        // Redoing skips daylight[0] (whose revision diverged) and restores daylight[1..3]
        let partialRedo = library.redoLastBatch()
        XCTAssertEqual(partialRedo.redone, 3)
        XCTAssertEqual(partialRedo.preservedNewer, [daylight[0].id])
        XCTAssertEqual(daylight[0].edit.activeScan?.midtones ?? 0, 18.0, accuracy: 1e-6)
        XCTAssertEqual(daylight[1].edit.activeScan?.warmth ?? 0, 0.05, accuracy: 1e-6)

        // MARK: 7. Independent export after roll removal
        let member = indoor[1]
        let expectedNativePixels = try await cpu.develop(member.frame, member.edit, resolution: .native)
        library.separate([member.id])
        XCTAssertNil(library.owner(member), "Separated member must no longer belong to the roll")

        let exported = try await cpu.export(member.frame, member.edit, format: .tiff, sidecar: true)
        defer { try? fm.removeItem(at: exported[0].deletingLastPathComponent()) }
        let sidecarObj = try XCTUnwrap(JSONSerialization.jsonObject(with: try Data(contentsOf: exported[1])) as? [String: Any])
        XCTAssertEqual(sidecarObj["schema"] as? String, ScanFinish.schemaV2)

        // Replay the sidecar completely independently (no roll, no library) and verify bit-identical pixels
        let replayedEdit = try await cpu.readRecipe(exported[1], for: member.frame)
        XCTAssertEqual(replayedEdit.scanOutputID, "crystal_archive")
        XCTAssertEqual(replayedEdit.activeScan, referenceFinish)
        let replayedPixels = try await cpu.develop(member.frame, replayedEdit, resolution: .native)
        XCTAssertEqual(maxChannelDiff(expectedNativePixels, replayedPixels), 0,
                       "Separated member must export and reproduce bit-for-bit identically without the roll")
    }

    /// Milestone 8 acceptance check: on-device scene evidence + pre-scan cast measurement,
    /// lighting-group clustering independent of roll stock, sudden scene-change & exception
    /// detection (Apply / Hold / Abstain), manual Split/Merge/Exclude, balance source switching
    /// + strength + bounded per-frame refinement, explicit acceptance preserving local exposure/
    /// density/Lab Tech, immutability across later group edits, and single-step group Undo/Redo.
    func testScanMilestone8LightingGroups() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("fc-m8-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let cpu = Darkroom(backend: .cpu)
        let portraIndex = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "negative" })
        let e100Index = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "ektachrome100" })
        let portraStock = Catalog.shared.stocks[portraIndex]

        // MARK: (a) On-device Darkroom.measureLightEvidence on real sample frame (read-only)
        let sampleFrame = try await fixture()
        let sampleSession = Session(sampleFrame)
        let frozenDecision = Decision(
            delta: ["film_ev": 0.15, "print_ev": -0.08, "warmth": -0.02, "tint": 0.01],
            reason: "Sample frozen Lab Tech decision",
            status: "apply"
        )
        sampleSession.update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.assisted = true
            $0.frozen = frozenDecision
            $0.manual = [.exposure: 0.25, .paper: -0.10]
            $0.storeScan(ScanFinish(midtones: 6.0, warmth: -0.03, tint: 0.01))
        }
        let sampleEditBefore = sampleSession.edit
        let sampleDecisionBefore = sampleSession.activeDecision

        let measured = try await cpu.measureLightEvidence(
            frame: sampleSession.frame,
            edit: sampleSession.edit,
            decision: sampleSession.activeDecision
        )
        XCTAssertEqual(measured.frame_id, sampleFrame.id)
        XCTAssertEqual(measured.material, "negative")
        XCTAssertEqual(measured.output_id, "endura")
        XCTAssertTrue(measured.scene_warmth.isFinite)
        XCTAssertTrue(measured.scene_tint.isFinite)
        XCTAssertTrue(measured.confidence.isFinite && measured.confidence >= 0 && measured.confidence <= 1)
        XCTAssertTrue(measured.support.isFinite && measured.support >= 0 && measured.support <= 1)
        XCTAssertTrue(measured.spread.isFinite && measured.spread >= 0)
        XCTAssertTrue(measured.regional_disagreement.isFinite && measured.regional_disagreement >= 0)
        XCTAssertTrue(measured.edge_disagreement.isFinite && measured.edge_disagreement >= 0)
        XCTAssertTrue(measured.dark_fraction.isFinite && measured.dark_fraction >= 0 && measured.dark_fraction <= 1)
        XCTAssertTrue(measured.highlight_fraction.isFinite && measured.highlight_fraction >= 0 && measured.highlight_fraction <= 1)
        XCTAssertTrue(measured.ev_p50.isFinite)
        XCTAssertTrue(measured.suggested_warmth.isFinite && abs(measured.suggested_warmth) <= 0.60 + 1e-6)
        XCTAssertTrue(measured.suggested_tint.isFinite && abs(measured.suggested_tint) <= 0.45 + 1e-6)
        XCTAssertEqual(measured.current_warmth, -0.03, accuracy: 1e-6)
        XCTAssertEqual(measured.current_tint, 0.01, accuracy: 1e-6)
        XCTAssertEqual(sampleSession.edit, sampleEditBefore, "measureLightEvidence must not mutate active edits")
        XCTAssertEqual(sampleSession.activeDecision, sampleDecisionBefore, "measureLightEvidence must not mutate Lab Tech decisions")

        // Verify untouched Reversal Lightbox produces non-reliable pre-scan cast & Abstain (.unsupportedOutput)
        var lightboxEdit = Edit.fresh(for: sampleFrame)
        lightboxEdit.selectStock(e100Index)
        lightboxEdit.slideView = "lightbox"
        lightboxEdit.assisted = false
        let lightboxEvidence = try await cpu.measureLightEvidence(frame: sampleFrame, edit: lightboxEdit)
        XCTAssertEqual(lightboxEvidence.material, "reversal")
        XCTAssertEqual(lightboxEvidence.output_id, "lightbox")
        XCTAssertFalse(lightboxEvidence.suggest_reliable)
        XCTAssertEqual(lightboxEvidence.suggested_warmth, 0.0, accuracy: 1e-9)
        XCTAssertEqual(lightboxEvidence.suggested_tint, 0.0, accuracy: 1e-9)
        let lightboxRes = LightingGroupAnalyzer.analyze(frames: [lightboxEvidence])
        XCTAssertEqual(lightboxRes.proposals.first?.status, .abstain)
        XCTAssertTrue(lightboxRes.proposals.first?.exceptions.contains(.unsupportedOutput) == true)

        // MARK: (b) Clustering independent of roll stock + sudden scene jump + all exception flags
        func makeEvidence(
            id: String,
            title: String,
            material: String = "negative",
            outputID: String = "endura",
            sceneW: Double,
            sceneT: Double = 0.0,
            conf: Double = 0.78,
            support: Double = 0.28,
            spread: Double = 0.06,
            regional: Double = 0.05,
            mixed: Bool = false,
            darkFrac: Double = 0.05,
            highFrac: Double = 0.02,
            evP50: Double = 0.0,
            sugW: Double = -0.10,
            sugT: Double = 0.02,
            sugRel: Bool = true,
            curW: Double = 0.0,
            curT: Double = 0.0,
            intent: String = "auto",
            locks: [String] = [],
            isProtected: Bool = false,
            isVirtual: Bool = false,
            isOverride: Bool = false
        ) -> FrameLightEvidence {
            FrameLightEvidence(
                frame_id: id,
                title: title,
                material: material,
                stock_id: "negative",
                stock_name: "Portra 400",
                output_id: outputID,
                output_label: ScanOutputLabels.title(for: outputID),
                scene_warmth: sceneW,
                scene_tint: sceneT,
                confidence: conf,
                support: support,
                spread: spread,
                regional_disagreement: regional,
                edge_disagreement: 0.04,
                mixed: mixed,
                dark_fraction: darkFrac,
                highlight_fraction: highFrac,
                ev_p50: evP50,
                suggested_warmth: sugW,
                suggested_tint: sugT,
                suggest_reliable: sugRel,
                current_warmth: curW,
                current_tint: curT,
                intent: intent,
                locks: locks,
                is_protected: isProtected,
                is_virtual: isVirtual,
                is_individual_override: isOverride
            )
        }

        // Every frame shares the EXACT same roll stock ("negative" / Portra 400)
        let rollEvidence: [FrameLightEvidence] = [
            makeEvidence(id: "day-1", title: "Daylight 1", sceneW: 0.01, sceneT: 0.00, conf: 0.78, evP50: 0.0, sugW: -0.10, sugT: 0.02),
            makeEvidence(id: "day-2", title: "Daylight 2", sceneW: -0.01, sceneT: 0.01, conf: 0.82, evP50: 0.1, sugW: -0.12, sugT: 0.02),
            makeEvidence(id: "day-3", title: "Daylight 3", sceneW: 0.02, sceneT: -0.01, conf: 0.74, evP50: -0.1, sugW: -0.25, sugT: 0.03, curW: 0.02),
            // Sudden chroma + EV jump into Tungsten sequence on the same roll stock
            makeEvidence(id: "tung-1", title: "Tungsten 1", sceneW: 0.33, sceneT: 0.03, conf: 0.76, evP50: -2.4, sugW: -0.34, sugT: 0.05),
            makeEvidence(id: "tung-2", title: "Tungsten 2", sceneW: 0.35, sceneT: 0.02, conf: 0.80, evP50: -2.3, sugW: -0.38, sugT: 0.05),
            makeEvidence(id: "tung-3", title: "Tungsten 3", sceneW: 0.34, sceneT: 0.04, conf: 0.72, evP50: -2.5, sugW: -0.36, sugT: 0.04),
            // Exceptions sharing the same roll stock
            makeEvidence(id: "mixed", title: "Mixed Light", sceneW: 0.01, conf: 0.0, spread: 0.22, regional: 0.24, mixed: true, sugW: -0.05, sugRel: false),
            makeEvidence(id: "low-neutrals", title: "Low Neutrals", sceneW: 0.00, conf: 0.08, support: 0.01, sugW: 0.0, sugRel: false),
            makeEvidence(id: "diff-output", title: "Crystal Archive", outputID: "crystal_archive", sceneW: 0.01, conf: 0.76, sugW: -0.11, sugT: 0.02),
            makeEvidence(id: "clipped", title: "Clipped Highs", sceneW: 0.01, conf: 0.65, highFrac: 0.26, sugW: -0.10, sugT: 0.01),
            makeEvidence(id: "locked", title: "Locked Edit", sceneW: 0.01, conf: 0.75, sugW: -0.11, locks: ["film_ev"]),
            makeEvidence(id: "preserve", title: "Preserve Intent", sceneW: 0.01, conf: 0.75, sugW: -0.11, intent: "preserve"),
            makeEvidence(id: "silhouette", title: "Silhouette Intent", sceneW: 0.01, conf: 0.75, sugW: -0.11, intent: "silhouette"),
        ]

        let analyzed = LightingGroupAnalyzer.analyze(frames: rollEvidence)
        let propByID = Dictionary(uniqueKeysWithValues: analyzed.proposals.map { ($0.frameID, $0) })

        // Daylight and Tungsten must separate into distinct lighting groups despite identical roll stock
        let dayGroup = try XCTUnwrap(analyzed.groups.first { $0.memberIDs.contains("day-1") })
        let tungGroup = try XCTUnwrap(analyzed.groups.first { $0.memberIDs.contains("tung-1") })
        let diffOutGroup = try XCTUnwrap(analyzed.groups.first { $0.memberIDs.contains("diff-output") })
        XCTAssertNotEqual(dayGroup.id, tungGroup.id, "Daylight and Tungsten must cluster separately even on one roll stock")
        XCTAssertNotEqual(dayGroup.id, diffOutGroup.id, "Different outputs must not auto-cluster together")
        XCTAssertEqual(Set(dayGroup.contributorIDs), Set(["day-1", "day-2", "day-3"]))
        XCTAssertEqual(Set(tungGroup.contributorIDs), Set(["tung-1", "tung-2", "tung-3"]))

        // Sudden scene change detected at Tungsten boundary
        XCTAssertTrue(analyzed.suddenBoundaries.contains("tung-1"))
        XCTAssertTrue(propByID["tung-1"]?.exceptions.contains(.suddenSceneChange) == true)

        // Check Apply / Hold / Abstain & exception flags
        for id in ["day-1", "day-2", "day-3", "tung-1", "tung-2", "tung-3"] {
            XCTAssertEqual(propByID[id]?.status, .apply, "\(id) should Apply")
        }
        XCTAssertEqual(dayGroup.groupWarmth, -0.12 * 0.80, accuracy: 1e-6)
        XCTAssertEqual(dayGroup.groupTint, 0.02 * 0.80, accuracy: 1e-6)
        XCTAssertEqual(tungGroup.groupWarmth, -0.36 * 0.80, accuracy: 1e-6)

        XCTAssertEqual(propByID["mixed"]?.status, .abstain)
        XCTAssertTrue(propByID["mixed"]?.exceptions.contains(.mixedLight) == true)
        XCTAssertFalse(dayGroup.contributorIDs.contains("mixed"))

        XCTAssertTrue(propByID["low-neutrals"]?.exceptions.contains(.insufficientNeutrals) == true)
        XCTAssertFalse(dayGroup.contributorIDs.contains("low-neutrals"))

        XCTAssertEqual(propByID["diff-output"]?.status, .abstain)

        XCTAssertEqual(propByID["clipped"]?.status, .abstain)
        XCTAssertTrue(propByID["clipped"]?.exceptions.contains(.clippedSamples) == true)
        XCTAssertFalse(dayGroup.contributorIDs.contains("clipped"))

        XCTAssertEqual(propByID["locked"]?.status, .hold)
        XCTAssertTrue(propByID["locked"]?.exceptions.contains(.lockedEdit) == true)
        XCTAssertFalse(dayGroup.contributorIDs.contains("locked"))

        XCTAssertEqual(propByID["preserve"]?.status, .hold)
        XCTAssertTrue(propByID["preserve"]?.exceptions.contains(.protectedIntent) == true)
        XCTAssertFalse(dayGroup.contributorIDs.contains("preserve"))

        XCTAssertEqual(propByID["silhouette"]?.status, .hold)
        XCTAssertTrue(propByID["silhouette"]?.exceptions.contains(.protectedIntent) == true)
        XCTAssertFalse(dayGroup.contributorIDs.contains("silhouette"))

        // MARK: (c) Manual Split, Merge, Exclude + Source Modes + Strength + Per-frame Refinement
        let basePartitions = analyzed.groups.map(\.memberIDs)

        // Manual Split: move day-3 into its own group -> solo group abstains, remaining daylight group re-evaluates
        let splitPartitions = LightingGroupAnalyzer.splitGroups(basePartitions, moving: Set(["day-3"]))
        XCTAssertEqual(splitPartitions.count, basePartitions.count + 1)
        let splitRes = LightingGroupAnalyzer.analyze(frames: rollEvidence, manualGroups: splitPartitions)
        let splitProps = Dictionary(uniqueKeysWithValues: splitRes.proposals.map { ($0.frameID, $0) })
        let splitDayGroup = try XCTUnwrap(splitRes.groups.first { $0.memberIDs.contains("day-1") })
        XCTAssertTrue(splitDayGroup.isManual)
        XCTAssertEqual(Set(splitDayGroup.contributorIDs), Set(["day-1", "day-2"]))
        XCTAssertEqual(splitProps["day-3"]?.status, .abstain, "Single split-out frame needs >= 2 agreeing frames for group consensus")

        // Manual Merge: merge diff-output (Crystal Archive) into Endura daylight group -> flagged .differentOutput + .abstain
        let dayIdx = try XCTUnwrap(analyzed.groups.firstIndex { $0.id == dayGroup.id })
        let diffIdx = try XCTUnwrap(analyzed.groups.firstIndex { $0.id == diffOutGroup.id })
        let mergedPartitions = LightingGroupAnalyzer.mergeGroups(basePartitions, indices: Set([dayIdx, diffIdx]))
        XCTAssertEqual(mergedPartitions.count, basePartitions.count - 1)
        let mergedRes = LightingGroupAnalyzer.analyze(frames: rollEvidence, manualGroups: mergedPartitions)
        let mergedProps = Dictionary(uniqueKeysWithValues: mergedRes.proposals.map { ($0.frameID, $0) })
        XCTAssertEqual(mergedProps["diff-output"]?.status, .abstain)
        XCTAssertTrue(mergedProps["diff-output"]?.exceptions.contains(.differentOutput) == true)

        // Manual Exclude: exclude day-2 -> becomes Hold and group median re-evaluates from day-1 & day-3 only
        let exclRes = LightingGroupAnalyzer.analyze(frames: rollEvidence, excludedIDs: Set(["day-2"]))
        let exclProps = Dictionary(uniqueKeysWithValues: exclRes.proposals.map { ($0.frameID, $0) })
        let exclDayGroup = try XCTUnwrap(exclRes.groups.first { $0.memberIDs.contains("day-1") })
        XCTAssertEqual(exclProps["day-2"]?.status, .hold)
        XCTAssertTrue(exclProps["day-2"]?.excluded == true)
        XCTAssertEqual(Set(exclDayGroup.contributorIDs), Set(["day-1", "day-3"]))
        XCTAssertEqual(exclDayGroup.groupWarmth, -0.10 * 0.80, accuracy: 1e-6, "Excluding day-2 must re-evaluate group balance cleanly")

        // Source Mode: This frame (individual neutral suggestion; low-neutrals abstains)
        let thisFrameRes = LightingGroupAnalyzer.analyze(frames: rollEvidence, sourceMode: .thisFrame)
        let thisProps = Dictionary(uniqueKeysWithValues: thisFrameRes.proposals.map { ($0.frameID, $0) })
        XCTAssertEqual(thisProps["day-3"]?.status, .apply)
        XCTAssertEqual(thisProps["day-3"]?.targetWarmth ?? 0, -0.25 * 0.80, accuracy: 1e-6)
        XCTAssertEqual(thisProps["low-neutrals"]?.status, .abstain, "This-frame mode must abstain when neutral evidence is insufficient")

        // Source Mode: Reference frame (uses reference's saved W/T; incompatible material abstains)
        let refFrames = [
            makeEvidence(id: "ref-neg", title: "Ref Negative", sceneW: 0.0, curW: -0.15, curT: 0.04),
            makeEvidence(id: "target-neg", title: "Target Negative", sceneW: 0.0, curW: 0.00, curT: 0.00),
            makeEvidence(id: "target-slide", title: "Target Slide", material: "reversal", outputID: "lab_scan", sceneW: 0.0, curW: 0.00, curT: 0.00),
        ]
        let refRes = LightingGroupAnalyzer.analyze(frames: refFrames, sourceMode: .referenceFrame, referenceID: "ref-neg", strength: 1.0)
        let refProps = Dictionary(uniqueKeysWithValues: refRes.proposals.map { ($0.frameID, $0) })
        XCTAssertEqual(refProps["target-neg"]?.status, .apply)
        XCTAssertEqual(refProps["target-neg"]?.targetWarmth ?? 0, -0.15, accuracy: 1e-6)
        XCTAssertEqual(refProps["target-neg"]?.targetTint ?? 0, 0.04, accuracy: 1e-6)
        XCTAssertEqual(refProps["target-slide"]?.status, .abstain, "Reference mode must abstain across incompatible material families")

        // Strength 50% vs 100% + Per-frame Refinement
        let halfRes = LightingGroupAnalyzer.analyze(frames: rollEvidence, sourceMode: .lightingGroup, strength: 0.5)
        let halfProps = Dictionary(uniqueKeysWithValues: halfRes.proposals.map { ($0.frameID, $0) })
        let fullDay1W = try XCTUnwrap(propByID["day-1"]?.targetWarmth)
        let halfDay1W = try XCTUnwrap(halfProps["day-1"]?.targetWarmth)
        XCTAssertEqual(halfDay1W, 0.5 * fullDay1W, accuracy: 1e-6, "50% strength must move halfway from current to 100% group target")

        let refinedRes = LightingGroupAnalyzer.analyze(frames: rollEvidence, sourceMode: .lightingGroup, strength: 1.0, allowRefinement: true)
        let refinedProps = Dictionary(uniqueKeysWithValues: refinedRes.proposals.map { ($0.frameID, $0) })
        let baseDay3W = try XCTUnwrap(propByID["day-3"]?.targetWarmth)
        let refinedDay3W = try XCTUnwrap(refinedProps["day-3"]?.targetWarmth)
        XCTAssertLessThan(refinedDay3W, baseDay3W, "Per-frame refinement should nudge high-confidence day-3 toward its cooler individual suggestion")
        XCTAssertLessThanOrEqual(abs(refinedDay3W - baseDay3W), LightingGroupAnalyzer.maxRefinementStep + 1e-6)

        // MARK: (d) Explicit Acceptance via commitBatchProposal, Immutability & Single-Step Undo/Redo
        func makeLocalFrame(name: String, r: CGFloat, g: CGFloat, b: CGFloat) async throws -> Frame {
            let url = tempDir.appendingPathComponent("\(name)-\(UUID().uuidString).png")
            let data = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 48)).pngData { ctx in
                UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 72, height: 48))
                UIColor(red: min(1, r + 0.15), green: min(1, g + 0.12), blue: min(1, b + 0.10), alpha: 1).setFill()
                ctx.fill(CGRect(x: 14, y: 10, width: 44, height: 28))
            }
            try data.write(to: url)
            return try await Darkroom.shared.importPhoto(url, name: name)
        }

        let liveFrames: [Frame] = [
            try await makeLocalFrame(name: "Day A", r: 0.45, g: 0.47, b: 0.50),
            try await makeLocalFrame(name: "Day B", r: 0.46, g: 0.48, b: 0.50),
            try await makeLocalFrame(name: "Tung A", r: 0.62, g: 0.46, b: 0.30),
            try await makeLocalFrame(name: "Tung B", r: 0.64, g: 0.45, b: 0.29),
            try await makeLocalFrame(name: "Locked Frame", r: 0.48, g: 0.48, b: 0.48),
            try await makeLocalFrame(name: "Preserve Frame", r: 0.50, g: 0.49, b: 0.47),
            try await makeLocalFrame(name: "Silhouette Frame", r: 0.12, g: 0.12, b: 0.12),
        ]
        defer {
            for f in liveFrames where !f.example && Session.testing {
                try? fm.removeItem(at: f.folder)
            }
        }

        let libraryFile = tempDir.appendingPathComponent("library-m8.json")
        let proofStore = ProofStore(fileURL: tempDir.appendingPathComponent("proof-history-m8.json"))
        let presetStore = PresetStore(fileURL: tempDir.appendingPathComponent("scan-presets-m8.json"))
        let library = PhotoLibrary(file: libraryFile, proofStore: proofStore, presetStore: presetStore)
        try library.load(liveFrames)

        library.group(library.sessions, name: "M8 Mixed Roll", stockID: portraStock.id, fresh: Set(library.sessions.map(\.id)))
        let roll = try XCTUnwrap(library.sheet)
        let s = library.sessions

        // Configure distinct local exposure, paper density, Lab Tech decisions, and non-color Scan values
        for i in 0..<4 {
            let dec = Decision(delta: ["film_ev": 0.08 * Double(i + 1), "print_ev": -0.05 * Double(i + 1)],
                               reason: "Frame \(i) local Lab Tech", status: "apply")
            s[i].update(preserveFrozen: true) {
                $0.selectStock(portraIndex)
                $0.paper = nil
                $0.assisted = true
                $0.frozen = dec
                $0.manual = [.exposure: 0.30 - 0.15 * Double(i), .paper: -0.10 + 0.08 * Double(i)]
                $0.crop = [0.05, 0.05, 0.90, 0.90]
                $0.finish.seed = UInt32(500 + i)
                $0.storeScan(ScanFinish(exposure: 0.15 * Double(i), midtones: 5.0 * Double(i + 1), contrast: 8.0))
            }
        }
        s[4].update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.assisted = true
            $0.pins = [.exposure]
            $0.manual = [.exposure: 0.40]
            $0.storeScan(ScanFinish(warmth: 0.05))
        }
        s[5].update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.intent = .preserve
            $0.assisted = false
            $0.storeScan(ScanFinish(warmth: 0.12))
        }
        s[6].update(preserveFrozen: true) {
            $0.selectStock(portraIndex)
            $0.intent = .silhouette
            $0.assisted = false
            $0.storeScan(ScanFinish(contrast: 15.0))
        }

        let editsBeforeAll = s.map(\.edit)
        let decisionsBeforeAll = s.map(\.activeDecision)

        // End-to-end on-device PhotoLibrary.measureLightingEvidence must be strictly read-only
        let liveMeasured = try await library.measureLightingEvidence(for: roll.frames, using: cpu)
        XCTAssertEqual(liveMeasured.count, 7)
        XCTAssertTrue(liveMeasured.allSatisfy { $0.scene_warmth.isFinite && $0.ev_p50.isFinite })
        XCTAssertEqual(s.map(\.edit), editsBeforeAll, "Measuring lighting evidence must never modify any session edit")
        XCTAssertEqual(s.map(\.activeDecision), decisionsBeforeAll, "Measuring lighting evidence must never modify Lab Tech")

        // Build deterministic evidence mapped to these real library frame IDs for exact commit assertions
        let commitEvidence: [FrameLightEvidence] = [
            makeEvidence(id: s[0].id, title: s[0].frame.name, sceneW: 0.01, conf: 0.80, evP50: 0.0, sugW: -0.10, sugT: 0.02),
            makeEvidence(id: s[1].id, title: s[1].frame.name, sceneW: 0.00, conf: 0.82, evP50: 0.1, sugW: -0.12, sugT: 0.02),
            makeEvidence(id: s[2].id, title: s[2].frame.name, sceneW: 0.34, conf: 0.78, evP50: -2.3, sugW: -0.35, sugT: 0.05),
            makeEvidence(id: s[3].id, title: s[3].frame.name, sceneW: 0.36, conf: 0.76, evP50: -2.4, sugW: -0.37, sugT: 0.05),
            makeEvidence(id: s[4].id, title: s[4].frame.name, sceneW: 0.01, conf: 0.75, sugW: -0.10, curW: 0.05, locks: ["film_ev"]),
            makeEvidence(id: s[5].id, title: s[5].frame.name, sceneW: 0.01, conf: 0.75, sugW: -0.10, curW: 0.12, intent: "preserve"),
            makeEvidence(id: s[6].id, title: s[6].frame.name, sceneW: 0.01, conf: 0.75, sugW: -0.10, intent: "silhouette"),
        ]

        // Preview & Cancel leaves every frame untouched
        let previewAnalysis = LightingGroupAnalyzer.analyze(frames: commitEvidence, sourceMode: .lightingGroup, strength: 1.0)
        XCTAssertEqual(previewAnalysis.applyCount, 4)
        XCTAssertEqual(previewAnalysis.holdCount, 3)
        XCTAssertEqual(s.map(\.edit), editsBeforeAll, "Previewing/Canceling lighting groups must leave every frame unchanged")

        // Explicit Accept & Apply commits resolved warmth & tint per frame in ONE batch operation
        let op = try XCTUnwrap(try library.commitLightingGroupAnalysis(previewAnalysis, evidence: commitEvidence))
        XCTAssertEqual(op.deltas.count, 4)

        let expectedByID = Dictionary(uniqueKeysWithValues: previewAnalysis.proposals.map { ($0.frameID, $0) })
        // Weighted median of (-0.12 w=0.82, -0.10 w=0.80): sorted (-0.12, 0.82) >= 0.81 -> -0.12
        XCTAssertEqual(expectedByID[s[0].id]?.targetWarmth ?? 0, -0.12 * 0.80, accuracy: 1e-6)

        for i in 0..<4 {
            let prop = try XCTUnwrap(expectedByID[s[i].id])
            XCTAssertEqual(s[i].edit.activeScan?.warmth ?? 0, prop.targetWarmth, accuracy: 1e-6)
            XCTAssertEqual(s[i].edit.activeScan?.tint ?? 0, prop.targetTint, accuracy: 1e-6)
            // Local exposure, paper density, Lab Tech, crop, seed, and non-color Scan controls MUST stay untouched
            XCTAssertEqual(s[i].edit.offset(.exposure), editsBeforeAll[i].offset(.exposure), accuracy: 1e-9)
            XCTAssertEqual(s[i].edit.offset(.paper), editsBeforeAll[i].offset(.paper), accuracy: 1e-9)
            XCTAssertEqual(s[i].activeDecision, decisionsBeforeAll[i])
            XCTAssertEqual(s[i].edit.crop, editsBeforeAll[i].crop)
            XCTAssertEqual(s[i].edit.finish.seed, editsBeforeAll[i].finish.seed)
            XCTAssertEqual(s[i].edit.activeScan?.exposure ?? 0, editsBeforeAll[i].activeScan?.exposure ?? 0, accuracy: 1e-9)
            XCTAssertEqual(s[i].edit.activeScan?.midtones ?? 0, editsBeforeAll[i].activeScan?.midtones ?? 0, accuracy: 1e-9)
            XCTAssertEqual(s[i].edit.activeScan?.contrast ?? 0, editsBeforeAll[i].activeScan?.contrast ?? 0, accuracy: 1e-9)
        }
        // Locked, Preserve, and Silhouette frames remain 100% untouched
        XCTAssertEqual(s[4].edit, editsBeforeAll[4])
        XCTAssertEqual(s[5].edit, editsBeforeAll[5])
        XCTAssertEqual(s[6].edit, editsBeforeAll[6])

        // Later edits to group membership (split / merge / exclude) CANNOT alter already-accepted frames!
        let acceptedEditsSnapshot = s.map(\.edit)
        let laterSplit = LightingGroupAnalyzer.splitGroups(previewAnalysis.groups.map(\.memberIDs), moving: Set([s[0].id]))
        _ = LightingGroupAnalyzer.analyze(frames: commitEvidence, manualGroups: laterSplit, excludedIDs: Set([s[2].id]))
        XCTAssertEqual(s.map(\.edit), acceptedEditsSnapshot, "Later edits to group membership must never mutate accepted frames")

        // Single-step Group Undo reverts ALL 4 accepted frames in ONE step
        let undoRes = library.undoLastBatch()
        XCTAssertEqual(undoRes.undone, 4)
        XCTAssertTrue(undoRes.preservedNewer.isEmpty)
        XCTAssertEqual(s.map(\.edit), editsBeforeAll, "undoLastBatch must revert all accepted lighting-group frames in one step")

        // Single-step Group Redo restores ALL 4 accepted frames cleanly
        let redoRes = library.redoLastBatch()
        XCTAssertEqual(redoRes.redone, 4)
        XCTAssertTrue(redoRes.preservedNewer.isEmpty)
        XCTAssertEqual(s.map(\.edit), acceptedEditsSnapshot, "redoLastBatch must restore all accepted lighting-group frames in one step")
    }

    // MARK: - Milestone 9: Batch Export, Recipe Delivery & Failure Recovery

    func testScanMilestone9BatchExportAndRecovery() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("fc-m9-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let cpu = Darkroom(backend: .cpu)
        let portraIndex = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "negative" })
        let e100Index = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "ektachrome100" })
        let velviaIndex = try XCTUnwrap(Catalog.shared.stocks.firstIndex { $0.id == "velvia50" })

        func writeSyntheticJPEG(to url: URL, width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat, stripe: UIColor) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let img = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
                UIColor(red: r, green: g, blue: b, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                stripe.setFill()
                ctx.fill(CGRect(x: width / 6, y: height / 6, width: width * 2 / 3, height: height * 2 / 3))
            }
            let data = try XCTUnwrap(img.jpegData(compressionQuality: 0.95))
            try data.write(to: url)
        }

        func makeExternalFrame(at url: URL, name: String, width: Int, height: Int) throws -> Frame {
            let sha = try XCTUnwrap(BatchExportNaming.sha256Hex(of: url))
            return Frame(
                id: sha,
                name: name,
                file: url.lastPathComponent,
                width: width,
                height: height,
                anchor: 0,
                example: false,
                externalURL: url
            )
        }

        func imageDimensionsAndDepth(at url: URL) throws -> (width: Int, height: Int, depth: Int) {
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
            let w = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
            let h = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)
            let d = (props[kCGImagePropertyDepth] as? Int) ?? 8
            return (w, h, d)
        }

        // Prepare isolated UserDefaults suite so Repeat Last Setup never pollutes standard defaults
        let defaultsSuiteName = "fc.m9.test.\(UUID().uuidString)"
        let testDefaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuiteName))
        defer { testDefaults.removePersistentDomain(forName: defaultsSuiteName) }

        // MARK: (a) Build the exact 5-item mixed acceptance scenario
        let dirA = tempDir.appendingPathComponent("dirA", isDirectory: true)
        let dirB = tempDir.appendingPathComponent("dirB", isDirectory: true)
        let dirC = tempDir.appendingPathComponent("dirC", isDirectory: true)
        let dirD = tempDir.appendingPathComponent("dirD", isDirectory: true)
        let dirE = tempDir.appendingPathComponent("dirE", isDirectory: true)

        let urlA = dirA.appendingPathComponent("IMG_0001.jpg")
        let urlB = dirB.appendingPathComponent("IMG_0001.jpg")
        let urlMissing = dirC.appendingPathComponent("IMG_MISSING.jpg")
        let urlCropped = dirD.appendingPathComponent("CROPPED_04.jpg")
        let urlProof = dirE.appendingPathComponent("PORTRAIT_05.jpg")

        try writeSyntheticJPEG(to: urlA, width: 96, height: 64, r: 0.30, g: 0.45, b: 0.65, stripe: .systemTeal)
        try writeSyntheticJPEG(to: urlB, width: 96, height: 64, r: 0.72, g: 0.40, b: 0.25, stripe: .systemOrange)
        try writeSyntheticJPEG(to: urlCropped, width: 120, height: 80, r: 0.42, g: 0.56, b: 0.44, stripe: .white)
        try writeSyntheticJPEG(to: urlProof, width: 96, height: 64, r: 0.55, g: 0.48, b: 0.42, stripe: .systemYellow)

        let frameA = try makeExternalFrame(at: urlA, name: "IMG_0001", width: 96, height: 64)
        let frameB = try makeExternalFrame(at: urlB, name: "IMG_0001", width: 96, height: 64)
        XCTAssertNotEqual(frameA.id, frameB.id, "Same-named originals must have distinct SHA-256 digests")
        let frameMissing = Frame(
            id: "0000000000000000000000000000000000000000000000000000000000000000",
            name: "IMG_MISSING",
            file: "IMG_MISSING.jpg",
            width: 96,
            height: 64,
            anchor: 0,
            example: false,
            externalURL: urlMissing
        )
        let frameCropped = try makeExternalFrame(at: urlCropped, name: "CROPPED_04", width: 120, height: 80)
        let frameProof = try makeExternalFrame(at: urlProof, name: "PORTRAIT_05", width: 96, height: 64)

        let proofStore = ProofStore(fileURL: tempDir.appendingPathComponent("proof-history-m9.json"))
        let presetStore = PresetStore(fileURL: tempDir.appendingPathComponent("scan-presets-m9.json"))
        let library = PhotoLibrary(
            file: tempDir.appendingPathComponent("library-m9.json"),
            proofStore: proofStore,
            presetStore: presetStore
        )
        try library.load([frameA, frameB, frameMissing, frameCropped, frameProof])
        let sA = try XCTUnwrap(library.byID[frameA.id])
        let sB = try XCTUnwrap(library.byID[frameB.id])
        let sMissing = try XCTUnwrap(library.byID[frameMissing.id])
        let sCropped = try XCTUnwrap(library.byID[frameCropped.id])
        let sProof = try XCTUnwrap(library.byID[frameProof.id])

        // Configure distinct edits on all 5 frames
        sA.update {
            $0.selectStock(portraIndex)
            $0.paper = nil // Endura
            $0.assisted = false
            $0.manual = [.exposure: 0.50]
            $0.storeScan(ScanFinish(exposure: 0.25, midtones: 12.0, warmth: -0.06))
        }
        sB.update {
            $0.selectStock(portraIndex)
            $0.paper = nil // Same stock & output as sA -> guaranteed filename collision!
            $0.assisted = false
            $0.manual = [.exposure: -0.25]
            $0.storeScan(ScanFinish(contrast: 18.0, saturation: 115.0))
        }
        sMissing.update {
            $0.selectStock(portraIndex)
            $0.assisted = false
        }
        let expectedCrop: [Double] = [0.10, 0.15, 0.50, 0.50]
        sCropped.update {
            $0.selectStock(e100Index)
            $0.slideView = "lab_scan"
            $0.assisted = false
            $0.crop = expectedCrop
            $0.storeScan(ScanFinish(midtones: 10.0, highlights: -15.0))
        }
        // Save a frozen Named Proof on sProof, then mutate sProof to a totally different stock!
        sProof.update {
            $0.selectStock(portraIndex)
            $0.paper = "crystal_archive"
            $0.assisted = false
            $0.manual = [.exposure: 0.35]
            $0.storeScan(ScanFinish(warmth: 0.08, tint: -0.03))
        }
        let queuedProofEdit = sProof.edit
        let namedProof = try XCTUnwrap(sProof.saveNamedProof(name: "Gallery Print"))
        sProof.update {
            $0.selectStock(e100Index)
            $0.slideView = "lightbox"
            $0.manual = [.exposure: -1.50]
        }

        // Group frames into a roll and test all 5 freezeScope modes first
        library.group([sA, sB, sCropped, sProof], name: "Street Roll", stockID: Catalog.shared.stocks[portraIndex].id)
        library.flag([sA.id, sCropped.id], on: true)
        library.selectedIDs = [sA.id, sB.id]
        let scopeRunner = BatchExportRunner(darkroom: cpu, defaults: testDefaults)
        scopeRunner.freezeScope(.current, library: library, currentSession: sA)
        XCTAssertEqual(scopeRunner.items.count, 1)
        XCTAssertEqual(scopeRunner.items.first?.frameID, sA.id)

        scopeRunner.freezeScope(.namedProof, library: library, currentSession: sProof)
        XCTAssertEqual(scopeRunner.items.count, 1)
        XCTAssertEqual(scopeRunner.items.first?.proofName, "Gallery Print")

        scopeRunner.freezeScope(.selection, library: library, currentSession: sA)
        XCTAssertEqual(Set(scopeRunner.items.map(\.frameID)), Set([sA.id, sB.id]))

        scopeRunner.freezeScope(.picks, library: library, roll: library.sheet)
        XCTAssertEqual(Set(scopeRunner.items.map(\.frameID)), Set([sA.id, sCropped.id]))

        scopeRunner.freezeScope(.roll, library: library, roll: library.sheet)
        XCTAssertEqual(scopeRunner.items.count, 4)
        XCTAssertEqual(scopeRunner.items.first?.rollName, "Street Roll")
        XCTAssertEqual(scopeRunner.items.first?.frameNumber, 1)

        // Now freeze the exact 5-item mixed acceptance queue
        let queuedEditB = sB.edit
        let entry0 = try BatchExportRunner.freezeSession(sA, rollName: "Street Roll", frameNumber: 1, itemID: "item-A")
        let entry1 = try BatchExportRunner.freezeSession(sB, rollName: "Street Roll", frameNumber: 2, itemID: "item-B")
        let entry2 = try BatchExportRunner.freezeSession(sMissing, rollName: nil, frameNumber: nil, itemID: "item-missing")
        let entry3 = try BatchExportRunner.freezeSession(sCropped, rollName: "Street Roll", frameNumber: 3, itemID: "item-cropped")
        let entry4 = BatchExportRunner.freezeNamedProof(frame: sProof.frame, proof: namedProof, rollName: "Street Roll", frameNumber: 4, itemID: "item-proof")

        var setup = BatchExportSetup()
        setup.format = .png16
        setup.includeRecipes = true
        setup.includeUnadjustedPair = false
        setup.collisionPolicy = .numberedCopy
        setup.namingTemplate = "{source}-{stock}-{output}"

        let runner = BatchExportRunner(setup: setup, darkroom: cpu, defaults: testDefaults, maxConcurrent: 1)
        runner.queue(entries: [entry0, entry1, entry2, entry3, entry4])

        // MUTATE sB AFTER QUEUING: change stock to Velvia 50 and Scan exposure to +2.0 EV!
        sB.update {
            $0.selectStock(velviaIndex)
            $0.slideView = "lab_scan"
            $0.manual = [.exposure: 2.0]
            $0.storeScan(ScanFinish(exposure: 2.0, midtones: 60.0))
        }
        XCTAssertEqual(sB.edit.parentStock.id, "velvia50", "Live session B must reflect post-queue edit")

        // MARK: (b) Interrupt/Cancel mid-batch right after item 0 completes
        let outDir = tempDir.appendingPathComponent("exports-main", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

        runner.afterItemHook = { idx, _ in
            if idx == 0 {
                runner.cancel()
            }
        }
        await runner.run(to: outDir, retryOnlyUnfinished: false)

        XCTAssertEqual(runner.items[0].status, .completed)
        XCTAssertEqual(runner.items[0].publishedFiles.count, 2, "Item 0 must publish both image and .film.json pair")
        for i in 1..<5 {
            XCTAssertEqual(runner.items[i].status, .cancelled, "Unstarted item \(i) must be marked .cancelled")
            XCTAssertTrue(runner.items[i].publishedFiles.isEmpty)
        }
        let filesAfterCancel = try fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        XCTAssertFalse(filesAfterCancel.contains { $0.lastPathComponent.hasPrefix(".fc-tmp-") },
                       "Zero .fc-tmp-* files may remain after cancellation")
        XCTAssertEqual(filesAfterCancel.count, 2, "Only item 0's published image + sidecar pair may exist")

        let item0PublishedBeforeRetry = runner.items[0].publishedFiles
        let item0ImageBytesBeforeRetry = try Data(contentsOf: item0PublishedBeforeRetry[0])

        // MARK: (c) Retry unfinished ONLY — completed item 0 must NOT be re-exported
        runner.afterItemHook = nil
        await runner.run(to: outDir, retryOnlyUnfinished: true)

        XCTAssertEqual(runner.items[0].status, .completed)
        XCTAssertEqual(runner.items[0].publishedFiles, item0PublishedBeforeRetry, "Completed item 0 must not be re-exported on retry")
        XCTAssertEqual(try Data(contentsOf: item0PublishedBeforeRetry[0]), item0ImageBytesBeforeRetry)

        XCTAssertEqual(runner.items[1].status, .completed, "Item 1 (same-named original B) must complete on retry")
        if case .failed(let kind, _) = runner.items[2].status {
            XCTAssertEqual(kind, .missingOriginal, "Missing original must report .missingOriginal")
            XCTAssertTrue(runner.items[2].status.needsRelink)
        } else {
            XCTFail("Expected .failed(.missingOriginal) for item 2, got \(runner.items[2].status)")
        }
        XCTAssertEqual(runner.items[3].status, .completed, "Item 3 (cropped frame) must complete")
        XCTAssertEqual(runner.items[4].status, .completed, "Item 4 (Named Proof) must complete")

        let allExported = try fm.contentsOfDirectory(at: outDir, includingPropertiesForKeys: nil)
        XCTAssertFalse(allExported.contains { $0.lastPathComponent.hasPrefix(".fc-tmp-") },
                       "Zero temp files may remain after retry")

        // Verify two same-named originals got unique non-colliding filenames (including -2 suffix)
        let imgAURL = runner.items[0].publishedFiles[0]
        let sidecarAURL = runner.items[0].publishedFiles[1]
        let imgBURL = runner.items[1].publishedFiles[0]
        let sidecarBURL = runner.items[1].publishedFiles[1]
        XCTAssertNotEqual(imgAURL.lastPathComponent, imgBURL.lastPathComponent)
        XCTAssertTrue(imgAURL.lastPathComponent.hasPrefix("IMG_0001-Portra-400-Endura"))
        XCTAssertTrue(imgBURL.lastPathComponent.hasSuffix("-2.png"), "Second same-named original must receive numbered suffix -2, got \(imgBURL.lastPathComponent)")
        XCTAssertEqual(sidecarAURL.lastPathComponent, imgAURL.lastPathComponent + ".film.json")
        XCTAssertEqual(sidecarBURL.lastPathComponent, imgBURL.lastPathComponent + ".film.json")

        // Verify Item 1 exported the EXACT QUEUED edit (Portra 400, contrast 18), NOT post-queue Velvia 50!
        let replayedB = try await cpu.readRecipe(sidecarBURL, for: frameB)
        XCTAssertEqual(replayedB.parentStock.id, "negative")
        XCTAssertEqual(replayedB.offset(.exposure), queuedEditB.offset(.exposure), accuracy: 1e-6)
        XCTAssertEqual(replayedB.activeScan?.contrast ?? 0, 18.0, accuracy: 1e-6)
        XCTAssertEqual(replayedB.activeScan?.saturation ?? 0, 115.0, accuracy: 1e-6)
        XCTAssertEqual(replayedB.activeScan?.exposure ?? 99, 0.0, accuracy: 1e-6)

        // Verify Item 0 sidecar replays on frameA and REJECTS frameB (wrong SHA-256!)
        let replayedA = try await cpu.readRecipe(sidecarAURL, for: frameA)
        XCTAssertEqual(replayedA.offset(.exposure), 0.50, accuracy: 1e-6)
        XCTAssertEqual(replayedA.activeScan?.exposure ?? 0, 0.25, accuracy: 1e-6)
        do {
            _ = try await cpu.readRecipe(sidecarAURL, for: frameB)
            XCTFail("Sidecar A must reject replay against same-named original B with different SHA-256")
        } catch {}

        // Verify Item 3 (cropped frame) has exact cropped pixel dimensions & replayable crop sidecar
        let imgCropURL = runner.items[3].publishedFiles[0]
        let sidecarCropURL = runner.items[3].publishedFiles[1]
        let cropMeta = try imageDimensionsAndDepth(at: imgCropURL)
        let expectedPx = Framing(expectedCrop).pixels(frameCropped.size).size
        XCTAssertEqual(cropMeta.width, Int(expectedPx.width))
        XCTAssertEqual(cropMeta.height, Int(expectedPx.height))
        XCTAssertEqual(cropMeta.depth, 16, "PNG16 export must be 16-bit")
        let replayedCrop = try await cpu.readRecipe(sidecarCropURL, for: frameCropped)
        XCTAssertEqual(replayedCrop.crop, expectedCrop)
        XCTAssertEqual(replayedCrop.activeScan?.midtones ?? 0, 10.0, accuracy: 1e-6)

        // Verify Item 4 (Named Proof) includes proof name and replays exact frozen proof edit (NOT mutated live sProof)
        let imgProofURL = runner.items[4].publishedFiles[0]
        let sidecarProofURL = runner.items[4].publishedFiles[1]
        XCTAssertTrue(imgProofURL.lastPathComponent.contains("Gallery-Print"),
                      "Named proof filename must include sanitized proof name, got \(imgProofURL.lastPathComponent)")
        let replayedProof = try await cpu.readRecipe(sidecarProofURL, for: frameProof)
        XCTAssertEqual(replayedProof.parentStock.id, queuedProofEdit.parentStock.id)
        XCTAssertEqual(replayedProof.paper, "crystal_archive")
        XCTAssertEqual(replayedProof.offset(.exposure), 0.35, accuracy: 1e-6)
        XCTAssertEqual(replayedProof.activeScan?.warmth ?? 0, 0.08, accuracy: 1e-6)
        XCTAssertEqual(replayedProof.activeScan?.tint ?? 0, -0.03, accuracy: 1e-6)

        // MARK: (d) Mid-item cancellation (after temp write, before publish) leaves ZERO temp or partial files
        let midCancelDir = tempDir.appendingPathComponent("exports-midcancel", isDirectory: true)
        try fm.createDirectory(at: midCancelDir, withIntermediateDirectories: true)
        let midCancelRunner = BatchExportRunner(setup: setup, darkroom: cpu, defaults: testDefaults)
        midCancelRunner.queue(entries: [entry0])
        midCancelRunner.beforePublishHook = { _, _ in
            midCancelRunner.cancel()
        }
        await midCancelRunner.run(to: midCancelDir)
        XCTAssertEqual(midCancelRunner.items[0].status, .cancelled)
        let midCancelContents = try fm.contentsOfDirectory(at: midCancelDir, includingPropertiesForKeys: nil)
        XCTAssertTrue(midCancelContents.isEmpty, "Cancelled item must leave zero temp or partial files in destination")

        // MARK: (e) Changed source identity check -> blocks retry until relinked to authentic original
        let mutableDir = tempDir.appendingPathComponent("mutable-src", isDirectory: true)
        let mutableURL = mutableDir.appendingPathComponent("SHOT_09.jpg")
        let backupURL = tempDir.appendingPathComponent("backup-src/SHOT_09_authentic.jpg")
        let wrongRelinkURL = tempDir.appendingPathComponent("backup-src/WRONG.jpg")
        try writeSyntheticJPEG(to: mutableURL, width: 80, height: 60, r: 0.40, g: 0.52, b: 0.38, stripe: .systemGreen)
        try fm.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: mutableURL, to: backupURL)
        try writeSyntheticJPEG(to: wrongRelinkURL, width: 80, height: 60, r: 0.90, g: 0.10, b: 0.10, stripe: .red)

        let mutableFrame = try makeExternalFrame(at: mutableURL, name: "SHOT_09", width: 80, height: 60)
        let mutableSession = Session(mutableFrame)
        mutableSession.update {
            $0.selectStock(portraIndex)
            $0.assisted = false
            $0.manual = [.exposure: 0.20]
        }
        let mutableEntry = try BatchExportRunner.freezeSession(mutableSession, itemID: "item-mutable")
        let idRunner = BatchExportRunner(setup: setup, darkroom: cpu, defaults: testDefaults)
        idRunner.queue(entries: [mutableEntry])

        // Corrupt / mutate original file bytes AFTER queuing!
        try Data("MUTATED-BYTES-AFTER-QUEUING".utf8).write(to: mutableURL)

        let idOutDir = tempDir.appendingPathComponent("exports-identity", isDirectory: true)
        try fm.createDirectory(at: idOutDir, withIntermediateDirectories: true)
        await idRunner.run(to: idOutDir)

        if case .failed(let kind, _) = idRunner.items[0].status {
            XCTAssertEqual(kind, .sourceIdentityChanged)
            XCTAssertTrue(idRunner.items[0].status.needsRelink)
        } else {
            XCTFail("Mutated original must fail with .sourceIdentityChanged, got \(idRunner.items[0].status)")
        }
        XCTAssertTrue(try fm.contentsOfDirectory(at: idOutDir, includingPropertiesForKeys: nil).isEmpty)

        // Retrying WITHOUT relinking must stay blocked with .sourceIdentityChanged
        await idRunner.run(to: idOutDir, retryOnlyUnfinished: true)
        if case .failed(let kind, _) = idRunner.items[0].status {
            XCTAssertEqual(kind, .sourceIdentityChanged)
        } else {
            XCTFail("Retry without relink must stay blocked with .sourceIdentityChanged")
        }

        // Relinking to a WRONG file must also be rejected with .sourceIdentityChanged
        idRunner.relink(itemID: "item-mutable", to: wrongRelinkURL)
        await idRunner.run(to: idOutDir, retryOnlyUnfinished: true)
        if case .failed(let kind, _) = idRunner.items[0].status {
            XCTAssertEqual(kind, .sourceIdentityChanged)
        } else {
            XCTFail("Relinking to a non-matching original must fail with .sourceIdentityChanged")
        }

        // Relinking to the authentic intact original must succeed cleanly and produce a valid replayable recipe
        idRunner.relink(itemID: "item-mutable", to: backupURL)
        await idRunner.run(to: idOutDir, retryOnlyUnfinished: true)
        XCTAssertEqual(idRunner.items[0].status, .completed)
        XCTAssertEqual(idRunner.items[0].publishedFiles.count, 2)
        let relinkedReplayFrame = try makeExternalFrame(at: backupURL, name: "SHOT_09", width: 80, height: 60)
        let replayedRelinked = try await cpu.readRecipe(idRunner.items[0].publishedFiles[1], for: relinkedReplayFrame)
        XCTAssertEqual(replayedRelinked.offset(.exposure), 0.20, accuracy: 1e-6)

        // MARK: (f) Unavailable stock pack & permission-denied recovery + never overwriting originals
        var missingVariantEdit = sA.edit
        missingVariantEdit.selectStock(e100Index)
        missingVariantEdit.stockVariant = "ektachrome100-nonexistent-pack-v99"
        let missingPackItem = FrozenExportItem(
            id: "item-missing-pack",
            frameID: frameA.id,
            originalURL: frameA.url,
            expectedSourceSHA256: frameA.id,
            frozenEditData: try ProofCoding.encodeEdit(missingVariantEdit),
            frozenDecisionData: nil,
            stockName: "E100",
            outputName: "Lab Scan",
            rollName: nil,
            frameNumber: nil,
            proofName: nil,
            hasScan: false,
            isVirtualStock: false,
            variantID: "ektachrome100-nonexistent-pack-v99"
        )
        let packRunner = BatchExportRunner(setup: setup, darkroom: cpu, defaults: testDefaults)
        packRunner.queue(entries: [(missingPackItem, frameA)])
        await packRunner.run(to: idOutDir)
        if case .failed(let kind, _) = packRunner.items[0].status {
            XCTAssertEqual(kind, .unavailableStockPack)
        } else {
            XCTFail("Missing .fcv pack must fail with .unavailableStockPack, got \(packRunner.items[0].status)")
        }

        let roDir = tempDir.appendingPathComponent("exports-readonly", isDirectory: true)
        try fm.createDirectory(at: roDir, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roDir.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roDir.path) }
        let roRunner = BatchExportRunner(setup: setup, darkroom: cpu, defaults: testDefaults)
        roRunner.queue(entries: [entry0])
        await roRunner.run(to: roDir)
        if case .failed(let kind, _) = roRunner.items[0].status {
            XCTAssertEqual(kind, .permissionDenied)
        } else {
            XCTFail("Read-only folder must fail with .permissionDenied, got \(roRunner.items[0].status)")
        }

        // Verify exporting directly into original's folder with "{source}" JPEG template NEVER overwrites original
        let origASHA = try XCTUnwrap(BatchExportNaming.sha256Hex(of: urlA))
        var sameFolderSetup = BatchExportSetup()
        sameFolderSetup.format = .jpeg
        sameFolderSetup.includeRecipes = false
        sameFolderSetup.namingTemplate = "{source}"
        sameFolderSetup.collisionPolicy = .numberedCopy
        let protectRunner = BatchExportRunner(setup: sameFolderSetup, darkroom: cpu, defaults: testDefaults)
        protectRunner.queue(entries: [entry0])
        await protectRunner.run(to: dirA)
        XCTAssertEqual(protectRunner.items[0].status, .completed)
        XCTAssertEqual(protectRunner.items[0].publishedFiles.first?.lastPathComponent, "IMG_0001-2.jpg")
        XCTAssertEqual(BatchExportNaming.sha256Hex(of: urlA), origASHA, "Original file must NEVER be overwritten")

        // Verify .skip collision policy skips existing files cleanly
        var skipSetup = sameFolderSetup
        skipSetup.collisionPolicy = .skip
        let skipRunner = BatchExportRunner(setup: skipSetup, darkroom: cpu, defaults: testDefaults)
        skipRunner.queue(entries: [entry0])
        await skipRunner.run(to: dirA)
        if case .skipped = skipRunner.items[0].status {
            // Expected
        } else {
            XCTFail("Expected .skipped when destination collides under .skip policy, got \(skipRunner.items[0].status)")
        }

        // MARK: (g) Disabling recipes produces ONLY images (0 .film.json files), testing JPEG + 16-bit TIFF
        let noRecipeDir = tempDir.appendingPathComponent("exports-no-recipes", isDirectory: true)
        try fm.createDirectory(at: noRecipeDir, withIntermediateDirectories: true)
        var tiffNoRecipe = BatchExportSetup()
        tiffNoRecipe.format = .tiff16
        tiffNoRecipe.includeRecipes = false
        tiffNoRecipe.includeUnadjustedPair = false
        let noRecipeRunner = BatchExportRunner(setup: tiffNoRecipe, darkroom: cpu, defaults: testDefaults)
        noRecipeRunner.queue(entries: [entry0, entry3])
        await noRecipeRunner.run(to: noRecipeDir)
        XCTAssertEqual(noRecipeRunner.completedCount, 2)
        let noRecipeFiles = try fm.contentsOfDirectory(at: noRecipeDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(noRecipeFiles.count, 2, "Disabling recipes must output ONLY the 2 images")
        XCTAssertTrue(noRecipeFiles.allSatisfy { $0.pathExtension == "tif" })
        XCTAssertFalse(noRecipeFiles.contains { $0.lastPathComponent.hasSuffix(".film.json") })
        let tiffMeta = try imageDimensionsAndDepth(at: noRecipeRunner.items[0].publishedFiles[0])
        XCTAssertEqual(tiffMeta.depth, 16, "TIFF16 export must be 16-bit")

        // MARK: (h) Paired unadjusted + finished proof writes BOTH -unadjusted (v1) and -finished (v2)
        let pairDir = tempDir.appendingPathComponent("exports-paired", isDirectory: true)
        try fm.createDirectory(at: pairDir, withIntermediateDirectories: true)
        var pairSetup = BatchExportSetup()
        pairSetup.format = .png16
        pairSetup.includeRecipes = true
        pairSetup.includeUnadjustedPair = true
        let pairRunner = BatchExportRunner(setup: pairSetup, darkroom: cpu, defaults: testDefaults)
        pairRunner.queue(entries: [entry0]) // entry0 has active Scan!
        await pairRunner.run(to: pairDir)

        XCTAssertEqual(pairRunner.items[0].status, .completed)
        XCTAssertEqual(pairRunner.items[0].publishedFiles.count, 4, "Paired proof with recipes must publish 2 images + 2 sidecars")
        let pairNames = pairRunner.items[0].publishedFiles.map(\.lastPathComponent)
        let unadjSidecar = try XCTUnwrap(pairRunner.items[0].publishedFiles.first { $0.lastPathComponent.contains("-unadjusted") && $0.lastPathComponent.hasSuffix(".film.json") })
        let finSidecar = try XCTUnwrap(pairRunner.items[0].publishedFiles.first { $0.lastPathComponent.contains("-finished") && $0.lastPathComponent.hasSuffix(".film.json") })
        XCTAssertTrue(pairNames.contains { $0.contains("-unadjusted") && $0.hasSuffix(".png") })
        XCTAssertTrue(pairNames.contains { $0.contains("-finished") && $0.hasSuffix(".png") })

        let unadjRecipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: unadjSidecar))
        let finRecipe = try JSONDecoder().decode(Recipe.self, from: Data(contentsOf: finSidecar))
        XCTAssertEqual(unadjRecipe.schema, "filmcomputer.photo.1", "Unadjusted pair sidecar must use v1 schema")
        XCTAssertNil(unadjRecipe.scan)
        XCTAssertEqual(finRecipe.schema, ScanFinish.schemaV2, "Finished pair sidecar must use v2 schema")
        XCTAssertNotNil(finRecipe.scan)
        let replayedUnadj = try await cpu.readRecipe(unadjSidecar, for: frameA)
        let replayedFin = try await cpu.readRecipe(finSidecar, for: frameA)
        XCTAssertNil(replayedUnadj.activeScan)
        XCTAssertEqual(replayedFin.activeScan?.exposure ?? 0, 0.25, accuracy: 1e-6)

        // MARK: (i) Repeat last export setup restores preferences WITHOUT storing source list or destination folder
        var customSetup = BatchExportSetup()
        customSetup.format = .jpeg
        customSetup.includeRecipes = false
        customSetup.includeUnadjustedPair = true
        customSetup.namingTemplate = "{roll}-{frame}-{stock}"
        customSetup.collisionPolicy = .skip
        customSetup.saveAsLast(to: testDefaults)

        let freshRunner = BatchExportRunner(darkroom: cpu, defaults: testDefaults)
        freshRunner.destinationURL = pairDir
        freshRunner.queue(entries: [entry3])
        XCTAssertTrue(freshRunner.applyLastSetup())
        XCTAssertEqual(freshRunner.setup, customSetup)
        XCTAssertEqual(freshRunner.destinationURL, pairDir, "Repeat last setup must never overwrite current destination folder")
        XCTAssertEqual(freshRunner.items.map(\.id), ["item-cropped"], "Repeat last setup must never overwrite current source queue")
    }

    @MainActor func testScanDeckAndSheetsInstantiateWithoutStackOverflow() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibrary(file: folder.appendingPathComponent("index.json"))
        let frame = try await fixture()
        try library.load([frame])
        let session = try XCTUnwrap(library.sessions.first)
        library.open(session)

        func renderView<V: View>(_ view: V, size: CGSize) {
            let host = UIHostingController(rootView: view.environment(library))
            host.view.frame = CGRect(origin: .zero, size: size)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }

        let portrait = CGSize(width: 834, height: 1194)
        let landscape = CGSize(width: 1194, height: 834)

        renderView(ScanDeck(session: session, presetStore: library.presetStore), size: portrait)
        renderView(ScanDeck(session: session, presetStore: library.presetStore), size: landscape)
        renderView(ScanGuide(), size: portrait)
        renderView(ScanGuide(), size: landscape)
        // Exercise real device rendering without installing the separate UI test runner.
        // Only capture fixtures when explicitly requested in the isolated test library.
        if Session.testing, ProcessInfo.processInfo.arguments.contains("-ScanSnapshots") {
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let container = UIViewController()
            window.rootViewController = container
            window.isHidden = false
            defer { window.isHidden = true }
            let host = UIHostingController(rootView: ScanDeck(session: session, presetStore: library.presetStore)
                .environment(library))
            container.addChild(host)
            container.view.addSubview(host.view)
            host.didMove(toParent: container)
            let screen = scene.screen.bounds.size
            let wide = max(screen.width, screen.height), narrow = min(screen.width, screen.height)
            for size in [CGSize(width: wide, height: narrow), CGSize(width: narrow, height: wide)] {
                host.view.frame = CGRect(origin: .zero, size: size)
                host.view.layoutIfNeeded()
                // Allow the async full-frame preview and five independent detail crops to settle.
                try await Task.sleep(for: .seconds(3))
                XCTAssertEqual(host.view.bounds.size, size)
                let image = UIGraphicsImageRenderer(size: size).image { _ in
                    XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = size.width > size.height ? "Device landscape" : "Device portrait"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        renderView(Studio(session: session), size: portrait)
        renderView(Studio(session: session), size: landscape)
        session.selectStage(.output)
        renderView(Studio(session: session), size: portrait)
        renderView(Studio(session: session), size: landscape)
        session.selectStage(.develop)
        renderView(LibraryBrowser().environment(Intake()), size: portrait)
        renderView(LibraryBrowser().environment(Intake()), size: landscape)
        renderView(PadStockLab(session: session), size: landscape)
        renderView(ProofsHistorySheet(session: session, otherSessions: []), size: portrait)
        renderView(FinishPresetsSheet(
            frame: session.frame,
            currentOutputID: session.edit.scanOutputID,
            isNegative: session.stock.paper,
            entryFinish: .identity,
            currentFinish: .identity,
            activePreset: nil,
            activePresetModified: false,
            presetStore: library.presetStore,
            editForPreview: { _, _ in session.edit },
            onApplyPreset: { _, _, _ in },
            onReloadActive: {},
            onUpdateActive: {},
            onSaveAsActive: { _, _ in }
        ), size: portrait)
        renderView(BatchExportSheet(initialScope: .current, currentSession: session, currentRoll: nil), size: portrait)
        renderView(LightingGroupsSheet(frameIDs: [session.id]) { _ in }, size: portrait)
    }

    @MainActor
    func testCropGeometryAndExportMetadata() async throws {
        // Verify dihedral composition, inscribed rectangle bounds, and zero black-corner clamping.
        var g = CropGeometry.identity
        g = g.rotatedCW()
        XCTAssertEqual(g.rotate, 90)
        g = g.flippedHorizontal()
        XCTAssertTrue(g.flip_h)
        g = g.rotatedCW()
        // R_90 o F_h o R_90 = F_v o R_180
        XCTAssertEqual(g.rotate, 180)
        XCTAssertFalse(g.flip_h)
        XCTAssertTrue(g.flip_v)

        let box = Framing.inscribed(Framing.full, aspect: 1.5, angle: 12.0)
        XCTAssertTrue(Framing.isInsideRotated(box, aspect: 1.5, angle: 12.0))
        XCTAssertLessThan(box.width, 1.0)
        XCTAssertLessThan(box.height, 1.0)

        // Create a temporary JPEG with EXIF Make, Model, and DateTimeOriginal.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fc-exif-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let srcURL = dir.appendingPathComponent("camera_src.jpg")
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 600 * 4,
                                          space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(red: 0.45, green: 0.55, blue: 0.65, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let cg = try XCTUnwrap(ctx.makeImage())
        let dst = try XCTUnwrap(CGImageDestinationCreateWithURL(srcURL as CFURL, "public.jpeg" as CFString, 1, nil))
        let srcMeta: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Leica",
                kCGImagePropertyTIFFModel: "M11",
                kCGImagePropertyTIFFDateTime: "2026:08:05 14:11:00",
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:08:05 14:11:00",
                kCGImagePropertyExifFocalLength: 50.0,
                kCGImagePropertyExifFNumber: 2.0,
                kCGImagePropertyExifISOSpeedRatings: [100],
            ],
        ]
        CGImageDestinationAddImage(dst, cg, srcMeta as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dst))

        let summary = try XCTUnwrap(ExportMetadata.summary(for: srcURL))
        XCTAssertEqual(summary.camera, "Leica M11")
        XCTAssertEqual(summary.captureDate, "2026:08:05 14:11:00")

        let frame = try await Darkroom.shared.importPhoto(srcURL)
        var edit = Edit.fresh(for: frame)
        edit.assisted = false
        edit.crop = [0.1, 0.1, 0.8, 0.8]
        edit.geometry = CropGeometry(rotate: 90, flip_h: true, flip_v: false, angle: 4.5).canonical

        // Preview + native region + export with outputEdge=300, jpegQuality=80, preserveMetadata=true
        let proof = try await Darkroom.shared.develop(frame, edit, resolution: .proof)
        XCTAssertGreaterThan(proof.height, proof.width)
        let (_, regionTile) = try await Darkroom.shared.developRegion(frame, edit, visible: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5))
        XCTAssertGreaterThan(regionTile.width, 0)
        XCTAssertGreaterThan(regionTile.height, 0)

        let opts = ExportOptions(outputEdge: 300, jpegQuality: 80, preserveMetadata: true)
        let exported = try await Darkroom.shared.export(frame, edit, format: .jpeg, sidecar: true, options: opts)
        XCTAssertEqual(exported.count, 2)
        defer { try? FileManager.default.removeItem(at: exported[0].deletingLastPathComponent()) }

        let imgSrc = try XCTUnwrap(CGImageSourceCreateWithURL(exported[0] as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(imgSrc, 0, nil) as? [CFString: Any])
        let outW = try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int)
        let outH = try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int)
        XCTAssertEqual(max(outW, outH), 300)
        XCTAssertGreaterThan(outH, outW)
        let outTiff = try XCTUnwrap(props[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        XCTAssertEqual(outTiff[kCGImagePropertyTIFFMake] as? String, "Leica")
        XCTAssertEqual(outTiff[kCGImagePropertyTIFFModel] as? String, "M11")
        XCTAssertEqual(outTiff[kCGImagePropertyTIFFSoftware] as? String, "Film Computer")
        let outExif = try XCTUnwrap(props[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual(outExif[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:08:05 14:11:00")

        // Recipe replay preserves geometry cleanly
        let replayed = try await Darkroom.shared.readRecipe(exported[1], for: frame)
        XCTAssertEqual(replayed.geometry, edit.geometry)
        XCTAssertEqual(replayed.crop, edit.crop)

        // Stripping metadata works when preserveMetadata=false
        let stripped = try await Darkroom.shared.export(frame, edit, format: .jpeg, sidecar: false,
                                                        options: ExportOptions(outputEdge: 0, jpegQuality: 96, preserveMetadata: false))
        defer { try? FileManager.default.removeItem(at: stripped[0].deletingLastPathComponent()) }
        let sSrc = try XCTUnwrap(CGImageSourceCreateWithURL(stripped[0] as CFURL, nil))
        let sProps = (CGImageSourceCopyPropertiesAtIndex(sSrc, 0, nil) as? [CFString: Any]) ?? [:]
        XCTAssertNil((sProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake])
    }

    func testOpticalLabDisplayOutputDrumScanAndBWSheet() async throws {
        let frame = try await fixture()
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)

        // 1. Optical Lab controls (MF2A Acutance, MF2B Glass, MF4A/T2.2 Push/Pull, T1.1 Scene Light) + 4x5 Drum Scan + Enlarger Dodge & Burn
        let negIdx = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "negative" })
        var baseNeg = Edit(index: negIdx, assisted: false)
        let baseImg = try await cpu.develop(frame, baseNeg)

        var labEdit = baseNeg
        labEdit.chemicalAcutance = true
        labEdit.lensGlass = .vintage
        labEdit.devProcess = .push1
        labEdit.sceneLight = .warmLed
        labEdit.paper = "drum_scan"
        labEdit.enlargerBurn = EnlargerBurn(grad_ev: 0.75, grad_y: 0.5, grad_feather: 0.25, grad_angle: 0,
                                            rad_ev: -0.40, rad_x: 0.5, rad_y: 0.5, rad_radius: 0.3,
                                            rad_feather: 0.2, rad_invert: false)
        let labCpu = try await cpu.develop(frame, labEdit)
        let labGpu = try await gpu.develop(frame, labEdit)
        XCTAssertGreaterThan(meanAbsDiff(baseImg, labCpu), 50.0, "Optical lab + drum scan + burn must change rendering")
        XCTAssertLessThan(meanAbsDiff(labCpu, labGpu), 4.0, "CPU and Metal must agree with Optical Lab + Drum Scan + Burn")

        let labDec = try await cpu.resolve(frame, labEdit)
        let labRecipe = Recipe(frame, edit: labEdit, decision: labDec)
        let labDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(labRecipe))
        let labReplayed = try labDecoded.replay(on: frame)
        XCTAssertEqual(labReplayed.chemicalAcutance, true)
        XCTAssertEqual(labReplayed.lensGlass, .vintage)
        XCTAssertEqual(labReplayed.devProcess, .push1)
        XCTAssertEqual(labReplayed.sceneLight, .warmLed)
        XCTAssertEqual(labReplayed.paper, "drum_scan")
        XCTAssertEqual(labReplayed.enlargerBurn, labEdit.enlargerBurn)
        XCTAssertEqual(Session(frame, savedData: try JSONEncoder().encode(labEdit)).edit, labEdit,
                       "iPad Edit persistence must round-trip Optical Lab, Drum Scan, and Enlarger Burn")

        // 2. Display P3 & Optical EDR (Rec.2100 PQ) rendering + export + JPEG fallback
        let slideIdx = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "ektachrome100" })
        var edrEdit = Edit(index: slideIdx, assisted: false)
        edrEdit.slideView = "lightbox"
        edrEdit.outputSpace = .edr25
        let edrCpu = try await cpu.develop(frame, edrEdit)
        let edrGpu = try await gpu.develop(frame, edrEdit)
        XCTAssertEqual(edrCpu.colorSpace?.name, CGColorSpace.itur_2100_PQ)
        XCTAssertEqual(edrGpu.colorSpace?.name, CGColorSpace.itur_2100_PQ)
        XCTAssertLessThan(meanAbsDiff(edrCpu, edrGpu), 4.0, "CPU and Metal must agree in Optical EDR 2.5x")

        let pngEDR = try await cpu.export(frame, edrEdit, format: .png, sidecar: true)
        defer { try? FileManager.default.removeItem(at: pngEDR[0].deletingLastPathComponent()) }
        let pngSrc = try XCTUnwrap(CGImageSourceCreateWithURL(pngEDR[0] as CFURL, nil))
        let pngCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(pngSrc, 0, nil))
        XCTAssertEqual(pngCG.colorSpace?.name, CGColorSpace.itur_2100_PQ)
        let edrReplayed = try await cpu.readRecipe(pngEDR[1], for: frame)
        XCTAssertEqual(edrReplayed.outputSpace, OutputColorSpace.edr25)

        // JPEG export of EDR falls back safely to Display P3 (never broken 8-bit PQ)
        let jpgEDR = try await cpu.export(frame, edrEdit, format: .jpeg, sidecar: false)
        defer { try? FileManager.default.removeItem(at: jpgEDR[0].deletingLastPathComponent()) }
        let jpgSrc = try XCTUnwrap(CGImageSourceCreateWithURL(jpgEDR[0] as CFURL, nil))
        let jpgCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(jpgSrc, 0, nil))
        XCTAssertEqual(jpgCG.colorSpace?.name, CGColorSpace.displayP3)

        // 3. 81-Band Spectral B&W Sheet Film (all 6 emulsions) + Wratten Filters + Multigrade / Split-Grade Baryta Fiber Paper
        for bwID in ["acros100", "trix400", "delta100", "hp5plus", "doublex5222", "ortho80"] {
            let idx = try XCTUnwrap(frame.stocks.firstIndex { $0.id == bwID })
            XCTAssertTrue(frame.stocks[idx].isBW)
            XCTAssertTrue(frame.stocks[idx].hasPaper)
            XCTAssertFalse(frame.stocks[idx].paper)
            var bwEdit = Edit(index: idx, assisted: false)
            bwEdit.bwFilter = .w25
            bwEdit.bwGrade = 3.5
            bwEdit.bwTone = .seleniumFB
            bwEdit.enlargerBurn = EnlargerBurn(grad_ev: 0.6, grad_y: 0.45, grad_feather: 0.25, grad_angle: 0,
                                               rad_ev: 0, rad_x: 0.5, rad_y: 0.5, rad_radius: 0.3,
                                               rad_feather: 0.2, rad_invert: false)
            let bwCpu = try await cpu.develop(frame, bwEdit)
            let bwGpu = try await gpu.develop(frame, bwEdit)
            XCTAssertLessThan(meanAbsDiff(bwCpu, bwGpu), 4.0, "CPU and Metal must agree for B&W \(bwID)")

            let bwDec = try await cpu.resolve(frame, bwEdit)
            let bwRecipe = Recipe(frame, edit: bwEdit, decision: bwDec)
            let bwDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(bwRecipe))
            let bwReplayed = try bwDecoded.replay(on: frame)
            XCTAssertEqual(bwReplayed.index, idx)
            XCTAssertEqual(bwReplayed.bwFilter, .w25)
            XCTAssertEqual(bwReplayed.bwGrade ?? 2.0, 3.5, accuracy: 1e-4)
            XCTAssertEqual(bwReplayed.bwTone, .seleniumFB)
            XCTAssertEqual(bwReplayed.enlargerBurn, bwEdit.enlargerBurn)
            XCTAssertEqual(Session(frame, savedData: try JSONEncoder().encode(bwEdit)).edit, bwEdit,
                           "iPad Edit persistence must round-trip B&W settings for \(bwID)")

            // Verify Physical Split-Grade Printing (Soft G0 + Hard G5) CPU↔Metal + Recipe + Edit persistence
            var splitEdit = Edit(index: idx, assisted: false)
            splitEdit.finish.gate_mm = 200
            splitEdit.bwTone = .warmtoneFB
            splitEdit.bwSplitSoft = -0.35
            splitEdit.bwSplitHard = 0.65
            let splitCpu = try await cpu.develop(frame, splitEdit)
            let splitGpu = try await gpu.develop(frame, splitEdit)
            XCTAssertLessThan(meanAbsDiff(splitCpu, splitGpu), 4.0, "CPU and Metal must agree for Split-Grade \(bwID)")
            let splitDec = try await cpu.resolve(frame, splitEdit)
            let splitRecipe = Recipe(frame, edit: splitEdit, decision: splitDec)
            let splitDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(splitRecipe))
            let splitReplayed = try splitDecoded.replay(on: frame)
            XCTAssertEqual(splitReplayed.bwSplitSoft ?? 99, -0.35, accuracy: 1e-4)
            XCTAssertEqual(splitReplayed.bwSplitHard ?? 99, 0.65, accuracy: 1e-4)
            XCTAssertEqual(Session(frame, savedData: try JSONEncoder().encode(splitEdit)).edit, splitEdit)
        }
    }

    func testNaturalColorAndRawColorOptions() async throws {
        let cpu = Darkroom(backend: .cpu)
        let gpu = Darkroom(backend: .metal)
        let frame = try await fixture()

        // Natural is appended strictly after prior stocks so indices never shift.
        let natIdx = try XCTUnwrap(frame.stocks.firstIndex { $0.id == "natural" })
        XCTAssertTrue(frame.stocks[natIdx].isDigital)
        XCTAssertGreaterThan(natIdx, 7)

        // 1. CPU vs Metal GPU parity for Natural across sRGB, Display P3, and EDR 2.5x.
        for space in [nil, OutputColorSpace.displayP3, OutputColorSpace.edr25] {
            var edit = Edit(index: natIdx, assisted: false)
            edit.manual = [.exposure: 0.25, .warmth: 0.06, .tint: -0.03]
            edit.outputSpace = space
            let imgCPU = try await cpu.develop(frame, edit)
            let imgGPU = try await gpu.develop(frame, edit)
            let diff = meanAbsDiff(imgCPU, imgGPU)
            XCTAssertLessThan(diff, 4.0, "Natural CPU/Metal mismatch for space=\(String(describing: space)): \(diff)")
            if space == .displayP3 {
                XCTAssertEqual(imgCPU.colorSpace?.name, CGColorSpace.displayP3)
                XCTAssertEqual(imgGPU.colorSpace?.name, CGColorSpace.displayP3)
            } else if space == .edr25 {
                XCTAssertEqual(imgCPU.colorSpace?.name, CGColorSpace.itur_2100_PQ)
                XCTAssertEqual(imgGPU.colorSpace?.name, CGColorSpace.itur_2100_PQ)
            }

            let dec = try await cpu.resolve(frame, edit)
            let recipe = Recipe(frame, edit: edit, decision: dec)
            XCTAssertEqual(recipe.settings.material, "natural")
            let decoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
            let replayed = try decoded.replay(on: frame)
            XCTAssertEqual(replayed.index, natIdx)
            XCTAssertEqual(replayed.outputSpace, space)
            XCTAssertEqual(Session(frame, savedData: try JSONEncoder().encode(edit)).edit, edit)
        }

        // 2. Default-ON rawBradford, explicit opt-out persistence, legacy recipe replay, and lensShading round-trip without bumping rawProfileVersion.
        XCTAssertEqual(RAWExposure.currentProfileVersion, 2)
        XCTAssertTrue(Edit.fresh(raw: true).useRawBradford)
        XCTAssertTrue(Edit().useRawBradford)
        let rawFrame = Frame(id: frame.id, name: "SyntheticRaw", file: "source.dng",
                             width: frame.width, height: frame.height, anchor: 0, example: false)
        var rawEdit = Edit(rawBradford: true, lensShading: 0.65, index: natIdx, assisted: false)
        rawEdit.rawExposure = .camera
        rawEdit.rawProfileVersion = RAWExposure.currentProfileVersion
        let rawRecipe = Recipe(rawFrame, edit: rawEdit, decision: Decision())
        XCTAssertEqual(rawRecipe.settings.raw_profile_version, 2)
        XCTAssertEqual(rawRecipe.settings.raw_bradford, true)
        XCTAssertEqual(rawRecipe.settings.lens_shading ?? 0, 0.65, accuracy: 1e-4)
        let rawDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(rawRecipe))
        let rawReplayed = try rawDecoded.replay(on: rawFrame)
        XCTAssertEqual(rawReplayed.rawBradford, true)
        XCTAssertEqual(rawReplayed.lensShading ?? 0, 0.65, accuracy: 1e-4)
        XCTAssertEqual(rawReplayed.rawProfileVersion, 2)

        // Explicit opt-out persists across saved sessions.
        var offEdit = Edit.fresh(raw: true)
        offEdit.rawBradford = false
        let offSession = Session(rawFrame, savedData: try JSONEncoder().encode(offEdit))
        XCTAssertEqual(offSession.edit.rawBradford, false)
        XCTAssertFalse(offSession.edit.useRawBradford)

        // Legacy recipe omitting raw_bradford replays with Bradford disabled.
        let legacyRecipe = Recipe(rawFrame, edit: offEdit, decision: Decision())
        XCTAssertNil(legacyRecipe.settings.raw_bradford)
        let legacyDecoded = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(legacyRecipe))
        let legacyReplayed = try legacyDecoded.replay(on: rawFrame)
        XCTAssertEqual(legacyReplayed.rawBradford, false)
        XCTAssertFalse(legacyReplayed.useRawBradford)

        // Compare baseline resolves to Natural rather than hidden Neutral.
        let compareSession = Session(frame)
        XCTAssertEqual(compareSession.baseline.edit.parentStock.id, "natural")
    }
}
