import Foundation
import AppKit

@main struct BridgeChecks {
    @MainActor static func checkAutoExposure() throws {
        let raw = URL(fileURLWithPath: "/synthetic-frame.3FR")
        let jpeg = URL(fileURLWithPath: "/synthetic-frame.jpg")
        let studio = Studio()
        let ids = studio.library.add([raw, jpeg], framing: [:])
        studio.createRoll(ids, stockID: "ektachrome100", fresh: true)
        studio.setDefault("negative", roll: studio.library.index.rolls[0])
        var edit = studio.library.frames[raw.path]!.edit
        precondition(!edit.autoExposure && !edit.assist && edit.json["auto_exposure"] as? Bool == false)
        precondition(edit.raw_exposure == .camera && edit.json["raw_exposure"] as? String == "camera")
        precondition(edit.raw_profile_version == 2 && edit.json["raw_profile_version"] as? Int == 2)
        precondition(edit.raw_chroma_clean == true && edit.json["raw_chroma_clean"] as? Bool == true)
        precondition(studio.library.frames[jpeg.path]!.edit.assist)
        precondition(studio.library.frames[jpeg.path]!.edit.json["raw_exposure"] == nil)
        precondition(studio.library.frames[jpeg.path]!.edit.json["raw_profile_version"] == nil)
        precondition(studio.library.frames[jpeg.path]!.edit.raw_chroma_clean == nil)
        precondition(studio.library.frames[jpeg.path]!.edit.json["raw_chroma_clean"] as? Bool == false)
        edit.setStock("ektachrome100")
        edit.auto_exposure = true
        edit = try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(edit))
        edit.setStock("negative")
        precondition(edit.autoExposure && !edit.assist)
        edit.assist = true
        edit.setStock("ektachrome100")
        precondition(!edit.assist && edit.autoExposure)
        edit.setStock("negative")
        precondition(edit.assist)
        var legacy = edit.json
        legacy.removeValue(forKey: "auto_exposure")
        let reopened = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(reopened.assist && reopened.autoExposure && reopened.json["auto_exposure"] as? Bool == true)

        let m = Studio()
        m.setAutoExposure(true)
        m.setRAWExposure(.camera)
        m.resetRAWExposure()
        precondition(!m.edit.autoExposure && m.edit.raw_exposure == nil && !m.canUndo)
        m.isRaw = true
        m.edit = Edit(for: raw)
        precondition(m.edit.manual["film_ev"] == 0)
        m.edit.setStock("ektachrome100")
        m.edit.manual["warmth"] = 0.1
        m.edit.finish.grain = 0.3
        m.edit.crop = [0, 0.1, 1, 0.8]
        m.edit.manual["film_ev"] = 0.31
        m.changed()
        let before = m.edit
        m.setRAWExposure(.linear)
        let linear = m.edit
        precondition(linear.json["raw_exposure"] as? String == "linear" && linear.manual == before.manual)
        m.setAutoExposure(true)
        m.setRAWExposure(.camera)
        precondition(m.edit.autoExposure && !m.edit.assist && m.edit.rawExposure == .linear)
        m.setAutoExposure(false)
        precondition(m.edit == linear)
        m.undo()
        precondition(m.edit.autoExposure && m.edit.rawExposure == .linear)
        m.undo()
        precondition(m.edit == linear)
        m.undo()
        precondition(m.edit == before)
        m.undo(true)
        precondition(m.edit == linear)
        m.setAutoExposure(true)
        let metered = m.edit
        m.resetRAWExposure()
        var expected = before
        expected.manual["film_ev"] = 0
        precondition(m.edit == expected)
        m.resetRAWExposure()
        m.undo()
        precondition(m.edit == metered)
        m.undo(true)
        precondition(m.edit == expected)

        m.edit.raw_profile_version = 1
        m.edit.manual["film_ev"] = -0.7
        m.changed()
        let replay = m.edit
        m.resetRAWExposure()
        precondition(m.edit == expected)
        m.undo()
        precondition(m.edit == replay)
        m.setRAWExposure(.linear)
        m.setRAWExposure(.camera)
        precondition(m.edit.raw_profile_version == 2 && m.edit.manual == replay.manual)
        let camera = RAWExposure.camera
        precondition(!camera.caption(auto: false, cameraEV: 0, toneCurve: true).contains("Linear RAW"))
        precondition(camera.details(auto: false, cameraEV: 0, compensation: nil, toneCurve: true).contains("X2D"))
    }

    @MainActor static func checkRAWLibraryMigration() throws {
        let catalog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: catalog) }
        var library = MacLibrary()
        let ids = library.add(["legacy.3FR", "slide.dng", "subject.raf", "auto.cr3", "override.arw", "keep.jpg"]
            .map { URL(fileURLWithPath: "/" + $0) }, framing: [:])
        var old = Edit(negative_stock: "ektar100")
        old.auto_exposure = nil
        old.crop = [0, 0.1, 1, 0.9]
        old.manual["film_ev"] = 0.31
        old.finish.grain = 0.45
        for id in ids {
            library.frames[id]?.edit = old
            library.frames[id]?.decision = Data("{}".utf8)
        }
        library.frames[ids[1]]?.edit.setStock("ektachrome100")
        library.frames[ids[1]]?.edit.assist = true
        library.frames[ids[2]]?.edit.subject = [0.1, 0.2, 0.3, 0.4]
        library.frames[ids[3]]?.edit.auto_exposure = true
        library.frames[ids[4]]?.edit.raw_exposure = .linear
        library.frames[ids[4]]?.edit.auto_exposure = false
        try JSONEncoder().encode(library).write(to: catalog)

        let studio = Studio(libraryURL: catalog)
        let saved = try JSONDecoder().decode(MacLibrary.self, from: Data(contentsOf: catalog))
        precondition(studio.libraryIssue.isEmpty && saved.frames == studio.library.frames)
        for id in ids.prefix(4) {
            precondition(saved.frames[id]!.edit.raw_exposure == .camera && saved.frames[id]!.decision == nil)
            precondition(saved.frames[id]!.edit.raw_chroma_clean == nil)
            precondition(saved.frames[id]!.edit.json["raw_chroma_clean"] as? Bool == false)
        }
        var expected = old
        expected.raw_exposure = .camera
        expected.raw_profile_version = 1
        expected.auto_exposure = false
        expected.assist = false
        precondition(saved.frames[ids[0]]!.edit == expected)
        var slide = saved.frames[ids[1]]!.edit
        precondition(slide.assist && !slide.autoExposure)
        slide.setStock("negative")
        precondition(!slide.assist)
        precondition(saved.frames[ids[2]]!.edit.assist && !saved.frames[ids[2]]!.edit.autoExposure)
        precondition(saved.frames[ids[3]]!.edit.assist && saved.frames[ids[3]]!.edit.autoExposure)
        library.frames[ids[4]]?.edit.raw_profile_version = 1
        for id in ids.suffix(2) { precondition(saved.frames[id] == library.frames[id]) }

        var frame = MacFrame(url: URL(fileURLWithPath: "/camera.3fr"))
        frame.edit.raw_profile_version = nil
        frame.edit.setStock("ektachrome100")
        frame.edit.finish.grain = 0
        frame.edit.manual["warmth"] = 0.2
        for kind in ["default", "manual", "locked", "replay", "auto"] {
            var item = frame
            if kind == "manual" { item.edit.manual["film_ev"] = -0.7 }
            if kind == "locked" { item.edit.locks = ["film_ev"] }
            if kind == "replay" { item.decision = Data("{}".utf8) }
            if kind == "auto" { item.edit.auto_exposure = true }
            var expected = item
            expected.edit.raw_profile_version = kind == "default" ? 2 : 1
            precondition(item.migrateRAWExposure() && item == expected)
            precondition(!item.migrateRAWExposure())
        }
    }

    @MainActor static func checkRAWChromaDefaults() throws {
        var edit = Edit(for: URL(fileURLWithPath: "/synthetic.dng"))
        edit.finish.grain = 0
        for (id, _) in selectableStocks {
            edit.setStock(id)
            precondition(edit.json["raw_chroma_clean"] as? Bool == true)
            let versions = edit.versions
            for version in versions.releases + versions.experiments {
                edit.selectVersion(version)
                let decoded = try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(edit))
                precondition(decoded.json["raw_chroma_clean"] as? Bool == true)
                precondition(decoded.json["raw_noise_version"] as? Int == 2)
                if version.negativeFidelity != true {
                    precondition(decoded.json["bayer_chroma_clean"] as? Bool != true)
                }
            }
        }
        edit.setStock("original")
        var old = edit.json
        old.removeValue(forKey: "raw_noise_version")
        let chroma = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(chroma.raw_chroma_clean == true && chroma.json["raw_noise_version"] == nil)
        old.removeValue(forKey: "raw_chroma_clean")
        let saved = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(saved.raw_chroma_clean == nil && saved.json["raw_chroma_clean"] as? Bool == false)
    }

    // Pass the noisy Bayer fixture generated by tests/test_raw_chroma.py.
    @MainActor static func checkRAWChromaReplay(_ engine: PipeEngine, file: String) throws {
        let url = URL(fileURLWithPath: file)
        var edit = Edit(for: url)
        edit.setStock("original")
        edit.finish.grain = 0
        var chroma = edit
        chroma.raw_noise_version = nil
        var legacy = chroma
        legacy.raw_chroma_clean = nil
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".film.json")
        defer { try? FileManager.default.removeItem(at: temp) }
        var renders = [Data]()
        for state in [edit, chroma, legacy, edit] {
            let request: Object = ["source": file, "settings": state.json, "mode": "current",
                                   "edge": 320, "linear_surface": true, "freeze_decision": true]
            let (reply, images) = try engine.call(request)
            let recipe = reply["frozen"] as! Object
            let settings = recipe["settings"] as! Object
            precondition(settings["raw_chroma_clean"] as? Bool == state.raw_chroma_clean)
            precondition(settings["raw_noise_version"] as? Int == state.raw_noise_version)
            precondition(settings["bayer_chroma_clean"] == nil)
            try JSONSerialization.data(withJSONObject: recipe).write(to: temp)
            let (loaded, replay) = try engine.call(["source": file, "mode": "load", "recipe": temp.path,
                                                    "edge": 320, "linear_surface": true])
            precondition((loaded["settings"] as? Object)?["raw_chroma_clean"] as? Bool == state.raw_chroma_clean)
            precondition(images.count == 1 && images == replay)
            renders.append(images[0])
        }
        precondition(Set(renders).count == 3 && renders.first == renders.last)

        // Applying a draft must preserve the recipe's omitted switches, even
        // if a fresh edit would enable a newer input transform.
        chroma.raw_bradford = false
        let (lab, _) = try engine.call(["source": file, "mode": "lab", "settings": chroma.json,
                                        "axis": "g.peak", "changes": ["g.peak": 5.0]])
        let studio = Studio()
        studio.edit = chroma
        studio.inStockLab = true
        try studio.applyVariation(lab["frozen"] as! Object, name: "Replay check", save: false)
        precondition(!studio.edit.rawBradford && studio.edit.raw_chroma_clean == true)
        precondition(studio.edit.raw_noise_version == nil)
    }

    @MainActor static func checkStockVersions() throws {
        let reviewSlides: Set<String> = ["velvia50", "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"]
        for id in ["negative", "original"] + slideStocks.map(\.0) {
            var edit = Edit()
            edit.setStock(id)
            let fresh = edit, choices = edit.versions
            precondition(choices.current == choices.releases.first && choices.badge == nil)
            let expectedReleases = (id == "negative" || (edit.material == "reversal" && !reviewSlides.contains(id))) ? 3 : 2
            precondition(choices.releases.count == expectedReleases)
            for version in choices.releases + choices.experiments {
                edit.selectVersion(version)
                precondition(edit.versions.current == version && edit.assist == fresh.assist)
                precondition(edit.canBeRollStock == (version.variant == nil && version.areaGrain && !version.stockGrain))
                precondition(edit.json["stock_variant"] as? String == version.variant)
                if version.variant == nil { precondition(edit.json["stock_variant"] == nil) }
                if version.id == "v1" { precondition(edit.area_grain == reviewSlides.contains(id)) }
                if version.stockGrain { precondition(edit.area_grain == true && edit.stock_grain == true) }
                let saved = try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(edit))
                precondition(saved == edit)
            }
            edit.selectVersion(choices.releases[0])
            precondition(edit == fresh)
        }
        var legacy = Edit(material: "reversal")
        legacy.area_grain = nil
        legacy.slide_view = nil
        precondition(legacy.versions.current?.id == "v1" && legacy.json["area_grain"] as? Bool == false)
        let trial = StockVariant(id: "test-version", name: "Test · Independent RGB", model: "test")
        let previous = StockVariant(id: "old", name: "Test · Independent RGB", model: "old")
        var latest = trial
        latest.supersedes = previous.id
        let catalog = [latest, previous]
        let choices = StockVersions(stock: legacy.stockID, area: nil, grain: nil, view: "lab_scan",
                                    variant: nil, variants: catalog)
        precondition(choices.experiments.compactMap(\.variant) == [latest.id])
        let archived = StockVersions(stock: legacy.stockID, area: true, grain: nil, view: "lab_scan",
                                     variant: previous.id, variants: catalog)
        precondition(archived.current?.name == "Test · Legacy filters")
        precondition(StockVariant.current(previous.id, in: catalog) == latest.id)
        precondition(StockVariant.current(latest.id, in: catalog) == latest.id)
        precondition(StockVariant.current(nil, in: catalog) == nil)
        let studio = Studio()
        studio.edit = legacy
        studio.edit.manual["film_ev"] = 0.5
        studio.changed()
        let before = studio.edit
        studio.edit.selectVersion(choices.experiments[0])
        studio.changed()
        let independent = studio.edit
        precondition(independent.json["stock_variant"] as? String == trial.id)
        precondition(independent.effectiveSlideView == "lab_scan" && independent.manual == before.manual)
        precondition(independent.area_grain == true && independent.stock_grain == nil)
        studio.undo()
        precondition(studio.edit == before)
        studio.undo(true)
        precondition(studio.edit == independent)
        studio.edit.setStock("provia100f")
        precondition(studio.edit.stock_variant == nil)

        var cs = Edit()
        cs.setStock("cinestill800t")
        let csFresh = cs
        precondition(cs.highlight_recovery == true && cs.json["highlight_recovery"] as? Bool == true)
        precondition(cs.asymmetric_dir == true && cs.json["asymmetric_dir"] as? Bool == true)
        precondition(cs.two_pop_grain == true && cs.json["two_pop_grain"] as? Bool == true)
        precondition(cs.bayer_chroma_clean == true && cs.json["bayer_chroma_clean"] as? Bool == true)
        precondition(cs.versions.releases.map(\.id) == ["v7", "v5"])
        precondition(cs.versions.current?.id == "v7" && cs.versions.badge == nil)
        cs.selectVersion(cs.versions.releases[1])
        precondition(cs.highlight_recovery == nil && cs.json["highlight_recovery"] as? Bool == false)
        precondition(cs.asymmetric_dir == nil && cs.json["asymmetric_dir"] as? Bool == false)
        precondition(cs.versions.current?.id == "v5" && cs.versions.badge == "v5")
        let csDecodedV5 = try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(cs))
        precondition(csDecodedV5 == cs && csDecodedV5.versions.current?.id == "v5")
        cs.selectVersion(cs.versions.releases[0])
        precondition(cs == csFresh)
        cs.setStock("negative")
        precondition(cs.highlight_recovery == true && cs.asymmetric_dir == true && cs.two_pop_grain == true && cs.bayer_chroma_clean == true)
        precondition(cs.versions.current?.id == "v3" && cs.versions.badge == nil)
        cs.setStock("original")
        precondition(cs.highlight_recovery == nil && cs.json["highlight_recovery"] == nil)
        precondition(cs.asymmetric_dir == nil && cs.json["asymmetric_dir"] == nil)
        studio.edit.selectVersion(studio.edit.versions.experiments[0])
        studio.edit.setStock("negative")
        precondition(studio.edit.stock_grain == nil && studio.edit.area_grain == true)
        precondition(studio.edit.versions.current == studio.edit.versions.releases.first)

        // CineStill 800T highlight-recovery experimental variant preserves Halation and requires RAW.
        let csVariant = StockVariant(id: "cinestill800t-15d-v1", name: "15D · Highlight recovery",
                                     model: "cs15d", stock: "cinestill800t", kind: "highlight_recovery")
        precondition(csVariant.isHighlightRecovery)
        let csVersions = StockVersions(stock: "cinestill800t", area: true, grain: nil, view: nil,
                                       variant: nil, variants: [csVariant], negativeFidelity: true)
        precondition(csVersions.releases.map(\.id) == ["v7", "v5"])
        precondition(csVersions.experiments.count == 1 && csVersions.experiments[0].requiresRaw)
        var csEdit = Edit()
        csEdit.setStock("cinestill800t")
        precondition(csEdit.supportsHalation)
        csEdit.selectVersion(csVersions.experiments[0])
        precondition(csEdit.json["stock_variant"] as? String == "cinestill800t-15d-v1")
        if allStockVariants.contains(where: { $0.id == "cinestill800t-15d-v1" }) {
            precondition(csEdit.supportsHalation)
            precondition(csEdit.activeVariant?.isHighlightRecovery == true)
        }

        // Under Review categorization matches Color Negative (12), Cinema (7), Reversal (7).
        precondition(underReviewSubgroups.map(\.0) == [.colorNegative, .cinema, .reversal])
        precondition(underReviewSubgroups.map(\.1.count) == [12, 7, 7])
        precondition(Set(underReviewSubgroups.flatMap(\.1).map(\.0)) == underReviewStocks)
    }

    @MainActor static func checkSlideViews() throws {
        let fresh = Edit(material: "reversal", raw: true)
        precondition(!fresh.assist && fresh.effectiveSlideView == "lightbox")
        var edit = Edit()
        edit.manual["film_ev"] = 0.31
        edit.locks = ["film_ev"]
        for (stock, _) in slideStocks {
            edit.setStock(stock)
            precondition(edit.json["slide_view"] as? String == "lightbox" && !edit.assist)
        }
        edit.slide_view = "lab_scan"
        edit.assist = true
        edit.setStock("negative")
        precondition(edit.assist && edit.json["slide_view"] == nil && edit.json["inactiveAssist"] == nil)
        edit.assist = false
        edit = try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(edit))
        edit.setStock("ektachrome100")
        precondition(edit.assist && edit.effectiveSlideView == "lab_scan")
        precondition(edit.manual["film_ev"] == 0.31 && edit.locks == ["film_ev"])
        var old = edit.json
        old.removeValue(forKey: "slide_view")
        var legacy = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(legacy.assist && legacy.effectiveSlideView == "lab_scan" && legacy.manual == edit.manual)
        legacy.setStock("negative")
        legacy.setStock("provia100f")
        precondition(legacy.assist && legacy.effectiveSlideView == "lab_scan")
        edit.setStock("negative")
        precondition(!edit.assist)

        let studio = Studio()
        let ids = studio.library.add([URL(fileURLWithPath: "/synthetic-1.raf"), URL(fileURLWithPath: "/synthetic-2.raf")], framing: [:])
        studio.createRoll(ids, stockID: "ektachrome100", fresh: true)
        for id in ids { precondition(studio.library.frames[id]?.edit == fresh) }
        legacy.setStock("ektachrome100")
        studio.library.frames[ids[0]]?.edit = legacy
        studio.library.frames[ids[0]]?.individual = true
        studio.library.frames[ids[0]]?.decision = Data("{}".utf8)
        studio.relink([ids[0]], to: studio.library.index.rolls[0])
        precondition(studio.library.frames[ids[0]]?.decision != nil)
        studio.setDefault("velvia100", roll: studio.library.index.rolls[0])
        precondition(studio.library.frames[ids[0]]?.edit.assist == true)
        precondition(studio.library.frames[ids[0]]?.edit.effectiveSlideView == "lab_scan")
        precondition(studio.library.frames[ids[1]]?.edit.assist == false)
        precondition(studio.library.frames[ids[1]]?.edit.effectiveSlideView == "lightbox")
        let catalog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: catalog) }
        studio.library.frames[ids[0]]?.edit.slide_view = nil
        try JSONEncoder().encode(studio.library).write(to: catalog)
        let restored = Studio(libraryURL: catalog)
        let reopened = restored.library.frames[ids[0]]!.edit
        precondition(reopened.effectiveSlideView == "lab_scan" && reopened.assist)
        precondition(reopened.locks == legacy.locks && reopened.manual == legacy.manual)
        precondition(restored.library.frames[ids[1]]?.edit.effectiveSlideView == "lightbox")
    }

    static func checkSlideReplay(_ engine: PipeEngine, file: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("scan.jpg")
        var settings = Edit(material: "reversal", assist: true)
        settings.slide_view = "lab_scan"
        settings.manual["film_ev"] = 0.31
        settings.locks = ["film_ev"]
        _ = try engine.call(["source":file, "mode":"export", "settings":settings.json, "target":target.path])
        let (old, scan) = try engine.call(["source":file, "mode":"load", "settings":Edit().json,
                                           "recipe":target.path + ".film.json", "edge":320, "linear_surface":true])
        let wire = old["settings"] as! Object
        precondition(wire["slide_view"] == nil)
        var loaded = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject:wire))
        precondition(loaded.assist && loaded.effectiveSlideView == "lab_scan")
        precondition(loaded.locks == settings.locks && loaded.manual == settings.manual)
        let frozen = old["frozen"] as! Object
        for view in ["lightbox", "lab_scan"] {
            loaded.slide_view = view
            let (current, image) = try engine.call(["source":file, "mode":"current", "settings":loaded.json,
                                                    "frozen":frozen, "edge":320, "linear_surface":true])
            precondition((old["resolved"] as? [String:Double]) == (current["resolved"] as? [String:Double]))
            precondition((scan == image) == (view == "lab_scan"))
        }
    }

    @MainActor static func checkInspection(_ single:Presentation) {
        let studio=Studio()
        studio.originalSize=CGSize(width:11656,height:8742)
        studio.setCrop([0.25, 0, 0.5, 1])
        precondition(studio.nativeSize == CGSize(width: 5828, height: 8742))
        studio.undo()
        precondition(studio.edit.crop == nil)
        studio.undo(true)
        precondition(studio.edit.crop != nil)
        studio.undo()
        studio.presentation=single
        let edit=studio.edit
        for backing in [1.0,2.0] {
            studio.resizeInspection(CGSize(width:900*backing,height:600*backing))
            for mode in ["current","proof","unassisted"] {
                studio.setMode(mode)
                studio.pick(0.4,0.3)
                precondition(studio.mode=="detail" && studio.zoom==1)
                let actual=studio.inspection
                precondition(actual.pixels==[Int(900*backing),Int(600*backing)])
                let origin=actual.origin(studio.point)
                let first=actual.pixel(at:.zero,origin:origin)!
                let second=actual.pixel(at:CGPoint(x:1,y:0),origin:origin)!
                precondition(second.x-first.x==1 && first.y==second.y)
                studio.stepZoom(inward:true)
                precondition(studio.zoom==1.25)
                studio.pan(CGSize(width:-125,height:250))
                let c=studio.inspection.center(studio.point)
                precondition(abs(c.x-4762.4)<0.001 && abs(c.y-2422.6)<0.001)
                studio.stepZoom(inward:false)
                precondition(studio.zoom==1 && studio.inspection.center(studio.point)==c)
                studio.magnify(99)
                precondition(studio.zoom==32)
                studio.pan(CGSize(width:-1e6,height:1e6))
                let edge=studio.inspection
                let corner=CGPoint(x:edge.bounds.width-1,y:0)
                precondition(edge.pixel(at:corner,origin:edge.origin(studio.point))==CGPoint(x:11655,y:0))
                precondition(edge.tilePixels==edge.pixels.map{$0+2})
                studio.fitPhoto()
                precondition(studio.mode==mode && studio.edit==edit)
            }
        }
        let odd=Inspection(source:studio.nativeSize,viewport:CGSize(width:1001,height:713),zoom:1)
        precondition(odd.origin([0.5,0.5])==CGPoint(x:-5328,y:-4014))
        let large=Inspection(source:studio.nativeSize,viewport:CGSize(width:6016,height:3384),zoom:1)
        precondition(large.pixels==[4096,3384] && large.levels.first==1)
        precondition(large.center([1,1])==CGPoint(x:9608,y:7050))
        studio.setMode("current")
        studio.stepZoom(inward:true)
        precondition(studio.zoom==0.5)
        studio.stepZoom(inward:false)
        precondition(studio.mode=="current")
        studio.originalSize=CGSize(width:360,height:240)
        studio.magnify(1)
        studio.stepZoom(inward:true)
        studio.stepZoom(inward:false)
        precondition(studio.mode=="detail" && studio.zoom==1)
    }

    @MainActor static func checkCropGeometryAndExport() throws {
        var g = CropGeometry.identity
        g = g.rotatedCW()
        precondition(g.rotate == 90 && !g.flip_h && !g.flip_v)
        g = g.flippedHorizontal()
        precondition(g.rotate == 90 && g.flip_h)
        g = g.rotatedCW()
        precondition(g.rotate == 180 && !g.flip_h && g.flip_v)
        let box = Framing.inscribed(Framing.full, aspect: 1.5, angle: 10.0)
        precondition(Framing.isInsideRotated(box, aspect: 1.5, angle: 10.0))
        precondition(box.width < 1.0 && box.height < 1.0)
        let opts = ExportOptions(outputEdge: 2048, jpegQuality: 88, preserveMetadata: true)
        let scaled = opts.resolvedDimensions(for: CGSize(width: 6000, height: 4000))
        precondition(Int(scaled.width) == 2048 && Int(scaled.height) == 1365)
        let noUpscale = opts.resolvedDimensions(for: CGSize(width: 1200, height: 800))
        precondition(noUpscale == CGSize(width: 1200, height: 800))

        let studio = Studio()
        studio.originalSize = CGSize(width: 6000, height: 4000)
        studio.setCrop([0.1, 0.1, 0.8, 0.8], geometry: CropGeometry(rotate: 90, flip_h: true, angle: 3.5))
        precondition(studio.nativeSize == CGSize(width: 3200, height: 4800))
        precondition(studio.edit.json["geometry"] != nil)
        studio.undo()
        precondition(studio.edit.crop == nil && studio.edit.geometry == nil)
        precondition(studio.edit.json["geometry"] == nil)
    }

    @MainActor
    static func main() throws {
        try checkAutoExposure()
        try checkRAWLibraryMigration()
        try checkRAWChromaDefaults()
        try checkStockVersions()
        try checkSlideViews()
        try checkCropGeometryAndExport()
        let engine=PipeEngine()
        if let raw = ProcessInfo.processInfo.environment["FC_TEST_BAYER_DNG"] {
            try checkRAWChromaReplay(engine, file: raw)
        }
        let file=CommandLine.arguments[1]
        try checkSlideReplay(engine, file: file)
        var edit=Edit()
        edit.subject=[0.39,0.18,0.19,0.24]
        edit.manual["warmth"]=0.11
        edit.locks=["warmth"]
        let (r,frames)=try engine.call(["source":file,"settings":edit.json,"mode":"current","edge":320,"linear_surface":true])
        let theValues=r["resolved"] as! [String:Double]
        precondition(theValues["warmth"]==0.11 && frames.count==1 && frames[0].count>1000)
        let dimensions=r["surface_sizes"] as! [[Int]]
        let picture=surface(frames[0],dimensions[0])
        precondition(picture?.width==320 && picture?.bitsPerComponent==16)
        let json=try JSONSerialization.data(withJSONObject:r["settings"]!)
        var state=try JSONDecoder().decode(Edit.self,from:json)
        state.finish_scale=edit.finish_scale
        precondition(edit==state)
        for verIndex in [0, 1] {
            var csEdit = Edit()
            csEdit.setStock("cinestill800t")
            csEdit.selectVersion(csEdit.versions.releases[verIndex])
            let (csReply, csFrames) = try engine.call(["source":file,"settings":csEdit.json,"mode":"current","edge":160,"linear_surface":true])
            precondition(csFrames.count == 1 && csFrames[0].count > 1000)
            let csJSON = try JSONSerialization.data(withJSONObject: csReply["settings"]!)
            var csState = try JSONDecoder().decode(Edit.self, from: csJSON)
            csState.finish_scale = csEdit.finish_scale
            precondition(csEdit == csState)
        }
        let (refined,final)=try engine.call(["source":file,"settings":edit.json,"mode":"current","edge":320,"linear_surface":true,"settled":true])
        precondition(refined["settled"] as? Bool == true && final.first?.count==frames.first?.count)
        precondition(refined["resolved"] as? [String:Double]==theValues)
        let (brackets,visible)=try engine.call(["source":file,"settings":edit.json,"mode":"strips","linear_surface":true])
        let candidates=brackets["strips"] as! [[String:Double]]
        precondition(candidates.count==3 && visible.count==3 && candidates.contains{$0["delta"]==0})
        edit.material="reversal"
        precondition(!edit.assist && edit.effectiveSlideView == "lightbox")
        let (s,roll)=try engine.call(["source":file,"settings":edit.json,"mode":"compare"])
        let sol=s["resolved"] as! [String:Double]
        precondition(roll.count==4 && sol["print_ev"]==0 && sol["warmth"]==0.11)
        // Retain lazy rows from retired sheets while replacing the presentation.
        // This used to subscript the latest (often single-image) array.
        let tiles=[NSImage(size:NSSize(width:64,height:32)),NSImage(size:NSSize(width:32,height:64))]
        let former=try Presentation([tiles[0],tiles[1],tiles[0]],brackets,mode:"strips")
        let four=try Presentation(tiles+tiles,s,mode:"compare")
        let single=try Presentation([tiles[1]],r,mode:"current")
        checkInspection(single)
        for _ in 0..<1000 {
            var live=former
            let oldRows=live.items
            live=four
            let oldGrid=live.items
            live=single
            precondition(oldRows.last?.metadata["value"]==candidates.last?["value"])
            precondition(oldGrid.last?.id==3 && live.items.count==1)
        }
        let invalid=try? Presentation([tiles[0]],brackets,mode:"strips")
        precondition(invalid==nil)
        let geometry=Inspection(source:CGSize(width:6000,height:4000),viewport:CGSize(width:1680,height:1080),zoom:2)
        precondition(geometry.pixels==[840,540])
        precondition(geometry.center([0.5,0.5],drag:CGSize(width:100,height:-10))==CGPoint(x:2950,y:2005))
        precondition(geometry.center([0,1])==CGPoint(x:420,y:3730))
        edit.filter_81c=true
        edit.finish.gate_mm=90
        for stock in slideStocks {
            edit.slide_stock=stock.0
            for mode in ["strips","compare","detail","current"] {
                let (reply,panels)=try engine.call(["source":file,"settings":edit.json,"mode":mode,
                      "point":[0.99,0.1],"viewport":[190,110],"linear_surface":true])
                var settings=try JSONDecoder().decode(Edit.self,from:JSONSerialization.data(withJSONObject:reply["settings"]!))
                settings.finish_scale=edit.finish_scale
                precondition(settings==edit)
                let sizes=reply["surface_sizes"] as! [[Int]]
                precondition(panels.count==sizes.count)
                let pictures=zip(panels,sizes).map { pair -> NSImage in
                    let cg=surface(pair.0,pair.1)!
                    return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
                }
                let sheet=try Presentation(pictures,reply,mode:mode)
                if mode=="detail" { precondition(sheet.region?.size==CGSize(width:190,height:110)) }
            }
        }
        edit.material="original"
        let (_,other)=try engine.call(["source":file,"settings":edit.json,"mode":"unassisted","edge":420])
        precondition(other.count==1 && other[0].count>1000)
        // Exercise the 5 additional emulsions, Instant family, Under Review stocks, and Kodak 2383 output.
        for id in ["pro400h", "ektar100", "vision3_250d", "aerocolor125", "fp100c",
                   "gold200", "superia400", "vision3_500t", "velvia50", "eastman_5247",
                   "astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200"] {
            var e = Edit()
            e.setStock(id)
            precondition(e.stockID == id && e.paper == nil)
            precondition(e.isUnderReview == underReviewStocks.contains(id))
            let (rep, imgs) = try engine.call(["source":file,"settings":e.json,"mode":"current","edge":260,"linear_surface":true])
            precondition(imgs.count == 1 && imgs[0].count > 1000)
            let decoded = try JSONDecoder().decode(Edit.self, from: JSONSerialization.data(withJSONObject: rep["settings"]!))
            precondition(decoded.stockID == id && decoded.paper == nil)
        }
        var cine = Edit()
        cine.paper = "kodak_2383"
        let (cineRep, cineImgs) = try engine.call(["source":file,"settings":cine.json,"mode":"current","edge":260,"linear_surface":true])
        precondition(cineImgs.count == 1 && (cineRep["settings"] as? [String: Any])?["paper"] as? String == "kodak_2383")
        for path in CommandLine.arguments.dropFirst(2) {
            var base=Edit()
            // These subject warnings were measured with the original RAW meter.
            base.auto_exposure = true
            let (shadows,_)=try engine.call(["source":path,"mode":"current","settings":base.json,"edge":360])
            precondition(offerTestStrips(base,shadows))
            base.locks=["film_ev"]
            precondition(!offerTestStrips(base,shadows))
            base=Edit(intent:"silhouette")
            precondition(!offerTestStrips(base,shadows))
            base=Edit()
            base.manual["film_ev"]=1
            precondition(!offerTestStrips(base,shadows))
        }
        print("Desktop transport passed · editable locked subject, negative, reversal, four views, original film.")
    }
}
