import SwiftUI
import CryptoKit

typealias LabImage = UIImage
typealias Object = [String: Any]
typealias ViewState<Value> = SwiftUI.State<Value>
let hairline = FilmIdentity.rule
let accent = FilmIdentity.signal, silver = FilmIdentity.silver, graphite = FilmIdentity.surround

extension Image {
    init(nsImage: UIImage) { self.init(uiImage: nsImage) }
}

extension VirtualStock {
    var controls: [Double] {
        let fields = ["peak","width","shift","contrast","maximum","dye","spread","strength"]
        var result: [Double] = []
        for channel in ["r","g","b"] {
            for key in fields { result.append(changes[channel + "." + key, default: 0]) }
        }
        return result + [changes["interaction", default: 0]]
    }

    func valid(for stock: Stock) -> Bool {
        guard let axes = stock.axes, parent == stock.parent, renderer == stock.model,
              revision == stock.revision, transform == Catalog.shared.transform || Catalog.shared.compatible.contains(transform) else { return false }
        return changes.allSatisfy { key, value in
            guard let axis = axes[key] else { return false }
            return (axis.lo...axis.hi).contains(value)
        }
    }
}

extension Edit {
    var parentStock: Stock { Catalog.shared.stocks[index] }
    var stockName: String { virtual?.name ?? parentStock.name }
    var material: String { parentStock.paper ? "negative" : (parentStock.isBW ? "bw" : (parentStock.instant ? "instant" : parentStock.parent)) }
    var stockLabCaption: String { parentStock.slide ? slideViewName : parentStock.stockLabCaption(paper) }
    var assist: Bool { assisted }
    private var useStockGrain: Bool { stockGrain == true && virtual == nil }
    func areaScale(_ stock: Stock) -> Double {
        if useStockGrain { return stock.grainScale ?? 0 }
        return areaGrain == true && stock.areaModel != nil ? 1 : 0
    }
    func model(_ stock: Stock, sceneWB: [Double]? = nil) -> String {
        var digest = baseModel(stock)
        let extraFilter: LensFilter? = stock.isDigital ? nil : (stock.slide ? lens_filter : lens)
        if let extraFilter {
            digest = SHA256.hash(data: Data((digest + Catalog.shared.lensModel + extraFilter.rawValue).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        if oneLight == true && stock.hasOneLightEnlarger {
            digest = SHA256.hash(data: Data((digest + Catalog.shared.balanceModel + "one_light").utf8))
                .map { String(format: "%02x", $0) }.joined()
        } else if oneLight != true && stock.usesLabTiming, let wb = sceneWB, wb.count == 3 {
            let tag = String(format: "timed:%.6f,%.6f,%.6f", wb[0], wb[1], wb[2])
            digest = SHA256.hash(data: Data((digest + Catalog.shared.balanceModel + tag).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        if let activePaper = stock.overridePaper(paper), let pm = Catalog.shared.paperModels[activePaper] {
            digest = SHA256.hash(data: Data((digest + pm + activePaper).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        if lightbox {
            digest = SHA256.hash(data: Data((digest + Catalog.shared.slideViewModel + "lightbox").utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        if !stock.isDigital {
            let optTag = Catalog.shared.opticalLabModel ?? ""
            if chemicalAcutance == true { digest = padSha256(digest + optTag + "chemical-acutance-v1") }
            if let g = lensGlass { digest = padSha256(digest + optTag + "lens-glass-\(g.rawValue)-v1") }
            if let d = devProcess { digest = padSha256(digest + optTag + "dev-process-\(d.rawValue)-v1") }
            if let l = sceneLight { digest = padSha256(digest + optTag + "scene-light-\(l.rawValue)-v1") }
            if let cs = outputSpace {
                let dispTag = Catalog.shared.displayOutputModel ?? ""
                digest = padSha256(digest + dispTag + "output-space-\(cs.rawValue)-v1")
            }
            if activeEnlargerBurn != nil {
                let burnTag = Catalog.shared.enlargerBurnModel ?? ""
                digest = padSha256(digest + burnTag + "enlarger-burn-v1")
            }
            if stock.isBW {
                let bwTag = Catalog.shared.bwModel ?? ""
                if let bf = bwFilter { digest = padSha256(digest + bwTag + "bw-filter-\(bf.rawValue)-v1") }
                if isBWSplitGrade {
                    digest = padSha256(digest + bwTag + String(format: "bw-split-%.3f-%.3f-v1", bwSplitSoft ?? 0.0, bwSplitHard ?? 0.0))
                } else if let bg = bwGrade, abs(bg - 2.0) > 1e-6 {
                    digest = padSha256(digest + bwTag + String(format: "bw-grade-%.2f-v1", bg))
                }
                if let bt = bwTone, bt != .neutralFB {
                    digest = padSha256(digest + bwTag + "bw-tone-\(bt.rawValue)-v1")
                }
            }
        } else if stock.id == "natural", let cs = outputSpace {
            let dispTag = Catalog.shared.displayOutputModel ?? ""
            digest = padSha256(digest + dispTag + "output-space-\(cs.rawValue)-v1")
        }
        return digest
    }
    private func padSha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func applyFidelityHash(_ base: String, stock: Stock) -> String {
        guard stock.supportsNegativeFidelity, stockVariant == nil, areaGrain == true, !useStockGrain else { return base }
        let cat = Catalog.shared
        var out = base
        let nf = cat.fidelityModel ?? ""
        let ad = asymmetricDir == true
        let tp = twoPopGrain == true
        let hr = highlightRecovery == true && (stock.id == "cinestill800t" || asymmetricDir != nil || twoPopGrain != nil || bayerChromaClean != nil)
        let bc = bayerChromaClean == true
        if ad { out = padSha256(out + nf + "asym-dir-v1") }
        if tp { out = padSha256(out + nf + "two-pop-grain-v1") }
        if hr { out = padSha256(out + (cat.partialHighlightModel ?? "") + "partial-highlight-v2") }
        if bc { out = padSha256(out + (cat.bayerChromaCleanModel ?? "") + "bayer-chroma-clean-v1") }
        return out
    }
    private func baseModel(_ stock: Stock) -> String {
        if let variant { return variant.model }
        if let virtual {
            guard areaGrain == true, let area = stock.areaModel else { return virtual.fingerprint }
            let grainID = applyFidelityHash(area, stock: stock)
            return padSha256(virtual.fingerprint + grainID)
        }
        let base: String
        if useStockGrain { base = stock.grainModel ?? stock.model }
        else if areaGrain == true { base = stock.areaModel ?? stock.model }
        else { base = stock.model }
        return applyFidelityHash(base, stock: stock)
    }
    func revision(_ stock: Stock, sceneWB: [Double]? = nil) -> String {
        if let variant { return variant.id }
        if let virtual { return virtual.revision + "-virtual-" + model(stock, sceneWB: sceneWB).prefix(12) }
        if lightbox, let view = stock.lightbox { return view.revision }
        let eligible = stock.supportsNegativeFidelity && stockVariant == nil && areaGrain == true && !useStockGrain
        if eligible {
            let ad = asymmetricDir == true
            let tp = twoPopGrain == true
            let hr = highlightRecovery == true && (stock.id == "cinestill800t" || asymmetricDir != nil || twoPopGrain != nil || bayerChromaClean != nil)
            let bc = bayerChromaClean == true
            if ad && tp && hr && bc, let fr = stock.fidelityRevision { return fr }
            if ad || tp || hr || bc { return "\(stock.parent)-unregistered-\(baseModel(stock).prefix(12))" }
        }
        if useStockGrain { return stock.grainRevision ?? stock.revision }
        return areaGrain == true ? stock.areaRevision ?? stock.revision : stock.revision
    }
}

@MainActor final class LabHost: ObservableObject {
    let session: Session
    @Published var inStockLab = true
    @Published var scalePoint: CGPoint?
    var edit: Edit { session.edit }
    var name: String { session.frame.name }
    var myStocks: [VirtualStock] { VirtualStock.library(.standard) }
    init(_ session: Session) {
        self.session = session
        scalePoint = session.point
    }

    func placeScale(_ point: CGPoint) {
        scalePoint = CGPoint(x: min(1,max(0,point.x)), y: min(1,max(0,point.y)))
        session.point = scalePoint!
    }

    func stockLabFrames(_ job: LabRequest, previous: LabProof?) async throws -> LabProof {
        guard edit.stockVariant == nil else { throw Failure("Choose a released version to use Stock Lab.") }
        let stock = session.stock
        guard let axes = stock.axes, let a = axes[job.key] else { throw Failure("Choose a film first.") }
        let x = job.changes[job.key, default: 0]
        let gap = min(a.gap, floor((a.hi - a.lo)/(5*a.step) + 1e-8) * a.step)
        let center = max(4 - Int((a.hi-x)/gap + 1e-8), min(2, Int((x-a.lo)/gap + 1e-8)))
        let frame = session.frame
        var base = edit
        if stock.slide, let view = job.slideView { base.slideView = view }
        base.frozen = try await Darkroom.shared.resolve(frame, base)
        var original: LabImage
        var baseline: StockProfile
        if let previous {
            original = previous.source
            baseline = previous.data.baseline
        } else {
            let pair = try await Darkroom.shared.labFrame(frame, base)
            original = UIImage(cgImage: pair.0)
            baseline = pair.1
        }
        var images: [LabImage] = [], profiles: [StockProfile] = [], values: [Double] = []
        var selected = base
        for i in 0..<5 {
            try Task.checkCancellation()
            var candidate = base
            let value = i == center ? x : a.limit(x + Double(i - center)*gap)
            var changes = job.changes
            changes[job.key] = value == 0 ? nil : value
            candidate.virtual = VirtualStock(name: "Draft", parent: stock.parent,
                revision: stock.revision, renderer: stock.model, transform: Catalog.shared.transform, changes: changes)
            if i == center { selected = candidate }
            let pair = try await Darkroom.shared.labFrame(frame, candidate)
            images.append(UIImage(cgImage: pair.0))
            profiles.append(pair.1)
            values.append(value)
        }
        let data = LabProof.DataSet(axes: axes, profiles: profiles, baseline: baseline, values: values)
        return try LabProof(job: job, data: data, source: original, frames: images, edit: selected)
    }

    func applySlideView(_ view: String) {
        session.update { $0.slideView = view }
        inStockLab = false
    }

    func applyVariation(_ frozen: Object, name: String, save: Bool) throws {
        guard var revised = frozen["edit"] as? Edit, var stock = revised.virtual else { throw Failure("Missing draft.") }
        stock.name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !stock.name.isEmpty, stock.name.unicodeScalars.count <= 48,
              !stock.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw Failure("Enter a stock name of up to 48 characters.") }
        if save {
            guard !myStocks.contains(where: { $0.name.localizedCaseInsensitiveCompare(stock.name) == .orderedSame })
            else { throw Failure("Choose another name to keep the existing stock.") }
            UserDefaults.standard.set(try JSONEncoder().encode(myStocks + [stock]), forKey: VirtualStock.libraryKey)
        }
        revised.virtual = stock
        revised.stockVariant = nil
        session.update(replay: true) { $0 = revised }
        inStockLab = false
    }
}

struct PadStockLab: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    @StateObject private var host: LabHost
    init(session: Session) { _host = StateObject(wrappedValue: LabHost(session)) }

    var body: some View {
        StockLab(m: host, titleInset: 20)
            .environment(\.opticalLightTable, lightTable)
            .statusBarHidden()
            .onChange(of: host.inStockLab) { if !host.inStockLab { dismiss() } }
    }
}

struct DeckLayout {
    let width, height: CGFloat
    var stacked: Bool { width < 920 }
    var font: CGFloat { width < 1000 ? 13 : 15 }
    var gap: CGFloat { width < 650 ? 12 : (width < 1000 ? 16 : 20) }
    var strip: CGFloat { min(84, max(52, middle / 8.5)) }
    var deck: CGFloat { stacked ? strip + 158 : max(172, strip + 106) }
    var stock: CGFloat { min(225, width * 0.19) }
    var lab: CGFloat { min(260, width * 0.24) }
    var middle: CGFloat { stacked ? max(160, width - 2 * gap) : max(160, width - stock - lab - 2 * gap - 2) }
    var aspect: CGFloat { (middle - 8) / max(1, 5 * strip) }
}

struct LinkedCrop: View {
    let image: UIImage
    let point: CGPoint
    var body: some View {
        GeometryReader { geo in
            let aspect = geo.size.width / max(1,geo.size.height)
            let crop = Viewport(size: geo.size, aspect: image.size.width/image.size.height).crop(point: point, tileAspect: aspect)
            let w = geo.size.width/crop.width, h = geo.size.height/crop.height
            Image(uiImage: image).resizable().frame(width: w,height: h).offset(x: -w*crop.minX,y: -h*crop.minY)
        }.clipped().contentShape(Rectangle())
    }
}

struct LinkedTarget: View {
    let point: CGPoint
    let image: CGSize
    let aspect: CGFloat
    var body: some View {
        Brackets(crop: Viewport(size: image, aspect: image.width/image.height).crop(point: point, tileAspect: aspect))
    }
}
