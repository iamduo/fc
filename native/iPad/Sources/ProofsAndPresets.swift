import SwiftUI
import UniformTypeIdentifiers

// Compatibility bridge so shared ../ScanPresets.swift compiles cleanly whether
// ScanModel.swift exposes `scanVersion` alone or also defines `currentVersion`.
protocol ScanFinishVersionCompat {}
extension ScanFinishVersionCompat {
    static var currentVersion: Int { ScanFinish.scanVersion }
}
extension ScanFinish: ScanFinishVersionCompat {}

enum ScanOutputLabels {
    static func title(for outputID: String) -> String {
        switch outputID {
        case "lab_scan": return "Lab Scan"
        case "lightbox": return "Lightbox"
        case "endura": return "Endura"
        case "crystal_archive": return "Crystal Archive"
        case "kodak_2383": return "Kodak 2383"
        case "lab_scan_m": return "Lab Scan M"
        case "drum_scan": return "4×5 Drum Scan"
        case "bw": return "Baryta Fiber"
        case "instant": return "Instant print"
        default: return outputID.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

enum ProofCoding {
    static func encodeEdit(_ edit: Edit) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(edit)
    }

    static func decodeEdit(_ data: Data) throws -> Edit {
        try JSONDecoder().decode(Edit.self, from: data)
    }

    static func encodeDecision(_ decision: Decision) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(decision)
    }

    static func decodeDecision(_ data: Data) throws -> Decision {
        try JSONDecoder().decode(Decision.self, from: data)
    }
}

// MARK: - Persistent Proof & History Store

@Observable final class ProofStore {
    static var defaultURL: URL {
        Session.testing
            ? Frame.root.appendingPathComponent("proof-history-v1.json")
            : ProofHistoryStore.defaultURL(appFolder: "FilmComputer")
    }

    static let shared = ProofStore()

    let fileURL: URL
    private(set) var store: ProofHistoryStore
    var issue: String?

    init(fileURL: URL = ProofStore.defaultURL) {
        self.fileURL = fileURL
        self.store = ProofHistoryStore.load(from: fileURL)
    }

    func reload() {
        store = ProofHistoryStore.load(from: fileURL)
    }

    func persist() {
        do {
            try store.save(to: fileURL)
        } catch {
            issue = "Could not save proof history. " + error.localizedDescription
        }
    }

    func record(for frameID: String) -> FrameHistoryRecord {
        store.record(for: frameID)
    }

    func appendHistory(frameID: String, entry: FrameHistoryEntry, persistNow: Bool = true, forceCoalesce: Bool = false) {
        if forceCoalesce,
           let key = entry.coalesceKey, !key.isEmpty,
           var rec = store.frames[frameID],
           let first = rec.entries.first,
           first.coalesceKey == key {
            if first.editData != entry.editData || first.decisionData != entry.decisionData {
                rec.entries[0] = entry
                store.frames[frameID] = rec
            }
        } else {
            store.appendHistory(frameID: frameID, entry: entry)
        }
        if persistNow { persist() }
    }

    @discardableResult
    func saveProof(frameID: String, proof: NamedProof) -> NamedProof {
        let saved = store.saveProof(frameID: frameID, proof: proof)
        persist()
        return saved
    }

    func renameProof(frameID: String, id: String, to newName: String) {
        store.renameProof(frameID: frameID, id: id, to: newName)
        persist()
    }

    @discardableResult
    func duplicateProof(frameID: String, id: String) -> NamedProof? {
        let dup = store.duplicateProof(frameID: frameID, id: id)
        persist()
        return dup
    }

    func deleteProof(frameID: String, id: String) {
        store.deleteProof(frameID: frameID, id: id)
        persist()
    }

    func removeFrame(frameID: String) {
        store.removeFrame(frameID: frameID)
        persist()
    }

    static var knownStockIDs: Set<String> {
        Set(Catalog.shared.stocks.map(\.id))
    }

    static var availableVariantIDs: Set<String> {
        var ids = Set<String>()
        for stock in Catalog.shared.stocks {
            for variant in stock.variants ?? [] {
                let file = Catalog.folder.appendingPathComponent(variant.id + ".fcv")
                if FileManager.default.fileExists(atPath: file.path) {
                    ids.insert(variant.id)
                }
            }
        }
        return ids
    }

    func availability(
        for proof: NamedProof,
        frame: Frame?,
        originalExistsOverride: Bool? = nil,
        knownStockIDsOverride: Set<String>? = nil,
        availableVariantsOverride: Set<String>? = nil
    ) -> ProofAvailability {
        let originalExists = originalExistsOverride
            ?? (frame.map { FileManager.default.fileExists(atPath: $0.url.path) } ?? false)
        let knownStocks = knownStockIDsOverride ?? Self.knownStockIDs
        let availableVariants = availableVariantsOverride ?? Self.availableVariantIDs

        let base = proof.availability(
            originalExists: originalExists,
            knownStockIDs: knownStocks,
            availableVariants: availableVariants
        )
        guard base.isAvailable else { return base }

        return validateDecodedEdit(
            editData: proof.editData,
            expectedStockID: proof.stockID,
            expectedVirtualFingerprint: proof.virtualFingerprint,
            knownStocks: knownStocks
        )
    }

    func availability(
        for entry: FrameHistoryEntry,
        frame: Frame?,
        originalExistsOverride: Bool? = nil,
        knownStockIDsOverride: Set<String>? = nil,
        availableVariantsOverride: Set<String>? = nil
    ) -> ProofAvailability {
        let originalExists = originalExistsOverride
            ?? (frame.map { FileManager.default.fileExists(atPath: $0.url.path) } ?? false)
        let knownStocks = knownStockIDsOverride ?? Self.knownStockIDs
        let availableVariants = availableVariantsOverride ?? Self.availableVariantIDs

        let base = entry.availability(
            originalExists: originalExists,
            knownStockIDs: knownStocks,
            availableVariants: availableVariants
        )
        guard base.isAvailable else { return base }

        return validateDecodedEdit(
            editData: entry.editData,
            expectedStockID: entry.stockID,
            expectedVirtualFingerprint: entry.virtualFingerprint,
            knownStocks: knownStocks
        )
    }

    private func validateDecodedEdit(
        editData: Data,
        expectedStockID: String,
        expectedVirtualFingerprint: String?,
        knownStocks: Set<String>
    ) -> ProofAvailability {
        guard let decoded = try? ProofCoding.decodeEdit(editData) else {
            return .unavailable(reason: "Saved edit snapshot could not be decoded.")
        }
        guard Catalog.shared.stocks.indices.contains(decoded.index) else {
            return .unavailable(reason: "Film stock ‘\(expectedStockID)’ is unavailable in this installation.")
        }
        let parentStock = Catalog.shared.stocks[decoded.index]
        if !knownStocks.contains(parentStock.id) {
            return .unavailable(reason: "Film stock ‘\(parentStock.name)’ (\(parentStock.id)) is unavailable in this installation.")
        }
        if let paper = decoded.paper, Catalog.shared.paperModels[paper] == nil {
            return .unavailable(reason: "Output ‘\(paper)’ is unavailable in this installation.")
        }
        if let virtual = decoded.virtual {
            if !virtual.valid(for: parentStock) {
                return .unavailable(reason: "Virtual stock ‘\(virtual.name)’ is incompatible or unavailable in this installation.")
            }
        } else if expectedVirtualFingerprint != nil {
            return .unavailable(reason: "Required virtual stock data is missing from this proof.")
        }
        return .available
    }

    func resolvePinned(
        _ ref: PinnedProofRef,
        fallbackFrame: Frame? = nil,
        framesByID: [String: Frame] = [:]
    ) throws -> (frame: Frame, edit: Edit) {
        let resolvedFrame: Frame
        if let fallback = fallbackFrame, fallback.id == ref.frameID {
            resolvedFrame = fallback
        } else if let direct = framesByID[ref.frameID] {
            resolvedFrame = direct
        } else if let local = Frame.localFrame(ref.frameID) {
            resolvedFrame = local
        } else if let sample = Catalog.shared.examples.first(where: { $0.id == ref.frameID }) {
            resolvedFrame = sample
        } else {
            throw Failure("Pinned original photograph is unavailable.")
        }

        guard FileManager.default.fileExists(atPath: resolvedFrame.url.path) else {
            throw Failure("Original photograph ‘\(resolvedFrame.name)’ is missing or unreachable.")
        }

        var decoded = try ProofCoding.decodeEdit(ref.editData)
        guard Catalog.shared.stocks.indices.contains(decoded.index) else {
            throw Failure("Pinned film stock is unavailable in this installation.")
        }
        let parentStock = Catalog.shared.stocks[decoded.index]
        if let variant = decoded.stockVariant, !Self.availableVariantIDs.contains(variant) {
            throw Failure("Required stock variant pack ‘\(variant)’ is unavailable.")
        }
        if let virtual = decoded.virtual, !virtual.valid(for: parentStock) {
            throw Failure("Virtual stock ‘\(virtual.name)’ is unavailable in this installation.")
        }
        if let dData = ref.decisionData, let frozen = try? ProofCoding.decodeDecision(dData) {
            if decoded.assisted {
                decoded.frozen = frozen
            }
        }
        return (resolvedFrame, decoded)
    }

    func renderPinned(
        _ ref: PinnedProofRef,
        using darkroom: Darkroom = .shared,
        fallbackFrame: Frame? = nil,
        framesByID: [String: Frame] = [:],
        resolution: Resolution = .proof
    ) async throws -> CGImage {
        let (frame, edit) = try resolvePinned(ref, fallbackFrame: fallbackFrame, framesByID: framesByID)
        return try await darkroom.develop(frame, edit, resolution: resolution)
    }
}

// MARK: - Persistent Finish Preset Store

@Observable final class PresetStore {
    static var defaultURL: URL {
        Session.testing
            ? Frame.root.appendingPathComponent("scan-presets-v1.json")
            : ScanPresetLibrary.defaultURL(appFolder: "FilmComputer")
    }

    static let shared = PresetStore()

    let fileURL: URL
    private(set) var library: ScanPresetLibrary
    var issue: String?

    init(fileURL: URL = PresetStore.defaultURL) {
        self.fileURL = fileURL
        self.library = ScanPresetLibrary.load(from: fileURL)
    }

    var presets: [FinishPreset] { library.presets }
    var groups: [String] { library.groups }
    var personalDefaultID: String? { library.personalDefaultID }
    var personalDefault: FinishPreset? { library.personalDefault }

    func reload() {
        library = ScanPresetLibrary.load(from: fileURL)
    }

    func persist() {
        do {
            try library.save(to: fileURL)
        } catch {
            issue = "Could not save finish presets. " + error.localizedDescription
        }
    }

    @discardableResult
    func createPreset(
        name: String,
        group: String = "General",
        from finish: ScanFinish,
        groups: Set<ScanFieldGroup>,
        extraFields: Set<String> = [],
        compatibleOutputs: [String] = ScanFieldGroup.validOutputs,
        preferredOutput: String? = nil
    ) throws -> (preset: FinishPreset, renamed: Bool) {
        let preset = try FinishPreset.create(
            name: name, group: group, from: finish,
            groups: groups, extraFields: extraFields,
            compatibleOutputs: compatibleOutputs, preferredOutput: preferredOutput
        )
        let added = library.add(preset, renameOnConflict: true)
        persist()
        return added
    }

    @discardableResult
    func createPreset(
        name: String,
        group: String = "General",
        from finish: ScanFinish,
        fields: [String],
        compatibleOutputs: [String] = ScanFieldGroup.validOutputs,
        preferredOutput: String? = nil
    ) throws -> (preset: FinishPreset, renamed: Bool) {
        let preset = try FinishPreset.create(
            name: name, group: group, from: finish,
            fields: fields,
            compatibleOutputs: compatibleOutputs, preferredOutput: preferredOutput
        )
        let added = library.add(preset, renameOnConflict: true)
        persist()
        return added
    }

    func updatePreset(_ preset: FinishPreset, from finish: ScanFinish) {
        let updated = preset.updated(from: finish)
        library.update(updated)
        persist()
    }

    @discardableResult
    func saveAsPreset(
        name: String,
        group: String,
        basedOn preset: FinishPreset,
        from finish: ScanFinish
    ) throws -> (preset: FinishPreset, renamed: Bool) {
        let created = try FinishPreset.create(
            name: name, group: group, from: finish,
            fields: preset.fields,
            compatibleOutputs: preset.compatible_outputs,
            preferredOutput: preset.preferred_output
        )
        let added = library.add(created, renameOnConflict: true)
        persist()
        return added
    }

    func renamePreset(id: String, to newName: String) {
        library.rename(id: id, to: newName)
        persist()
    }

    func deletePreset(id: String) {
        library.delete(id: id)
        persist()
    }

    func setPersonalDefault(id: String?) {
        if let id, !library.presets.contains(where: { $0.id == id }) {
            library.personalDefaultID = nil
        } else {
            library.personalDefaultID = id
        }
        persist()
    }

    @discardableResult
    func importData(_ data: Data) throws -> (preset: FinishPreset, renamed: Bool) {
        let imported = try library.importData(data)
        persist()
        return imported
    }

    @discardableResult
    func importFile(at url: URL) throws -> (preset: FinishPreset, renamed: Bool) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return try importData(data)
    }

    func exportJSON(for preset: FinishPreset) throws -> Data {
        try preset.exportJSON()
    }

    /// Resolves the starting ScanFinish for a fresh, untouched Scan output.
    /// Existing edits and stock defaults are NEVER modified; personal default applies
    /// ONLY when opted in, compatible with `outputID`, and `existing` is nil / untouched.
    func resolveInitialScan(forOutput outputID: String, existing: ScanFinish?) -> (finish: ScanFinish, appliedDefault: FinishPreset?) {
        if let existing, !existing.isIdentity {
            return (existing, nil)
        }
        guard let preset = personalDefault, preset.supportsOutput(outputID) else {
            return (.identity, nil)
        }
        return (preset.apply(to: .identity, strength: 1.0), preset)
    }
}

struct FinishPresetDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let raw = configuration.file.regularFileContents else {
            throw FinishPresetError.invalidJSON
        }
        self.data = raw
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Shared Four-Item Distinction Card

struct SavedItemsGlossaryCard: View {
    @Environment(\.opticalLightTable) private var lightTable
    @State private var expanded = false

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        OpticalCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(p.signal)
                        Text("My Stock · Finish preset · Named proof · Export recipe")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.ink)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.inkSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("saved-items-glossary-toggle")

                if expanded {
                    VStack(alignment: .leading, spacing: 6) {
                        itemRow("My Stock", "Virtual film material (emulsion & dye curves) from Stock Lab.", palette: p)
                        itemRow("Finish preset", "Reuse tone, color or detail settings without copying the source photo, crop or grain seed.", palette: p)
                        itemRow("Named proof", "Frozen edit snapshot of this photograph at a point in history.", palette: p)
                        itemRow("Export recipe", "Self-contained .film.json sidecar to reproduce an exported print exactly.", palette: p)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func itemRow(_ title: String, _ detail: String, palette p: OpticalPalette) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(p.signal)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(p.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Pin & Compare Canvas (Shared by Studio & ScanDeck)

private extension CGRect {
    func compareRelative(to rect: CGRect) -> CGRect {
        CGRect(
            x: (minX - rect.minX) / max(1e-6, rect.width),
            y: (minY - rect.minY) / max(1e-6, rect.height),
            width: width / max(1e-6, rect.width),
            height: height / max(1e-6, rect.height)
        )
    }
}

struct PinnedCompareView: View {
    let workingFrame: Frame
    let workingEdit: Edit
    let workingTitle: String
    let workingSubtitle: String
    let pinnedRef: PinnedProofRef
    let proofStore: ProofStore
    let framesByID: [String: Frame]
    var surround: ScanSurround = .dark
    var adjusting: Bool = false
    var clippingOverlay: Bool = false
    var tonalMaskZone: String? = nil
    var tonalMaskFinish: ScanFinish = .identity
    @Binding var layoutMode: ProofCompareLayout
    @Binding var linkedView: Bool
    @Binding var workingZoom: Zoom
    let onUnpin: () -> Void

    @State private var pinnedZoom = Zoom()
    @State private var wipeSplit: CGFloat = 0.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resolved: Result<(frame: Frame, edit: Edit), Error> {
        Result {
            try proofStore.resolvePinned(pinnedRef, fallbackFrame: workingFrame, framesByID: framesByID)
        }
    }

    private var effectiveSameComposition: Bool {
        guard pinnedRef.sameComposition, case .success(let pair) = resolved else { return false }
        return pair.frame.id == workingFrame.id && pair.edit.crop == workingEdit.crop
    }

    private var isLinkedActive: Bool {
        effectiveSameComposition && linkedView
    }

    private var workingAspect: CGFloat {
        let size = Framing(workingEdit.crop).pixels(workingFrame.size, geometry: workingEdit.geometry).size
        return size.width / max(1, size.height)
    }

    var body: some View {
        VStack(spacing: 8) {
            compareToolbar
            Group {
                switch resolved {
                case .failure(let error):
                    unavailableCard(error.localizedDescription)
                case .success(let pair):
                    let pinnedAspect = aspect(for: pair.frame, edit: pair.edit)
                    switch layoutMode {
                    case .sideBySide:
                        HStack(spacing: 10) {
                            pinnedPane(frame: pair.frame, edit: pair.edit, aspect: pinnedAspect)
                            workingPane
                        }
                    case .stacked:
                        VStack(spacing: 10) {
                            pinnedPane(frame: pair.frame, edit: pair.edit, aspect: pinnedAspect)
                            workingPane
                        }
                    case .wipe:
                        wipeCanvas(pinnedFrame: pair.frame, pinnedEdit: pair.edit, pinnedAspect: pinnedAspect)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityIdentifier("pinned-compare-view")
    }

    private func aspect(for frame: Frame, edit: Edit) -> CGFloat {
        let size = Framing(edit.crop).pixels(frame.size, geometry: edit.geometry).size
        return size.width / max(1, size.height)
    }

    private var compareToolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(compact: false)
            toolbarRow(compact: true)
        }
    }

    private func toolbarRow(compact: Bool) -> some View {
        let gold = FilmIdentity.signal
        let invWhite = Color(red: 0.953, green: 0.949, blue: 0.933)
        let invInk = Color(red: 0.047, green: 0.047, blue: 0.055)
        let dim = Color.white.opacity(0.62)
        let line = Color.white.opacity(0.14)
        return HStack(spacing: compact ? 6 : 10) {
            HStack(spacing: 5) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(gold)
                Text(pinnedRef.title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !compact {
                    Text("· \(pinnedRef.kind.rawValue)")
                        .font(.system(size: 11))
                        .foregroundStyle(dim)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Layout picker: Side by side | Stacked | Wipe
            HStack(spacing: 2) {
                ForEach(ProofCompareLayout.allCases) { option in
                    let selected = layoutMode == option
                    Button { layoutMode = option } label: {
                        Text(option.rawValue)
                            .font(.system(size: compact ? 11 : 12, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? invInk : dim)
                            .padding(.horizontal, compact ? 7 : 10)
                            .frame(height: 28)
                            .background(selected ? invWhite : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("pin-layout-\(option.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(line, lineWidth: 0.7))

            // Linked / Independent toggle
            Button {
                if effectiveSameComposition {
                    linkedView.toggle()
                    if linkedView { pinnedZoom = workingZoom }
                } else {
                    linkedView = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isLinkedActive ? "link" : "rectangle.split.2x1")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isLinkedActive ? "Linked" : "Independent")
                        .font(.system(size: compact ? 11 : 12, weight: .medium))
                }
                .foregroundStyle(isLinkedActive ? gold : dim)
                .padding(.horizontal, compact ? 7 : 9)
                .frame(height: 30)
                .background(isLinkedActive ? gold.opacity(0.14) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isLinkedActive ? gold.opacity(0.55) : line, lineWidth: 0.7))
            }
            .disabled(!effectiveSameComposition)
            .opacity(effectiveSameComposition ? 1 : 0.72)
            .accessibilityIdentifier("pin-linked-toggle")
            .accessibilityLabel(isLinkedActive ? "Linked zoom and pan" : "Independent zoom and pan")

            if workingZoom.factor > 1.01 || pinnedZoom.factor > 1.01 {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        workingZoom = Zoom()
                        pinnedZoom = Zoom()
                    }
                } label: {
                    Text("Fit")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 30)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .accessibilityIdentifier("pin-zoom-fit")
            }

            Button(action: onUnpin) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    if !compact { Text("Unpin").font(.system(size: 12, weight: .medium)) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 8 : 10)
                .frame(height: 30)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(line, lineWidth: 0.7))
            }
            .accessibilityIdentifier("pin-unpin")
            .accessibilityLabel("Unpin comparison")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(red: 0.062, green: 0.062, blue: 0.076).opacity(0.88), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
    }

    private func pinnedPane(frame: Frame, edit: Edit, aspect: CGFloat) -> some View {
        CompareZoomPane(
            frame: frame,
            edit: edit,
            aspect: aspect,
            badgeTitle: "Pinned · \(pinnedRef.title)",
            badgeSubtitle: pinnedRef.subtitle,
            accentBadge: false,
            adjusting: false,
            clippingOverlay: false,
            tonalMaskZone: nil,
            tonalMaskFinish: .identity,
            surround: surround,
            pane: .detail,
            zoom: isLinkedActive ? $workingZoom : $pinnedZoom
        )
        .accessibilityIdentifier("pin-pane-pinned")
    }

    private var workingPane: some View {
        CompareZoomPane(
            frame: workingFrame,
            edit: workingEdit,
            aspect: workingAspect,
            badgeTitle: workingTitle,
            badgeSubtitle: workingSubtitle,
            accentBadge: true,
            adjusting: adjusting,
            clippingOverlay: clippingOverlay,
            tonalMaskZone: tonalMaskZone,
            tonalMaskFinish: tonalMaskFinish,
            surround: surround,
            pane: .main,
            zoom: $workingZoom
        )
        .accessibilityIdentifier("pin-pane-working")
    }

    private func wipeCanvas(pinnedFrame: Frame, pinnedEdit: Edit, pinnedAspect: CGFloat) -> some View {
        GeometryReader { proxy in
            let port = Viewport(size: proxy.size, aspect: workingAspect)
            let zoomBinding = $workingZoom
            let current = workingZoom
            let rect = port.area(current.factor, offset: current.offset)
            let visible = rect.intersection(CGRect(origin: .zero, size: proxy.size))
            let region = visible.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : visible.compareRelative(to: rect)
            let workingRes: Resolution = adjusting ? .interactive : (current.factor > 1.01 ? .native : .proof)
            let pinnedRes: Resolution = (isLinkedActive && current.factor > 1.01) ? .native : .proof

            let pinnedPort = Viewport(size: proxy.size, aspect: pinnedAspect)
            let pinnedRect = isLinkedActive ? rect : pinnedPort.area(1, offset: .zero)
            let pinnedVisible = pinnedRect.intersection(CGRect(origin: .zero, size: proxy.size))
            let pinnedRegion = pinnedVisible.isEmpty
                ? CGRect(x: 0, y: 0, width: 1, height: 1)
                : pinnedVisible.compareRelative(to: pinnedRect)
            let wipeBounds = visible.isEmpty ? CGRect(origin: .zero, size: proxy.size) : visible
            let dividerX = wipeBounds.minX + wipeBounds.width * wipeSplit

            ZStack(alignment: .leading) {
                PrintView(
                    frame: workingFrame,
                    edit: workingEdit,
                    crop: region,
                    destRect: rect,
                    resolution: workingRes,
                    pane: .main,
                    moving: adjusting,
                    clippingOverlay: clippingOverlay,
                    tonalMaskZone: tonalMaskZone,
                    tonalMaskFinish: tonalMaskFinish
                )

                PrintView(
                    frame: pinnedFrame,
                    edit: pinnedEdit,
                    crop: pinnedRegion,
                    destRect: pinnedRect,
                    resolution: pinnedRes,
                    pane: .detail,
                    moving: false
                )
                .mask(alignment: .leading) {
                    Rectangle().frame(width: max(0, dividerX))
                }

                Rectangle()
                    .fill(.white)
                    .frame(width: 1.5, height: wipeBounds.height)
                    .position(x: dividerX, y: wipeBounds.midY)

                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.78), in: Circle())
                    .overlay(Circle().stroke(.white, lineWidth: 1.3))
                    .position(x: dividerX, y: wipeBounds.midY)
                    .contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { g in
                        wipeSplit = min(1, max(0, (g.location.x - wipeBounds.minX) / max(1, wipeBounds.width)))
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Pinned proof comparison divider")
                    .accessibilityValue("\(Int(wipeSplit * 100)) percent")
                    .accessibilityAdjustableAction { dir in
                        wipeSplit = min(1, max(0, wipeSplit + (dir == .increment ? 0.05 : -0.05)))
                    }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(MagnifyGesture().onEnded { gesture in
                if isLinkedActive {
                    zoomBinding.wrappedValue = zoomBinding.wrappedValue.pinched(gesture, in: port)
                }
            })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                guard isLinkedActive, rect.contains(tap.location) else { return }
                let norm = CGPoint(
                    x: min(1, max(0, (tap.location.x - rect.minX) / max(1, rect.width))),
                    y: min(1, max(0, (tap.location.y - rect.minY) / max(1, rect.height)))
                )
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    zoomBinding.wrappedValue.center(norm, in: port, factor: zoomBinding.wrappedValue.factor != 1 ? 1 : 2)
                }
            })
            .overlay(alignment: .topLeading) {
                ComparePill(title: "Pinned · \(pinnedRef.title)", subtitle: pinnedRef.subtitle, accent: false)
                    .padding(10)
            }
            .overlay(alignment: .topTrailing) {
                ComparePill(title: workingTitle, subtitle: workingSubtitle, accent: true)
                    .padding(10)
            }
        }
        .background(surround.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
    }

    private func unavailableCard(_ reason: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(FilmIdentity.signal)
            Text("Pinned Proof Unavailable")
                .font(.headline)
                .foregroundStyle(.white)
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(Color.white.opacity(0.65))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Text("Your working photograph and active export are unchanged.")
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.52))
            Button("Unpin", action: onUnpin)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(red: 0.047, green: 0.047, blue: 0.055))
                .padding(.horizontal, 16).frame(height: 36)
                .background(Color(red: 0.953, green: 0.949, blue: 0.933), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
    }
}

private struct ComparePill: View {
    let title: String
    let subtitle: String
    let accent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(accent ? FilmIdentity.signal : .white)
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(accent ? FilmIdentity.signal.opacity(0.65) : Color.white.opacity(0.22), lineWidth: 0.75))
    }
}

private struct CompareZoomPane: View {
    let frame: Frame
    let edit: Edit
    let aspect: CGFloat
    let badgeTitle: String
    let badgeSubtitle: String
    let accentBadge: Bool
    let adjusting: Bool
    let clippingOverlay: Bool
    let tonalMaskZone: String?
    let tonalMaskFinish: ScanFinish
    let surround: ScanSurround
    let pane: PrintView.Pane
    @Binding var zoom: Zoom

    @GestureState private var pinch: MagnifyGesture.Value?
    @GestureState private var pan: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let port = Viewport(size: proxy.size, aspect: aspect)
            let current = zoom.pinched(pinch, in: port)
            let offset = CGSize(width: current.offset.width + pan.width, height: current.offset.height + pan.height)
            let rect = port.area(current.factor, offset: offset)
            let visible = rect.intersection(CGRect(origin: .zero, size: proxy.size))
            let region = visible.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : visible.compareRelative(to: rect)
            let moving = pinch != nil || pan != .zero || adjusting
            let res: Resolution = adjusting ? .interactive : (current.factor > 1.01 ? .native : .proof)

            ZStack {
                if !visible.isEmpty {
                    PrintView(
                        frame: frame,
                        edit: edit,
                        crop: region,
                        destRect: rect,
                        resolution: res,
                        pane: pane,
                        moving: moving,
                        clippingOverlay: clippingOverlay,
                        tonalMaskZone: tonalMaskZone,
                        tonalMaskFinish: tonalMaskFinish
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(MagnifyGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { gesture in zoom = zoom.pinched(gesture, in: port) })
            .simultaneousGesture(DragGesture(minimumDistance: 3)
                .updating($pan) { value, state, _ in
                    if zoom.factor > 1 && pinch == nil { state = value.translation }
                }
                .onEnded { value in
                    if pinch == nil && zoom.factor > 1 {
                        zoom.offset.width += value.translation.width
                        zoom.offset.height += value.translation.height
                        zoom.settle(in: port)
                    }
                })
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                guard rect.contains(tap.location) else { return }
                let norm = CGPoint(
                    x: min(1, max(0, (tap.location.x - rect.minX) / max(1, rect.width))),
                    y: min(1, max(0, (tap.location.y - rect.minY) / max(1, rect.height)))
                )
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    zoom.center(norm, in: port, factor: zoom.factor != 1 ? 1 : 2)
                }
            })
            .onChange(of: proxy.size) { _, next in
                zoom.settle(in: Viewport(size: next, aspect: aspect))
            }
            .overlay(alignment: .topLeading) {
                ComparePill(title: badgeTitle, subtitle: badgeSubtitle, accent: accentBadge)
                    .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                if current.factor > 1.01 {
                    Text(String(format: "%.1f×", current.factor))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.black.opacity(0.68), in: Capsule())
                        .padding(10)
                }
            }
        }
        .background(surround.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(accentBadge ? FilmIdentity.signal.opacity(0.55) : Color.white.opacity(0.16), lineWidth: 0.75))
    }
}

// MARK: - Proofs & History Sheet (Accessible from both Studio & ScanDeck)

struct ProofsHistorySheet: View {
    enum SectionTab: String, CaseIterable, Identifiable {
        case proofs = "Named Proofs"
        case history = "History"
        case otherFrames = "Other Frames"
        var id: String { rawValue }
    }

    let session: Session
    var otherSessions: [Session] = []
    var draftEdit: Edit? = nil
    var draftDecision: Decision? = nil
    var onRestored: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    @State private var tab: SectionTab = .proofs
    @State private var proofName = ""
    @State private var renamingProof: NamedProof?
    @State private var renameText = ""
    @State private var alertMessage: String?

    private var record: FrameHistoryRecord { session.historyRecord }

    private var saveEdit: Edit { draftEdit ?? session.edit }
    private var saveDecision: Decision? { draftDecision ?? session.effectiveDecisionForSnapshot() }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    OpticalSectionHeader(title: "ARCHIVAL PROOFS & HISTORY", detail: "\(record.proofs.count) SAVED · \(record.entries.count) STEPS")
                    SavedItemsGlossaryCard()

                    // Save a new Named Proof
                    HStack(spacing: 8) {
                        TextField("Name this proof (e.g. Portrait warm Lab Scan)", text: $proofName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .foregroundStyle(p.ink)
                            .padding(.horizontal, 12).frame(height: 40)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))
                            .accessibilityIdentifier("proof-name-field")

                        OpticalPrimaryButton(title: "Save Proof", icon: "bookmark.fill", height: 40) {
                            let suggested = proofName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let finalName = suggested.isEmpty
                                ? "\(saveEdit.stockName) · \(saveEdit.outputCaption)"
                                : suggested
                            _ = session.saveNamedProof(
                                name: finalName,
                                editOverride: draftEdit,
                                decisionOverride: saveDecision
                            )
                            proofName = ""
                            tab = .proofs
                        }
                        .accessibilityIdentifier("save-named-proof-button")
                    }

                    if draftEdit != nil {
                        Text("Saving a proof captures your current Finish view with frozen Lab Tech totals without modifying earlier proofs.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.inkSecondary)
                    }

                    if let pinned = session.pinnedProof {
                        HStack(spacing: 8) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(p.coral)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Pinned: \(pinned.title)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                                Text("\(pinned.kind.rawValue) · \(pinned.subtitle)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(p.inkSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Unpin") { session.unpinProof() }
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(p.coral)
                                .padding(.horizontal, 10).frame(height: 30)
                                .background(p.coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .padding(10)
                        .background(p.coral.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.coral.opacity(0.45), lineWidth: 0.7))
                    }

                    // Section selector
                    HStack(spacing: 4) {
                        ForEach(SectionTab.allCases) { item in
                            let selected = tab == item
                            let count: Int = {
                                switch item {
                                case .proofs: return record.proofs.count
                                case .history: return record.entries.count
                                case .otherFrames: return otherSessions.count
                                }
                            }()
                            Button { tab = item } label: {
                                HStack(spacing: 5) {
                                    Text(item.rawValue)
                                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                    Text("\(count)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(selected ? p.invInk.opacity(0.75) : p.inkSecondary)
                                }
                                .foregroundStyle(selected ? p.invInk : p.inkSecondary)
                                .frame(maxWidth: .infinity).frame(height: 34)
                                .background(selected ? p.invBg : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("proofs-tab-\(item.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
                        }
                    }
                    .padding(3)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(p.line, lineWidth: 0.7))
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .background(p.rail)

                OpticalHairline()

                ScrollView {
                    LazyVStack(spacing: 10) {
                        switch tab {
                        case .proofs:
                            AnyView(proofsList)
                        case .history:
                            AnyView(historyList)
                        case .otherFrames:
                            AnyView(otherFramesList)
                        }
                    }
                    .padding(18)
                }
            }
            .background(p.bg)
            .foregroundStyle(p.ink)
            .buttonStyle(.plain)
            .navigationTitle("Proofs & History · \(session.frame.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(p.coral)
                }
            }
            .alert("Rename Named Proof", isPresented: Binding(
                get: { renamingProof != nil },
                set: { if !$0 { renamingProof = nil } }
            )) {
                TextField("Proof name", text: $renameText)
                Button("Rename") {
                    if let target = renamingProof {
                        session.renameNamedProof(id: target.id, to: renameText)
                    }
                    renamingProof = nil
                }
                Button("Cancel", role: .cancel) { renamingProof = nil }
            }
            .alert("Proofs & History", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
        .preferredColorScheme(lightTable ? .light : .dark)
        .tint(p.coral)
    }

    @ViewBuilder
    private var proofsList: some View {
        let p = OpticalPalette(lightTable: lightTable)
        if record.proofs.isEmpty {
            emptyState(
                icon: "bookmark",
                title: "No Named Proofs yet",
                message: "Save a frozen proof for this photograph before switching stock, output, or finish. Named proofs persist across restart and remain intact even if a preset is deleted.",
                palette: p
            )
        } else {
            ForEach(record.proofs) { proof in
                let avail = session.availability(for: proof)
                let isPinned = session.pinnedProof?.id == "proof:\(proof.id)"
                OpticalCard(highlighted: isPinned, padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(proof.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(p.ink)
                                    if proof.hasScan {
                                        OpticalTag(text: "Finish", highlighted: true)
                                    }
                                    if isPinned {
                                        OpticalTag(text: "Pinned", highlighted: true)
                                    }
                                    if !avail.isAvailable {
                                        warningTag("Unavailable", palette: p)
                                    }
                                }
                                Text("\(proof.stockName) · \(proof.outputLabel) · v\(proof.schemaVersion)")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(p.inkSecondary)
                                Text(proof.created.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.inkTertiary)
                            }
                            Spacer()
                            Menu {
                                Button("Rename", systemImage: "pencil") {
                                    renameText = proof.name
                                    renamingProof = proof
                                }
                                Button("Duplicate", systemImage: "plus.square.on.square") {
                                    _ = session.duplicateNamedProof(id: proof.id)
                                }
                                Divider()
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    if isPinned { session.unpinProof() }
                                    session.deleteNamedProof(id: proof.id)
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(p.inkSecondary)
                                    .frame(width: 36, height: 36)
                            }
                        }

                        if let reason = avail.reason {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.redRay)
                                Text(reason)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.redRay)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        HStack(spacing: 8) {
                            OpticalSecondaryButton(
                                title: isPinned ? "Unpin" : "Pin & Compare",
                                icon: isPinned ? "pin.slash" : "pin",
                                active: isPinned,
                                disabled: !avail.isAvailable && !isPinned,
                                height: 32
                            ) {
                                if isPinned {
                                    session.unpinProof()
                                } else {
                                    session.pinNamedProof(proof)
                                    if let err = session.pinnedError {
                                        alertMessage = err
                                    } else {
                                        dismiss()
                                    }
                                }
                            }

                            OpticalPrimaryButton(
                                title: "Restore (Undoable)",
                                icon: "arrow.uturn.backward.circle",
                                disabled: !avail.isAvailable,
                                height: 32
                            ) {
                                do {
                                    try session.restoreNamedProof(proof)
                                    onRestored?()
                                    dismiss()
                                } catch {
                                    alertMessage = error.localizedDescription
                                }
                            }

                            Spacer()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var historyList: some View {
        let p = OpticalPalette(lightTable: lightTable)
        if record.entries.isEmpty {
            emptyState(
                icon: "clock.arrow.circlepath",
                title: "No committed history yet",
                message: "Committed Develop, Output and Finish edits are saved here automatically across restarts. Continuous drags collapse into a single step.",
                palette: p
            )
        } else {
            Text("Viewing or pinning a history step never alters your working edit or active export.")
                .font(.system(size: 11.5))
                .foregroundStyle(p.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(record.entries) { entry in
                let avail = session.availability(for: entry)
                let isPinned = session.pinnedProof?.id == "history:\(entry.id)"
                OpticalCard(highlighted: isPinned, padding: 11) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(entry.label)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                                if entry.hasScan { OpticalTag(text: "Finish", highlighted: true) }
                                if isPinned { OpticalTag(text: "Pinned", highlighted: true) }
                                if !avail.isAvailable { warningTag("Unavailable", palette: p) }
                            }
                            Text("\(entry.stockName) · \(entry.outputLabel) · \(entry.timestamp.formatted(date: .omitted, time: .shortened))")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(p.inkSecondary)
                            if let reason = avail.reason {
                                Text(reason)
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.redRay)
                            }
                        }

                        Spacer(minLength: 6)

                        Button {
                            if isPinned {
                                session.unpinProof()
                            } else {
                                session.pinHistoryEntry(entry)
                                if let err = session.pinnedError {
                                    alertMessage = err
                                } else {
                                    dismiss()
                                }
                            }
                        } label: {
                            Image(systemName: isPinned ? "pin.slash" : "pin")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(isPinned ? p.signal : p.ink)
                                .frame(width: 34, height: 34)
                                .background(p.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(isPinned ? p.signal.opacity(0.6) : p.line, lineWidth: 0.75))
                        }
                        .accessibilityLabel(isPinned ? "Unpin history step" : "Pin history step")
                        .disabled(!avail.isAvailable && !isPinned)
                        .opacity((avail.isAvailable || isPinned) ? 1 : 0.45)

                        OpticalPrimaryButton(title: "Restore", disabled: !avail.isAvailable, height: 34) {
                            do {
                                try session.restoreHistoryEntry(entry)
                                onRestored?()
                                dismiss()
                            } catch {
                                alertMessage = error.localizedDescription
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var otherFramesList: some View {
        let p = OpticalPalette(lightTable: lightTable)
        if otherSessions.isEmpty {
            emptyState(
                icon: "photo.on.rectangle",
                title: "No other frames in Library",
                message: "Import another photograph to pin and compare two different frames side by side with independent zoom and pan.",
                palette: p
            )
        } else {
            Text("Pin another frame beside this photograph using an independent view. Your active edit and export remain untouched.")
                .font(.system(size: 11.5))
                .foregroundStyle(p.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(otherSessions) { other in
                let isPinned = session.pinnedProof?.id == "frame:\(other.id)"
                OpticalCard(highlighted: isPinned, padding: 10) {
                    HStack(spacing: 12) {
                        PrintThumbnail(print: other.printView(), width: 72, height: 50, selected: isPinned)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.7))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(other.frame.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                            Text("\(other.filmName) · \(other.edit.outputCaption)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(p.inkSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if isPinned {
                            OpticalSecondaryButton(title: "Unpin", icon: "pin.slash", active: true, height: 34) {
                                session.unpinProof()
                            }
                        } else {
                            OpticalPrimaryButton(title: "Pin Frame", icon: "pin", height: 34) {
                                session.pinOtherFrame(other)
                                if let err = session.pinnedError {
                                    alertMessage = err
                                } else {
                                    dismiss()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func warningTag(_ text: String, palette p: OpticalPalette) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .tracking(0.8)
            .foregroundStyle(p.redRay)
            .padding(.horizontal, 6).padding(.vertical, 2.5)
            .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(p.redRay.opacity(0.35), lineWidth: 0.6))
    }

    private func emptyState(icon: String, title: String, message: String, palette p: OpticalPalette) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(p.inkTertiary)
            Text(title).font(.headline).foregroundStyle(p.ink)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(p.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Reusable Finish Presets Sheet (Accessible from ScanDeck)

struct FinishPresetsSheet: View {
    let frame: Frame
    let currentOutputID: String
    let isNegative: Bool
    let entryFinish: ScanFinish
    let currentFinish: ScanFinish
    let activePreset: FinishPreset?
    let activePresetModified: Bool
    let presetStore: PresetStore
    let editForPreview: (ScanFinish, String?) -> Edit
    let onApplyPreset: (FinishPreset, Double, Bool) -> Void
    let onReloadActive: () -> Void
    let onUpdateActive: () -> Void
    let onSaveAsActive: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss

    // Selection & preview state (non-cumulative relative to `entryFinish`)
    @State private var selectedPresetID: String?
    @State private var previewStrength: Double = 1.0
    @State private var includePreferredOutput: Bool = false
    @State private var selectedGroupFilter: String = "All"

    // Create preset form
    @State private var showingCreate = false
    @State private var newName = ""
    @State private var newGroup = "General"
    @State private var selectedGroups: Set<ScanFieldGroup> = [.tone]
    @State private var customFieldsMode = false
    @State private var selectedIndividualFields: Set<String> = Set(ScanFieldGroup.tone.fields)
    @State private var storePreferredOutput = false

    // Save As / Rename / Import / Export state
    @State private var showingSaveAs = false
    @State private var saveAsName = ""
    @State private var saveAsGroup = "General"
    @State private var renamingPreset: FinishPreset?
    @State private var renameText = ""
    @State private var importingFile = false
    @State private var exportingDocument: FinishPresetDocument?
    @State private var exportFilename = "preset.fcpreset.json"
    @State private var showingExporter = false
    @State private var noticeMessage: String?
    @State private var errorMessage: String?

    private var selectedPreset: FinishPreset? {
        guard let id = selectedPresetID else { return presetStore.presets.first }
        return presetStore.presets.first { $0.id == id }
    }

    private var filteredPresets: [FinishPreset] {
        if selectedGroupFilter == "All" { return presetStore.presets }
        return presetStore.presets.filter { $0.group == selectedGroupFilter }
    }

    private func canSwitchOutput(to preferred: String?) -> Bool {
        guard let pref = preferred, pref != currentOutputID else { return false }
        return isNegative && NegativeOutputCode(rawValue: pref) != nil
    }

    @Environment(\.opticalLightTable) private var lightTable

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        NavigationStack {
            AnyView(presetsScrollContent)
                .background(p.bg)
                .foregroundStyle(p.ink)
                .buttonStyle(.plain)
                .navigationTitle("Finish Presets")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .foregroundStyle(p.coral)
                    }
                }
                .onAppear {
                    selectedPresetID = activePreset?.id ?? presetStore.presets.first?.id
                    previewStrength = 1.0
                    includePreferredOutput = false
                }
                .fileImporter(
                    isPresented: $importingFile,
                    allowedContentTypes: [.json, .data],
                    allowsMultipleSelection: false
                ) { handleImportResult($0) }
                .fileExporter(
                    isPresented: $showingExporter,
                    document: exportingDocument,
                    contentType: .json,
                    defaultFilename: exportFilename
                ) { result in
                    if case .failure(let error) = result {
                        errorMessage = error.localizedDescription
                    } else {
                        noticeMessage = "Exported portable finish preset."
                    }
                }
                .alert("Rename Finish Preset", isPresented: Binding(
                    get: { renamingPreset != nil },
                    set: { if !$0 { renamingPreset = nil } }
                )) {
                    TextField("Preset name", text: $renameText)
                    Button("Rename") {
                        if let target = renamingPreset {
                            presetStore.renamePreset(id: target.id, to: renameText)
                        }
                        renamingPreset = nil
                    }
                    Button("Cancel", role: .cancel) { renamingPreset = nil }
                }
                .alert("Save As New Finish Preset", isPresented: $showingSaveAs) {
                    TextField("Preset name", text: $saveAsName)
                    TextField("Group", text: $saveAsGroup)
                    Button("Save As") {
                        onSaveAsActive(saveAsName, saveAsGroup)
                        noticeMessage = "Saved new finish preset ‘\(saveAsName)’."
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .alert("Finish Preset", isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorMessage ?? "")
                }
        }
        .preferredColorScheme(lightTable ? .light : .dark)
        .tint(p.coral)
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let imported = try presetStore.importFile(at: url)
                selectedPresetID = imported.preset.id
                previewStrength = 1.0
                includePreferredOutput = false
                noticeMessage = imported.renamed
                    ? "Imported as ‘\(imported.preset.name)’ to keep the existing preset."
                    : "Imported finish preset ‘\(imported.preset.name)’."
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    private var presetsScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                OpticalSectionHeader(title: "FINISH PRESET LIBRARY", detail: "\(presetStore.presets.count) SAVED")
                SavedItemsGlossaryCard()
                if let def = presetStore.personalDefault {
                    personalDefaultBanner(def)
                }
                if let active = activePreset {
                    activePresetBanner(active)
                }
                topActionsRow
                if let notice = noticeMessage {
                    noticeBanner(notice)
                }
                if showingCreate {
                    createPresetPanel
                }
                if presetStore.groups.count > 1 {
                    groupFilterBar
                }
                if let preset = selectedPreset {
                    presetPreviewPanel(preset)
                }
                savedPresetsSection
            }
            .padding(18)
        }
    }

    private func personalDefaultBanner(_ def: FinishPreset) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return OpticalCard(highlighted: true, padding: 10) {
            HStack(spacing: 10) {
                Image(systemName: "star.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(p.signal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Personal default: \(def.name)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.ink)
                    Text("Applies only when starting a new finish. Stock defaults and existing edits stay unchanged.")
                        .font(.system(size: 11))
                        .foregroundStyle(p.inkSecondary)
                }
                Spacer()
                OpticalSecondaryButton(title: "Clear", active: true, height: 30) {
                    presetStore.setPersonalDefault(id: nil)
                }
                .accessibilityIdentifier("preset-clear-personal-default")
            }
        }
    }

    private func activePresetBanner(_ active: FinishPreset) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return OpticalCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Active in Finish · \(active.name)")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                    if activePresetModified {
                        Text("MODIFIED")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(p.redRay)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Spacer()
                }
                HStack(spacing: 8) {
                    OpticalSecondaryButton(title: "Reload", icon: "arrow.counterclockwise", height: 30) {
                        onReloadActive()
                        dismiss()
                    }
                    OpticalSecondaryButton(title: "Update", icon: "arrow.triangle.2.circlepath", height: 30) {
                        onUpdateActive()
                        noticeMessage = "Updated ‘\(active.name)’. Existing saved edits and recipes remain unchanged."
                    }
                    OpticalSecondaryButton(title: "Save As…", icon: "doc.badge.plus", height: 30) {
                        saveAsName = "\(active.name) Copy"
                        saveAsGroup = active.group
                        showingSaveAs = true
                    }
                }
            }
        }
    }

    private var topActionsRow: some View {
        HStack(spacing: 8) {
            OpticalPrimaryButton(
                title: showingCreate ? "Hide Create" : "New Finish Preset",
                icon: "plus.circle.fill",
                height: 38
            ) {
                newName = ""
                newGroup = presetStore.groups.first ?? "General"
                selectedGroups = defaultSelectedGroups()
                selectedIndividualFields = Set(selectedGroups.flatMap(\.fields))
                customFieldsMode = false
                storePreferredOutput = false
                showingCreate.toggle()
            }
            .accessibilityIdentifier("preset-create-toggle")

            OpticalSecondaryButton(title: "Import (.fcpreset.json)", icon: "square.and.arrow.down", height: 38) {
                importingFile = true
            }
            .accessibilityIdentifier("preset-import-button")

            Spacer()
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(p.signal)
            Text(text).font(.system(size: 12)).foregroundStyle(p.ink)
            Spacer()
            Button { self.noticeMessage = nil } label: {
                Image(systemName: "xmark").font(.caption).foregroundStyle(p.inkSecondary)
            }
        }
        .padding(10)
        .background(p.signal.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.signal.opacity(0.35), lineWidth: 0.7))
    }

    private var groupFilterBar: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(["All"] + presetStore.groups, id: \.self) { grp in
                    let sel = selectedGroupFilter == grp
                    Button { selectedGroupFilter = grp } label: {
                        Text(grp)
                            .font(.system(size: 12, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? p.invInk : p.inkSecondary)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(sel ? p.invBg : p.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(sel ? p.invBg : p.line, lineWidth: 0.7))
                    }
                }
            }
        }
    }

    private var savedPresetsSection: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return VStack(alignment: .leading, spacing: 8) {
            SectionCaption("Finish Presets (\(filteredPresets.count))")
            if filteredPresets.isEmpty {
                Text("No finish presets saved yet. Create one from your current finish or import a portable .fcpreset.json file.")
                    .font(.subheadline)
                    .foregroundStyle(p.inkSecondary)
                    .padding(.vertical, 12)
            } else {
                ForEach(filteredPresets) { preset in
                    presetRow(preset, palette: p)
                }
            }
        }
    }

    private func defaultSelectedGroups() -> Set<ScanFieldGroup> {
        var groups = Set<ScanFieldGroup>()
        if currentFinish.hasToneChanges { groups.insert(.tone) }
        if currentFinish.black_clip != 0 || currentFinish.white_clip != 100
            || currentFinish.blacks != 0 || currentFinish.whites != 100
            || currentFinish.shadow_rolloff != 0 || currentFinish.highlight_rolloff != 0 {
            groups.insert(.advancedTone)
        }
        if currentFinish.warmth != 0 || currentFinish.tint != 0 || currentFinish.saturation != 100 {
            groups.insert(.color)
        }
        if currentFinish.hasTonalColor { groups.insert(.tonalColor) }
        if currentFinish.hasDetail { groups.insert(.detail) }
        if groups.isEmpty { groups.insert(.tone) }
        return groups
    }

    private var effectiveCreateFields: [String] {
        let fieldSet = customFieldsMode ? selectedIndividualFields : Set(selectedGroups.flatMap(\.fields))
        return ScanFieldGroup.allFields.filter { fieldSet.contains($0) }
    }

    private var createPresetPanel: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let fields = effectiveCreateFields
        let untouched = ScanFieldGroup.allCases.filter { grp in
            grp.fields.allSatisfy { !fields.contains($0) }
        }.map(\.title)

        return OpticalCard(highlighted: true, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                SectionCaption("Create from current finish")

                HStack(spacing: 8) {
                    TextField("Preset name", text: $newName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(p.ink)
                        .padding(.horizontal, 10).frame(height: 36)
                        .background(p.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
                        .accessibilityIdentifier("preset-new-name")

                    TextField("Group", text: $newGroup)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(p.ink)
                        .padding(.horizontal, 10).frame(width: 140, height: 36)
                        .background(p.elevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.75))
                        .accessibilityIdentifier("preset-new-group")
                }

                // Group checkboxes
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 6)], spacing: 6) {
                    ForEach(ScanFieldGroup.allCases) { grp in
                        let on = customFieldsMode
                            ? grp.fields.allSatisfy { selectedIndividualFields.contains($0) }
                            : selectedGroups.contains(grp)
                        Button {
                            if customFieldsMode {
                                if on { selectedIndividualFields.subtract(grp.fields) }
                                else { selectedIndividualFields.formUnion(grp.fields) }
                            } else {
                                if selectedGroups.contains(grp) { selectedGroups.remove(grp) }
                                else { selectedGroups.insert(grp) }
                                selectedIndividualFields = Set(selectedGroups.flatMap(\.fields))
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: on ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(on ? p.signal : p.inkSecondary)
                                Text(grp.title)
                                    .font(.system(size: 12, weight: on ? .semibold : .regular))
                                    .foregroundStyle(on ? p.ink : p.inkSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8).frame(height: 32)
                            .background(on ? p.elevated : p.bg.opacity(0.45),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(on ? p.signal.opacity(0.6) : p.line, lineWidth: 0.75))
                        }
                        .accessibilityIdentifier("preset-group-\(grp.rawValue)")
                    }
                }

                Button {
                    customFieldsMode.toggle()
                    if customFieldsMode && selectedIndividualFields.isEmpty {
                        selectedIndividualFields = Set(selectedGroups.flatMap(\.fields))
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: customFieldsMode ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(customFieldsMode ? "Hide individual fields" : "Choose individual fields (\(fields.count)/\(ScanFieldGroup.allFields.count))")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(p.signal)
                }

                if customFieldsMode {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 5)], spacing: 5) {
                        ForEach(ScanFieldGroup.allFields, id: \.self) { field in
                            let on = selectedIndividualFields.contains(field)
                            Button {
                                if on { selectedIndividualFields.remove(field) }
                                else { selectedIndividualFields.insert(field) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 11))
                                        .foregroundStyle(on ? p.signal : p.inkTertiary)
                                    Text(ScanFieldGroup.label(for: field))
                                        .font(.system(size: 11))
                                        .foregroundStyle(on ? p.ink : p.inkSecondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 6).frame(height: 26)
                                .background(on ? p.elevated : p.bg.opacity(0.4), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(on ? p.signal.opacity(0.4) : p.line, lineWidth: 0.6))
                            }
                        }
                    }
                }

                // Optional categorical preferred_output (OFF by default)
                Button {
                    storePreferredOutput.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: storePreferredOutput ? "checkmark.square.fill" : "square")
                            .foregroundStyle(storePreferredOutput ? p.signal : p.inkSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Store optional preferred output (\(ScanOutputLabels.title(for: currentOutputID)))")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(p.ink)
                            Text("Never applied unless explicitly checked when applying the preset.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.inkSecondary)
                        }
                    }
                }

                Text("Included: \(fields.count) fields · Untouched groups: \(untouched.isEmpty ? "None" : untouched.joined(separator: ", "))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(p.inkSecondary)

                HStack {
                    Spacer()
                    OpticalSecondaryButton(title: "Cancel", height: 34) { showingCreate = false }
                    OpticalPrimaryButton(title: "Save Preset", height: 34) {
                        do {
                            let saved = try presetStore.createPreset(
                                name: newName,
                                group: newGroup,
                                from: currentFinish,
                                fields: fields,
                                compatibleOutputs: ScanFieldGroup.validOutputs,
                                preferredOutput: storePreferredOutput ? currentOutputID : nil
                            )
                            selectedPresetID = saved.preset.id
                            showingCreate = false
                            noticeMessage = saved.renamed
                                ? "Saved preset as ‘\(saved.preset.name)’."
                                : "Saved finish preset ‘\(saved.preset.name)’."
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .accessibilityIdentifier("preset-save-confirm")
                }
            }
        }
    }

    private func presetPreviewPanel(_ preset: FinishPreset) -> some View {
        let p = OpticalPalette(lightTable: lightTable)
        let previewFinish = preset.apply(to: entryFinish, strength: previewStrength)
        let compatible = preset.supportsOutput(currentOutputID)
        let switchableOutput = canSwitchOutput(to: preset.preferred_output)
        let previewOutput = (switchableOutput && includePreferredOutput) ? preset.preferred_output : nil
        let entryEdit = editForPreview(entryFinish, nil)
        let previewEdit = editForPreview(previewFinish, previewOutput)

        return OpticalCard(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Preview · \(preset.name)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(p.ink)
                        Text("Group: \(preset.group) · \(preset.fields.count) fields · v\(preset.scan_version)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(p.inkSecondary)
                    }
                    Spacer()
                    if !compatible {
                        Text("OUTPUT INCOMPATIBLE")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundStyle(p.redRay)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }

                // Live side-by-side Entry vs Preview thumbnails
                HStack(spacing: 10) {
                    VStack(spacing: 4) {
                        PrintThumbnail(print: PrintView(frame: frame, edit: entryEdit, secondary: true), width: 150, height: 100)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(p.line, lineWidth: 0.7))
                        Text("Entry finish").font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                    }
                    VStack(spacing: 4) {
                        PrintThumbnail(print: PrintView(frame: frame, edit: previewEdit, secondary: true), width: 150, height: 100, selected: true)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text("At \(Int((previewStrength * 100).rounded()))% strength")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(p.signal)
                    }
                    Spacer(minLength: 0)
                }

                // Included & Untouched field summaries
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        Text("Included:")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.signal)
                        Text(preset.includedGroupsSummary.joined(separator: ", "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.ink)
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Text("Untouched:")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.inkSecondary)
                        Text(preset.untouchedGroupsSummary.isEmpty ? "None" : preset.untouchedGroupsSummary.joined(separator: ", "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.inkSecondary)
                    }
                }

                // Non-cumulative 0-100% strength slider
                VStack(spacing: 4) {
                    HStack {
                        Text("Strength (relative to entry)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.inkSecondary)
                        Spacer()
                        Text("\(Int((previewStrength * 100).rounded()))%")
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced).monospacedDigit())
                            .foregroundStyle(p.signal)
                    }
                    Slider(value: $previewStrength, in: 0.0...1.0, step: 0.01)
                        .tint(p.signal)
                        .accessibilityIdentifier("preset-preview-strength")
                        .accessibilityLabel("Finish preset strength")
                }

                // Optional explicit output switch opt-in (NEVER applied unless checked)
                if let pref = preset.preferred_output, switchableOutput {
                    Button { includePreferredOutput.toggle() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: includePreferredOutput ? "checkmark.square.fill" : "square")
                                .foregroundStyle(includePreferredOutput ? p.signal : p.inkSecondary)
                            Text("Include output (switch to \(ScanOutputLabels.title(for: pref)))")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(p.ink)
                        }
                    }
                    .accessibilityIdentifier("preset-include-output-toggle")
                }

                HStack(spacing: 8) {
                    OpticalPrimaryButton(
                        title: "Apply at \(Int((previewStrength * 100).rounded()))%",
                        disabled: !compatible,
                        height: 38
                    ) {
                        onApplyPreset(preset, previewStrength, switchableOutput && includePreferredOutput)
                        dismiss()
                    }
                    .accessibilityIdentifier("preset-apply-button")

                    Spacer()
                }
            }
        }
    }

    private func presetRow(_ preset: FinishPreset, palette p: OpticalPalette) -> some View {
        let isSelected = selectedPreset?.id == preset.id
        let isDefault = presetStore.personalDefaultID == preset.id
        let isActive = activePreset?.id == preset.id

        return OpticalCard(highlighted: isSelected, padding: 10) {
            HStack(spacing: 10) {
                Button {
                    selectedPresetID = preset.id
                    previewStrength = 1.0
                    includePreferredOutput = false
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(preset.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(p.ink)
                            if isActive {
                                if activePresetModified {
                                    Text("ACTIVE · MODIFIED")
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .tracking(0.7)
                                        .foregroundStyle(p.redRay)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(p.redRay.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                } else {
                                    OpticalTag(text: "Active", highlighted: true)
                                }
                            }
                            if isDefault {
                                OpticalTag(text: "Personal default", highlighted: true)
                            }
                        }
                        Text("\(preset.group) · \(preset.includedGroupsSummary.joined(separator: ", "))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.inkSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }

                Menu {
                    Button(isDefault ? "Clear Personal Default" : "Set as Personal Default for New Finishes",
                           systemImage: isDefault ? "star.slash" : "star") {
                        presetStore.setPersonalDefault(id: isDefault ? nil : preset.id)
                    }
                    Button("Export (.fcpreset.json)", systemImage: "square.and.arrow.up") {
                        do {
                            let data = try presetStore.exportJSON(for: preset)
                            let safe = preset.name.replacingOccurrences(of: "/", with: "-")
                            exportFilename = "\(safe).\(FinishPreset.fileExtension)"
                            exportingDocument = FinishPresetDocument(data: data)
                            showingExporter = true
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    Button("Rename", systemImage: "pencil") {
                        renameText = preset.name
                        renamingPreset = preset
                    }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        presetStore.deletePreset(id: preset.id)
                        if selectedPresetID == preset.id {
                            selectedPresetID = presetStore.presets.first?.id
                        }
                        noticeMessage = "Deleted finish preset ‘\(preset.name)’. Existing saved edits and recipes remain unchanged."
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 36, height: 36)
                }
            }
        }
    }
}
