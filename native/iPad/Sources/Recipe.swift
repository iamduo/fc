import Foundation
import ImageIO
import UniformTypeIdentifiers

// The same filmcomputer.photo.1 and filmcomputer.photo.2 documents that
// Darkroom.Recipe.parse reads. A replay keeps the saved decision until a
// metering input changes.
enum AnyJSON: Codable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([AnyJSON])
    case object([String: AnyJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([AnyJSON].self) { self = .array(a) }
        else if let o = try? c.decode([String: AnyJSON].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value") }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    var foundationValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .int(let i): return i
        case .double(let d): return d
        case .string(let s): return s
        case .array(let a): return a.map(\.foundationValue)
        case .object(let o): return o.mapValues(\.foundationValue)
        }
    }

    static func from(_ value: Any) -> AnyJSON {
        if let b = value as? Bool { return .bool(b) }
        if let i = value as? Int { return .int(i) }
        if let d = value as? Double { return .double(d) }
        if let s = value as? String { return .string(s) }
        if let a = value as? [Any] { return .array(a.map(from)) }
        if let o = value as? [String: Any] { return .object(o.mapValues(from)) }
        return .null
    }
}

struct Recipe: Codable {
    struct Settings: Codable {
        let material: String
        let assist: Bool
        let intent: Intent
        let crop, subject: [Double]?
        let geometry: CropGeometry?
        let manual: [String: Double]
        let locks: [String]
        let finish: Finish
        let slide_stock: String
        let slide_view: String?
        let stock_variant: String?
        let negative_stock: String?
        let instant_stock: String?
        let bw_stock: String?
        let bw_filter: BWContrastFilter?
        let bw_grade: Double?
        let bw_tone: BWPaperTone?
        let bw_split_soft: Double?
        let bw_split_hard: Double?
        let filter_81c: Bool
        let lens_filter: LensFilter?
        let area_grain, stock_grain, wide_tiff, one_light, auto_exposure, highlight_recovery: Bool?
        let asymmetric_dir, two_pop_grain, bayer_chroma_clean: Bool?
        let chemical_acutance: Bool?
        let lens_glass: LensGlassMode?
        let dev_process: DevProcessMode?
        let scene_light: SceneLightPrior?
        let output_space: OutputColorSpace?
        let enlarger_burn: EnlargerBurn?
        let raw_exposure: RAWExposure?
        let raw_profile_version: Int?
        let raw_chroma_clean: Bool?
        let raw_noise_version: Int?
        let raw_bradford: Bool?
        let lens_shading: Double?
        let paper: String?
        let virtual: VirtualStock?
    }
    struct Evidence: Codable {
        let decision: Report
        struct Report: Codable {
            let reason, status: String
            let subject_source: String?
            let gain, risk: Double?
        }
    }
    let platform: String?
    let schema, source_sha256, renderer_sha256, input_version: String
    let stock_revision: String
    let anchor_ev: Double
    let scene_wb: [Double]?
    let settings: Settings
    let suggested, resolved: [String: Double]
    let evidence: Evidence
    let scan: [String: AnyJSON]?

    init(_ frame: Frame, edit: Edit, decision: Decision, anchor: Double? = nil, sceneWB: [Double]? = nil) {
        let stock = frame.stocks[edit.index]
        let activeScan = edit.activeScan
        platform = "ipad"
        schema = activeScan != nil ? ScanFinish.schemaV2 : "filmcomputer.photo.1"
        input_version = Catalog.shared.inputVersion
        source_sha256 = frame.id
        renderer_sha256 = edit.model(stock, sceneWB: sceneWB)
        stock_revision = edit.revision(stock, sceneWB: sceneWB)
        anchor_ev = anchor ?? edit.inputAnchor(frame) ?? frame.anchor
        scene_wb = sceneWB
        let axes = Control.allCases
        let manual = Dictionary(uniqueKeysWithValues: axes.map { ($0.id, edit.offset($0)) })
        settings = Settings(material: stock.paper ? "negative" : (stock.isBW ? "bw" : (stock.slide ? "reversal" : (stock.instant ? "instant" : stock.id))), assist: edit.assisted,
                            intent: edit.intent, crop: edit.crop, subject: edit.subject, geometry: edit.geometry?.canonical, manual: manual,
                            locks: axes.filter(edit.pins.contains).map(\.id), finish: edit.finish,
                            slide_stock: stock.slide ? stock.id : "ektachrome100",
                            slide_view: edit.lightbox ? "lightbox" : nil,
                            stock_variant: edit.stockVariant,
                            negative_stock: stock.paper && stock.id != "negative" ? stock.id : nil,
                            instant_stock: stock.instant && stock.id != "fp100c" ? stock.id : nil,
                            bw_stock: stock.isBW && stock.id != "acros100" ? stock.id : nil,
                            bw_filter: edit.activeBWFilter,
                            bw_grade: (stock.isBW && abs(edit.effectiveBWGrade - 2.0) > 1e-4) ? (edit.effectiveBWGrade * 100).rounded() / 100 : nil,
                            bw_tone: edit.activeBWTone,
                            bw_split_soft: edit.isBWSplitGrade ? ((edit.bwSplitSoft ?? 0.0) * 1000).rounded() / 1000 : nil,
                            bw_split_hard: edit.isBWSplitGrade ? ((edit.bwSplitHard ?? 0.0) * 1000).rounded() / 1000 : nil,
                            filter_81c: edit.filter, lens_filter: edit.lens_filter,
                            area_grain: edit.areaGrain, stock_grain: edit.stockGrain, wide_tiff: edit.wideTIFF ?? false,
                            one_light: edit.oneLight == true ? true : nil, auto_exposure: frame.raw && edit.autoExposure == true,
                            highlight_recovery: edit.useHighlightRecovery ? true : nil,
                            asymmetric_dir: edit.useAsymmetricDir ? true : nil,
                            two_pop_grain: edit.useTwoPopGrain ? true : nil,
                            bayer_chroma_clean: edit.useBayerChromaClean ? true : nil,
                            chemical_acutance: edit.useChemicalAcutance ? true : nil,
                            lens_glass: edit.activeLensGlass,
                            dev_process: edit.activeDevProcess,
                            scene_light: edit.activeSceneLight,
                            output_space: edit.activeOutputSpace,
                            enlarger_burn: edit.activeEnlargerBurn,
                            raw_exposure: frame.raw ? edit.rawExposure ?? .camera : nil,
                            raw_profile_version: frame.raw ? edit.rawProfileVersion ?? 1 : nil,
                            raw_chroma_clean: frame.raw && edit.rawChromaClean == true ? true : nil,
                            raw_noise_version: frame.raw && edit.rawNoiseMode > 1 ? edit.rawNoiseMode : nil,
                            raw_bradford: (frame.raw && edit.useRawBradford) ? true : nil,
                            lens_shading: (frame.raw && edit.lensShadingStrength > 1e-4) ? (edit.lensShadingStrength * 1000).rounded() / 1000 : nil,
                            paper: stock.overridePaper(edit.paper), virtual: edit.virtual)
        suggested = Dictionary(uniqueKeysWithValues: axes.map { ($0.id, decision.delta[$0.id] ?? 0) })
        resolved = Dictionary(uniqueKeysWithValues: axes.map { control in
            let value = !stock.hasPaper && control == .paper ? 0 : edit.offset(control)
            return (control.id, value + (decision.delta[control.id] ?? 0))
        })
        evidence = Evidence(decision: .init(reason: decision.reason, status: decision.status,
                                            subject_source: decision.source, gain: decision.gain, risk: decision.risk))
        if let activeScan {
            let block = activeScan.recipeBlock(output: edit.scanOutputID,
                                               implementation: Catalog.shared.scanImplementation)
            scan = block.mapValues(AnyJSON.from)
        } else {
            scan = nil
        }
    }

    func replay(on frame: Frame) throws -> Edit {
        guard frame.id == source_sha256 else { throw Failure("Open the original that belongs to this recipe.") }
        let s = settings, f = s.finish
        let automatic = frame.raw && s.auto_exposure != false
        // Before Camera Exposure, disabling Auto always meant linear RAW.
        let base = s.raw_exposure ?? .linear
        // Unversioned sidecars used a fixed camera gain, including on the X2D.
        let profileVersion = s.raw_profile_version ?? 1
        let camera = frame.raw && base == .camera
        if s.one_light == true && !frame.raw { throw Failure("One-light mode requires a RAW photograph.") }
        let id: String
        if s.material == "reversal" { id = s.slide_stock }
        else if s.material == "negative", let neg = s.negative_stock, neg != "portra400" { id = neg }
        else if s.material == "instant" { id = s.instant_stock ?? "fp100c" }
        else if s.material == "bw" { id = s.bw_stock ?? "acros100" }
        else { id = s.material }
        guard (schema == "filmcomputer.photo.1" || schema == ScanFinish.schemaV2),
              input_version == Catalog.shared.inputVersion,
              (1...RAWExposure.currentProfileVersion).contains(profileVersion),
              (1...RAWNoise.currentVersion).contains(s.raw_noise_version ?? 1),
              (-8...8).contains(anchor_ev), automatic || camera || anchor_ev == 0,
              let index = frame.stocks.firstIndex(where: { $0.id == id }),
              frame.stocks[index].paper == (s.material == "negative"),
              frame.stocks[index].slide == (s.material == "reversal"),
              frame.stocks[index].instant == (s.material == "instant"),
              frame.stocks[index].isBW == (s.material == "bw"),
              s.negative_stock == nil || s.negative_stock == "portra400" || frame.stocks.contains(where: { $0.paper && $0.id == s.negative_stock }),
              s.instant_stock == nil || frame.stocks.contains(where: { $0.instant && $0.id == s.instant_stock }),
              s.bw_stock == nil || frame.stocks.contains(where: { $0.isBW && $0.id == s.bw_stock }),
              s.virtual?.valid(for: frame.stocks[index]) != false
        else { throw Failure("The source meter or film revision differs from this recipe.") }
        if schema == "filmcomputer.photo.1" && scan != nil {
            throw Failure("Finish adjustments require filmcomputer.photo.2.")
        }
        let invalid = Failure("The settings in this recipe are inconsistent or out of range.")
        if let variant = s.stock_variant {
            guard let matched = frame.stocks[index].variants?.first(where: { $0.id == variant }),
                  s.virtual == nil, s.area_grain == true, s.stock_grain != true else { throw invalid }
            if matched.isHighlightRecovery && !frame.raw {
                throw Failure("15D highlight recovery requires a RAW photograph.")
            }
        }
        if let view = s.slide_view, !["lightbox", "lab_scan"].contains(view) { throw invalid }
        guard s.lens_filter != .warm, !s.filter_81c || s.lens_filter == nil else { throw invalid }
        guard (8...200).contains(f.gate_mm), [f.grain, f.diffusion, f.halation].allSatisfy({ (0...2).contains($0) }),
              s.locks.allSatisfy({ Control(rawValue: $0) != nil }) else { throw invalid }
        if let b = s.subject {
            guard b.count == 4, b[0] >= 0, b[1] >= 0, b[2] > 0, b[3] > 0,
                  b[0]+b[2] <= 1.0000001, b[1]+b[3] <= 1.0000001 else { throw invalid }
        }
        if let crop = s.crop, !Framing.valid(crop) { throw invalid }
        if let geom = s.geometry, !CropGeometry.valid(geom) { throw invalid }
        if let wb = scene_wb {
            guard wb.count == 3, wb.allSatisfy({ $0.isFinite && $0 >= 0.05 && $0 <= 10.0 }) else { throw invalid }
        }
        if let paper = s.paper, Catalog.shared.paperModels[paper] == nil {
            throw Failure("Unknown print paper.")
        }
        if let bg = s.bw_grade, !(0.0...5.0).contains(bg) { throw invalid }
        if let bs = s.bw_split_soft, !(-2.0...2.0).contains(bs) { throw invalid }
        if let bh = s.bw_split_hard, !(-2.0...2.0).contains(bh) { throw invalid }
        if let ls = s.lens_shading, !(0.0...1.0).contains(ls) { throw invalid }
        let hasSplit = frame.stocks[index].isBW && (s.bw_split_soft != nil || s.bw_split_hard != nil)
        if let burn = s.enlarger_burn, !EnlargerBurn.valid(burn) { throw invalid }
        var edit = Edit(crop: s.crop, geometry: s.geometry?.canonical, intent: s.intent, subject: s.subject, finish: f, filter: s.filter_81c, lens_filter: s.lens_filter,
                        areaGrain: s.area_grain ?? (s.stock_grain == true && s.virtual == nil),
                        wideTIFF: s.wide_tiff ?? false, oneLight: s.one_light == true ? true : nil,
                        autoExposure: automatic, rawExposure: base, rawProfileVersion: profileVersion,
                        rawChromaClean: frame.raw && s.raw_chroma_clean == true ? true : nil,
                        rawNoiseVersion: frame.raw && s.raw_chroma_clean == true ? s.raw_noise_version : nil,
                        rawBradford: frame.raw && s.raw_bradford == true ? true : false,
                        lensShading: (s.lens_shading ?? 0.0) > 1e-4 ? s.lens_shading : nil,
                        paper: frame.stocks[index].overridePaper(s.paper),
                        slideView: frame.stocks[index].slide ? s.slide_view : nil,
                        otherFamilyAssist: frame.raw && s.auto_exposure != nil ? false : nil,
                        stockGrain: s.stock_grain, stockVariant: s.stock_variant,
                        highlightRecovery: s.highlight_recovery == true,
                        asymmetricDir: s.asymmetric_dir == true,
                        twoPopGrain: s.two_pop_grain == true,
                        bayerChromaClean: s.bayer_chroma_clean == true,
                        chemicalAcutance: s.chemical_acutance == true ? true : nil,
                        lensGlass: s.lens_glass,
                        devProcess: s.dev_process,
                        sceneLight: s.scene_light,
                        outputSpace: s.output_space,
                        enlargerBurn: (frame.stocks[index].hasPaper && s.enlarger_burn?.isActive == true) ? s.enlarger_burn : nil,
                        bwFilter: frame.stocks[index].isBW ? s.bw_filter : nil,
                        bwGrade: (frame.stocks[index].isBW && s.bw_grade != nil && abs((s.bw_grade ?? 2.0) - 2.0) > 1e-4) ? s.bw_grade : nil,
                        bwTone: (frame.stocks[index].isBW && s.bw_tone != .neutralFB) ? s.bw_tone : nil,
                        bwSplitSoft: hasSplit ? (s.bw_split_soft ?? 0.0) : nil,
                        bwSplitHard: hasSplit ? (s.bw_split_hard ?? 0.0) : nil,
                        virtual: s.virtual,
                        index: index, assisted: s.assist)
        // The curve replaces gain entirely. Only a scalar profile or meter
        // reading can carry the small rounding difference between platforms.
        let tolerance = edit.cameraExposure(frame).curve == nil ? 1e-7 : 0
        if let expected = edit.inputAnchor(frame), abs(anchor_ev - expected) > tolerance {
            throw Failure("The source meter differs from this recipe.")
        }
        if automatic || camera { edit.replayAnchor = anchor_ev }
        guard edit.model(frame.stocks[index], sceneWB: scene_wb) == renderer_sha256,
              edit.revision(frame.stocks[index], sceneWB: scene_wb) == stock_revision else {
            throw Failure("The source meter or film revision differs from this recipe.")
        }
        edit.pins = Set(s.locks.compactMap(Control.init(rawValue:)))
        for (i, c) in Control.allCases.enumerated() {
            let manual = s.manual[c.id] ?? 0
            guard let delta = suggested[c.id], let total = resolved[c.id],
                  abs(manual) <= [6,4,2,2][i], abs(delta) <= [1.01,0.5,0.13,0.1][i],
                  delta == 0 || (s.assist && !edit.pins.contains(c) && frame.stocks[index].controls.contains(c)),
                  abs(total - ((frame.stocks[index].controls.contains(c) ? manual : 0) + delta)) < 1e-10
            else { throw invalid }
            edit.manual[c] = manual
        }
        let d = evidence.decision
        edit.frozen = Decision(delta: suggested, reason: d.reason, status: d.status, source: d.subject_source ?? "scene",
                               gain: d.gain ?? 0, risk: d.risk ?? 0)
        if schema == ScanFinish.schemaV2 {
            guard edit.supportsScan else {
                throw Failure("Finish adjustments are not supported for this material or viewing mode.")
            }
            guard let scanObj = scan else {
                throw Failure("Missing Finish adjustments in recipe.")
            }
            let block = scanObj.mapValues(\.foundationValue)
            guard Set(block.keys) == Set(["version", "output", "implementation_sha256", "tone", "color", "detail"]),
                  let tone = block["tone"] as? [String: Any],
                  let color = block["color"] as? [String: Any] else {
                throw Failure("The Finish adjustments in this recipe are invalid.")
            }
            func rawNum(_ dict: [String: Any], _ key: String) -> Double? {
                if let d = dict[key] as? Double, d.isFinite { return d }
                if let n = dict[key] as? NSNumber, !(dict[key] is Bool), n.doubleValue.isFinite { return n.doubleValue }
                return nil
            }
            guard let bClip = rawNum(tone, "black_clip"), let wClip = rawNum(tone, "white_clip"),
                  let blacks = rawNum(tone, "blacks"), let whites = rawNum(tone, "whites"),
                  let shEnd = rawNum(color, "shadow_end"), let hiStart = rawNum(color, "highlight_start"),
                  wClip >= bClip + 5.0 - 1e-9,
                  whites >= blacks + 5.0 - 1e-9,
                  hiStart >= shEnd + 0.05 - 1e-9 else {
                throw Failure("The Finish ranges in this recipe are inverted or out of bounds.")
            }
            guard let parsed = ScanFinish.parseRecipeBlock(block, expectedOutput: edit.scanOutputID,
                                                           expectedImplementation: Catalog.shared.scanImplementation) else {
                throw Failure("The Finish adjustments in this recipe are invalid or require a different version.")
            }
            edit.storeScan(parsed)
        }
        return edit
    }
}

enum Format: String, CaseIterable {
    case jpeg = "JPEG", png = "PNG", tiff = "TIFF"
    var type: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .tiff: .tiff
        }
    }
}

extension Darkroom {
    func readRecipe(_ url: URL, for frame: Frame) async throws -> Edit {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let recipe = try JSONDecoder().decode(Recipe.self, from: data)
        let edit = try recipe.replay(on: frame)
        if edit.autoExposure == true {
            var probe = edit
            probe.replayAnchor = nil
            let (meter, _) = try await workingMeta(frame, probe)
            guard abs(meter - recipe.anchor_ev) <= 1e-7 else {
                throw Failure("The source meter differs from this recipe.")
            }
        }
        return edit
    }

    func export(_ frame: Frame, _ edit: Edit, format: Format, sidecar: Bool,
                options: ExportOptions = ExportOptions()) async throws -> [URL] {
        guard try Raster.digest(frame.url) == frame.id else { throw Failure("The original changed since import.") }
        let decision = try await resolve(frame, edit)
        let stock = frame.stocks[edit.index]
        let ol = edit.oneLight == true
        // Read working metadata before decoding the full-resolution image so
        // the sidecar path cannot trigger a RAW decode while an 800+ MB print is alive.
        let meta: (Double, [Double]?)? = sidecar
            ? try await workingMeta(frame, edit)
            : nil
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let title = frame.name.replacingOccurrences(of: "/", with: "-")
            let film = edit.stockName.replacingOccurrences(of: "/", with: "-")
            let url = folder.appendingPathComponent("\(title) - \(film)")
                .appendingPathExtension(format.type.preferredFilenameExtension ?? format.rawValue.lowercased())
            do {
                var renderEdit = edit
                if format == .jpeg && renderEdit.outputSpace?.isHDR == true {
                    renderEdit.outputSpace = .displayP3
                }
                let rawImage = try await develop(frame, renderEdit, resolution: .native)
                let image = ExportMetadata.resizeCGImage(rawImage, maxEdge: options.clampedEdge)
                try autoreleasepool {
                    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil)
                    else { throw Failure("Could not create the export.") }
                    let destProps = ExportMetadata.destinationProperties(
                        from: frame.url,
                        outputWidth: image.width,
                        outputHeight: image.height,
                        isJPEG: format == .jpeg,
                        jpegQuality: options.clampedQuality,
                        preserveMetadata: options.preserveMetadata,
                        colorSpaceTag: edit.outputSpaceInt > 0 ? 65535 : 1
                    )
                    CGImageDestinationAddImage(dst, image, destProps as CFDictionary)
                    guard CGImageDestinationFinalize(dst) else { throw Failure("Could not save the print. Check available space.") }
                }
            }
            if !sidecar { return [url] }
            let (anchor, wb) = meta ?? (frame.anchor, nil)
            let sceneWB = (!ol && stock.usesLabTiming && frame.raw) ? wb : nil
            let recipe = Recipe(frame, edit: edit, decision: decision, anchor: anchor, sceneWB: sceneWB)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let json = url.appendingPathExtension("film.json")
            try encoder.encode(recipe).write(to: json, options: .atomic)
            return [url, json]
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}
