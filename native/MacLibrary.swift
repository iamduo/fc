import SwiftUI

let allStockVariants: [StockVariant] = {
    if let url = Bundle.main.url(forResource: "StockVariants", withExtension: "json"),
       let data = try? Data(contentsOf: url),
       let decoded = try? JSONDecoder().decode([StockVariant].self, from: data),
       !decoded.isEmpty {
        return decoded
    }
    return MacCatalog.allVariants
}()

func stockVariants(for stockID: String) -> [StockVariant] {
    allStockVariants.filter { ($0.stock ?? "ektachrome100") == stockID }
}

let e100Variants: [StockVariant] = stockVariants(for: "ektachrome100")

extension Edit {
    var stockID: String {
        if material == "reversal" { return slide_stock }
        if material == "negative", negativeStock != "portra400" { return negativeStock }
        if material == "instant" { return instantStock }
        if material == "bw" { return bwStock }
        return material
    }
    var activeVariant: StockVariant? {
        guard let stock_variant else { return nil }
        return stockVariants(for: stockID).first { $0.id == stock_variant }
    }
    var supportsHalation: Bool {
        stock_variant == nil || activeVariant?.isHighlightRecovery == true
    }
    var negativeFidelityState: Bool? {
        guard material == "negative", stock_variant == nil else { return nil }
        let a = asymmetric_dir == true, t = two_pop_grain == true
        let h = highlight_recovery == true, b = bayer_chroma_clean == true
        if a && t && h && b { return true }
        if !a && !t && !h && !b { return false }
        return nil
    }
    var versions: StockVersions {
        let list = stockVariants(for: stockID)
        return StockVersions(stock: stockID, area: area_grain, grain: stock_grain,
                             view: material == "reversal" ? effectiveSlideView : nil,
                             variant: stock_variant, variants: list.isEmpty ? nil : list,
                             negativeFidelity: negativeFidelityState)
    }
    var versionedName: String {
        guard virtual == nil, let badge = versions.badge else { return stockName }
        return stockName + " · " + badge
    }
    var canBeRollStock: Bool {
        virtual == nil && stock_variant == nil &&
            ((area_grain == true && stock_grain != true) || !versions.supportsStockGrain)
    }
    mutating func selectVersion(_ version: StockVersion) {
        let prevKey = scanStorageKey
        stock_variant = version.variant
        area_grain = version.areaGrain
        stock_grain = version.stockGrain ? true : nil
        if let fid = version.negativeFidelity {
            let v: Bool? = fid ? true : nil
            highlight_recovery = v
            asymmetric_dir = v
            two_pop_grain = v
            bayer_chroma_clean = v
        } else if version.variant != nil && material == "negative" {
            highlight_recovery = nil
            asymmetric_dir = nil
            two_pop_grain = nil
            bayer_chroma_clean = nil
        }
        if let view = version.slideView { slide_view = view }
        switchScanOutput(from: prevKey)
    }
    mutating func resetStockVersion() {
        stock_variant = nil
        stock_grain = nil
        area_grain = true
        let isNeg = material == "negative"
        highlight_recovery = isNeg ? true : nil
        asymmetric_dir = isNeg ? true : nil
        two_pop_grain = isNeg ? true : nil
        bayer_chroma_clean = isNeg ? true : nil
    }
    mutating func setStock(_ id: String) {
        let prevKey = scanStorageKey
        virtual = nil
        paper = nil
        if slideStocks.contains(where: { $0.0 == id }) {
            material = "reversal"
            slide_stock = id
        } else if id == "negative" || id == "portra400" {
            material = "negative"
            negative_stock = nil
        } else if negativeStocks.contains(where: { $0.0 == id }) {
            material = "negative"
            negative_stock = id
        } else if instantStocks.contains(where: { $0.0 == id }) || id == "instant" {
            material = "instant"
            instant_stock = (id == "fp100c" || id == "instant") ? nil : id
        } else if bwStocks.contains(where: { $0.0 == id }) || id == "bw" {
            material = "bw"
            bw_stock = (id == "acros100" || id == "bw") ? nil : id
        } else {
            material = id
        }
        resetStockVersion()
        switchScanOutput(from: prevKey)
    }
}

let underReviewSubgroups: [(UnderReviewCategory, [(String, String)])] = [
    (.colorNegative, [
        ("gold200", "Gold 200"),
        ("portra160", "Portra 160"),
        ("portra800", "Portra 800"),
        ("ultramax400", "Ultramax 400"),
        ("superia400", "Superia X-Tra 400"),
        ("fujic200", "Fujifilm C200"),
        ("natura1600", "Natura 1600"),
        ("reala100", "Superia Reala"),
        ("pro160s", "Pro 160S"),
        ("pro160c", "Pro 160C"),
        ("agfa_vista100", "Agfa Vista 100"),
        ("vericolor3", "Vericolor III"),
    ]),
    (.cinema, [
        ("vision3_50d", "Vision3 50D"),
        ("vision3_200t", "Vision3 200T"),
        ("vision3_500t", "Vision3 500T"),
        ("eterna500", "Eterna 500T"),
        ("eterna_vivid500", "Eterna Vivid 500"),
        ("exr_100t", "EXR 100T 5248"),
        ("eastman_5247", "Eastman 5247 II"),
    ]),
    (.reversal, [
        ("velvia50", "Velvia 50"),
        ("astia100f", "Astia 100F"),
        ("provia400x", "Provia 400X"),
        ("t64", "Fujichrome T64"),
        ("e100vs", "Ektachrome E100VS"),
        ("kodachrome25", "Kodachrome 25"),
        ("kodachrome200", "Kodachrome 200"),
    ]),
]

let stockGroups: [(String, [(String, String)])] = [
    ("Negative", [
        ("negative", "Portra 400"),
        ("cinestill800t", "CineStill 800T"),
        ("pro400h", "Pro 400H"),
        ("ektar100", "Ektar 100"),
        ("vision3_250d", "Vision3 250D"),
        ("aerocolor125", "Aerocolor 125"),
    ]),
    ("Reversal", slideStocks.filter { !underReviewStocks.contains($0.0) }),
    ("Instant", [
        ("fp100c", "FP-100C"),
    ]),
    ("Original", [
        ("original", "Original 01"),
    ]),
    ("B&W Sheet · Lab", bwStocks),
    ("Under Review", underReviewSubgroups.flatMap(\.1)),
    ("Baseline", [
        ("neutral", "Neutral"),
        ("natural", "Natural"),
    ]),
]

let selectableStocks: [(String, String)] = stockGroups.flatMap(\.1)

struct MacFrame: Codable, Identifiable, Equatable {
    let url: URL
    var id: String { url.path }
    var edit: Edit
    var individual = false
    var decision: Data?
    init(url: URL) {
        self.url = url
        edit = Edit(for: url)
    }
    // Only migrate the library. Loaded recipes supply their original starting
    // exposure, even when they predate the Camera Exposure option.
    mutating func migrateRAWExposure() -> Bool {
        guard Edit.isRaw(url) else { return false }
        let implicit = edit.raw_exposure == nil
        if implicit { migrateImplicitExposure() }
        guard edit.raw_profile_version == nil else { return implicit }
        // A locked exposure or replay belongs to the profile it was made with.
        // Persist that choice so zeroing the slider later cannot change profiles.
        let followsDefault = edit.rawExposure == .camera && !edit.autoExposure &&
            edit.manual["film_ev", default: 0] == 0 && !edit.locks.contains("film_ev") && decision == nil
        edit.raw_profile_version = followsDefault ? RAWExposure.currentProfileVersion : 1
        return true
    }
    private mutating func migrateImplicitExposure() {
        edit.raw_exposure = .camera
        decision = nil
        if edit.auto_exposure == nil {
            edit.auto_exposure = false
            // Before the Auto switch, Lab Tech defaulted on for negatives and
            // off for slides. Preserve explicit slide choices and Lab controls.
            if edit.intent == "auto", edit.subject == nil, edit.locks.isEmpty {
                if edit.material == "reversal" {
                    if edit.inactiveAssist == nil { edit.inactiveAssist = false }
                } else {
                    edit.assist = false
                }
            }
        }
    }
    var frozen: Object? {
        guard let decision else { return nil }
        return try? JSONSerialization.jsonObject(with: decision) as? Object
    }
    func follows(_ roll: FilmRoll) -> Bool {
        !individual && edit.canBeRollStock && edit.stockID == roll.stockID
    }
}

struct MacLibrary: Codable {
    static let location = URL.applicationSupportDirectory.appending(path: "Film Computer/Photographs.json")
    var index = LibraryIndex()
    var frames: [String: MacFrame] = [:]
    var order: [String] = []
    var protection: BatchProtectionPolicy? = nil

    func owner(_ id: String) -> FilmRoll? {
        index.rolls.first { $0.frames.contains(id) }
    }
    mutating func add(_ urls: [URL], framing: [String: [Int]]) -> [String] {
        var added: [String] = []
        for url in urls where url.isFileURL {
            var frame = MacFrame(url: url.standardizedFileURL)
            guard frames[frame.id] == nil else { continue }
            if let metadata = framing[frame.id] { frame.edit.crop = Framing.cameraCrop(metadata) }
            frames[frame.id] = frame
            added.append(frame.id)
        }
        order.insert(contentsOf: added, at: 0)
        return added
    }

    mutating func move(_ ids: [String], to destination: String?) {
        let moving = Set(ids)
        for i in index.rolls.indices where index.rolls[i].id != destination {
            index.rolls[i].frames.removeAll { moving.contains($0) }
        }
        if let i = index.rolls.firstIndex(where: { $0.id == destination }) {
            for id in ids where frames[id] != nil && !index.rolls[i].frames.contains(id) {
                index.rolls[i].frames.append(id)
                if frames[id]?.edit.stockID != index.rolls[i].stockID { frames[id]?.individual = true }
            }
        }
        index.reconcile(Set(frames.keys))
    }
}

extension Studio {
    var currentRoll: FilmRoll? { currentID.flatMap(library.owner) }
    var sheet: FilmRoll? { library.index.rolls.first { $0.id == sheetID } }
    var currentID: String? {
        guard let id = source?.path, library.frames[id] != nil else { return nil }
        return id
    }
    func persist() {
        guard let libraryURL, !readOnly else { return }
        do {
            try FileManager.default.createDirectory(at: libraryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(library).write(to: libraryURL, options: .atomic)
        } catch { libraryIssue = "Could not save photographs. " + error.localizedDescription }
    }
    func intake(_ urls: [URL]) {
        guard !importing, !exporting, !inStockLab, let first = urls.first else { return }
        let paths = Set(urls.filter { $0.isFileURL }.map { $0.standardizedFileURL.path })
            .subtracting(library.frames.keys)
        guard !paths.isEmpty else {
            pendingRollName = nil
            pendingRollStock = nil
            develop(first.standardizedFileURL.path)
            return
        }
        importing = true
        Task {
            defer { importing = false }
            do {
                let framing = try await importFraming(Array(paths))
                finishIntake(urls, framing: framing)
            } catch {
                pendingRollName = nil
                pendingRollStock = nil
                libraryIssue = error.localizedDescription
            }
        }
    }
    private func finishIntake(_ urls: [URL], framing: [String: [Int]]) {
        let added = library.add(urls, framing: framing)
        let plannedName = pendingRollName
        let plannedStock = pendingRollStock
        pendingRollName = nil
        pendingRollStock = nil
        if let plannedName, !added.isEmpty {
            createRoll(added, name: plannedName, stockID: plannedStock, fresh: true)
            return
        }
        if browsing, let roll = sheet, !added.isEmpty {
            for id in added { library.frames[id]?.edit.setStock(roll.stockID) }
            move(added, to: roll.id)
        } else if added.count > 1 {
            createRoll(added)
            return
        }
        persist()
        if let id = added.first { develop(id) }
    }
    func createRoll(_ ids: [String], name: String? = nil, stockID: String? = nil, fresh: Bool = false) {
        guard let first = ids.first, let frame = library.frames[first] else { return }
        let chosen = stockID.flatMap { id in selectableStocks.contains { $0.0 == id } ? id : nil } ?? frame.edit.stockID
        let clean = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let roll = FilmRoll(id: UUID().uuidString, name: clean.isEmpty ? library.index.nextRollName : clean,
                            created: Date(), stockID: chosen)
        library.index.rolls.insert(roll, at: 0)
        if fresh {
            for id in ids { library.frames[id]?.edit.setStock(chosen) }
        }
        move(ids, to: roll.id)
        browse(roll.id)
    }
    func renameRoll(_ roll: FilmRoll, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = library.index.rolls.firstIndex(where: { $0.id == roll.id }) else { return }
        library.index.rolls[i].name = clean
        persist()
    }
    func move(_ ids: [String], to destination: String?) {
        library.move(ids, to: destination)
        if sheet == nil { sheetID = nil }
        persist()
    }
    func pickFrames(_ ids: [String]) {
        if Set(ids).isSubset(of: library.index.picks) { library.index.picks.subtract(ids) }
        else { library.index.picks.formUnion(ids) }
        persist()
    }
    func setDefault(_ stock: String, roll: FilmRoll, applyToAll: Bool = false) {
        guard let i = library.index.rolls.firstIndex(where: { $0.id == roll.id }) else { return }
        let targets = applyToAll ? library.index.rolls[i].frames : library.index.rolls[i].frames.filter { library.frames[$0]?.follows(library.index.rolls[i]) == true }
        library.index.rolls[i].stockID = stock
        setFilm(stock, ids: targets, individual: false)
    }
    func relink(_ ids: [String], to roll: FilmRoll) {
        guard let current = library.index.rolls.first(where: { $0.id == roll.id }) else { return }
        let diverged = ids.filter { current.frames.contains($0) && library.frames[$0]?.follows(current) == false }
        guard !diverged.isEmpty else { return }
        setFilm(current.stockID, ids: diverged, individual: false)
    }
    func makeRollDefault(_ stock: String, for roll: FilmRoll, including id: String? = nil) {
        guard let current = library.index.rolls.first(where: { $0.id == roll.id }) else { return }
        setDefault(stock, roll: current)
        if let id, current.frames.contains(id) {
            setFilm(stock, ids: [id], individual: false)
        }
    }
    func browse(_ roll: String? = nil) {
        guard !exporting else { return }
        let wasEditing = !browsing
        groupDrag(false)
        sheetID = roll
        browsing = true
        tray = false
        if wasEditing { trimMemory() }
    }
    func develop(_ id: String) {
        guard let frame = library.frames[id], !exporting else { return }
        if let i = library.index.rolls.firstIndex(where: { $0.frames.contains(id) }) {
            library.index.rolls[i].remember(id)
            persist()
        }
        load(frame.url)
    }
    func advance(_ step: Int) {
        guard let roll = currentRoll, let id = currentID, let i = roll.frames.firstIndex(of: id),
              roll.frames.indices.contains(i + step) else { return }
        develop(roll.frames[i + step])
    }
}
