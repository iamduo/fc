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
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.marker)
                    Text("My Stock · Finish preset · Named proof · Export recipe")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.silver)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("saved-items-glossary-toggle")

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    itemRow("My Stock", "Virtual film material (emulsion & dye curves) from Stock Lab.")
                    itemRow("Finish preset", "Reuse tone, color or detail settings without copying the source photo, crop or grain seed.")
                    itemRow("Named proof", "Frozen edit snapshot of this photograph at a point in history.")
                    itemRow("Export recipe", "Self-contained .film.json sidecar to reproduce an exported print exactly.")
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.75), lineWidth: 0.6))
    }

    private func itemRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.marker)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Color.silver)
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
        HStack(spacing: compact ? 6 : 10) {
            HStack(spacing: 5) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.marker)
                Text(pinnedRef.title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !compact {
                    Text("· \(pinnedRef.kind.rawValue)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.silver)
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
                            .foregroundStyle(selected ? .black : Color.silver)
                            .padding(.horizontal, compact ? 7 : 10)
                            .frame(height: 28)
                            .background(selected ? Color.marker : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("pin-layout-\(option.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule.opacity(0.8), lineWidth: 0.6))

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
                .foregroundStyle(isLinkedActive ? Color.marker : Color.silver)
                .padding(.horizontal, compact ? 7 : 9)
                .frame(height: 30)
                .background(isLinkedActive ? Color.marker.opacity(0.14) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(isLinkedActive ? Color.marker.opacity(0.5) : Color.rule.opacity(0.75), lineWidth: 0.6))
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
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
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
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.6))
            }
            .accessibilityIdentifier("pin-unpin")
            .accessibilityLabel("Unpin comparison")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.rule.opacity(0.65), lineWidth: 0.6))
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
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.65), lineWidth: 0.75))
    }

    private func unavailableCard(_ reason: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(Color.marker)
            Text("Pinned Proof Unavailable")
                .font(.headline)
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(Color.silver)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Text("Your working photograph and active export are unchanged.")
                .font(.caption)
                .foregroundStyle(Color.silver.opacity(0.85))
            Button("Unpin", action: onUnpin)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16).frame(height: 36)
                .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.75))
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
                .foregroundStyle(accent ? Color.marker : .white)
                .lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.silver)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .strokeBorder(accent ? Color.marker.opacity(0.65) : Color.white.opacity(0.22), lineWidth: 0.75))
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
            .strokeBorder(accentBadge ? Color.marker.opacity(0.45) : Color.rule.opacity(0.75), lineWidth: 0.75))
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

                        Button {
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
                        } label: {
                            Label("Save Proof", systemImage: "bookmark.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 14).frame(height: 40)
                                .background(p.coral, in: RoundedRectangle(cornerRadius: 8))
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
        if record.proofs.isEmpty {
            emptyState(
                icon: "bookmark",
                title: "No Named Proofs yet",
                message: "Save a frozen proof for this photograph before switching stock, output, or finish. Named proofs persist across restart and remain intact even if a preset is deleted."
            )
        } else {
            ForEach(record.proofs) { proof in
                let avail = session.availability(for: proof)
                let isPinned = session.pinnedProof?.id == "proof:\(proof.id)"
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(proof.name)
                                    .font(.system(size: 15, weight: .semibold))
                                if proof.hasScan {
                                    tag("Finish", accent: true)
                                }
                                if isPinned {
                                    tag("Pinned", accent: true)
                                }
                                if !avail.isAvailable {
                                    tag("Unavailable", accent: false, warning: true)
                                }
                            }
                            Text("\(proof.stockName) · \(proof.outputLabel) · v\(proof.schemaVersion)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Color.silver)
                            Text(proof.created.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.silver.opacity(0.75))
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
                                .foregroundStyle(Color.silver)
                                .frame(width: 36, height: 36)
                        }
                    }

                    if let reason = avail.reason {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
                            Text(reason)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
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
                        } label: {
                            Label(isPinned ? "Unpin" : "Pin & Compare", systemImage: isPinned ? "pin.slash" : "pin")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isPinned ? Color.marker : .white)
                                .padding(.horizontal, 10).frame(height: 32)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .disabled(!avail.isAvailable && !isPinned)
                        .opacity((avail.isAvailable || isPinned) ? 1 : 0.45)

                        Button {
                            do {
                                try session.restoreNamedProof(proof)
                                onRestored?()
                                dismiss()
                            } catch {
                                alertMessage = error.localizedDescription
                            }
                        } label: {
                            Label("Restore (Undoable)", systemImage: "arrow.uturn.backward.circle")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10).frame(height: 32)
                                .background(Color.marker, in: RoundedRectangle(cornerRadius: 7))
                        }
                        .disabled(!avail.isAvailable)
                        .opacity(avail.isAvailable ? 1 : 0.45)

                        Spacer()
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isPinned ? Color.marker.opacity(0.6) : Color.rule.opacity(0.65), lineWidth: 0.7))
            }
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if record.entries.isEmpty {
            emptyState(
                icon: "clock.arrow.circlepath",
                title: "No committed history yet",
                message: "Committed Develop, Output and Finish edits are saved here automatically across restarts. Continuous drags collapse into a single step."
            )
        } else {
            Text("Viewing or pinning a history step never alters your working edit or active export.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.silver)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(record.entries) { entry in
                let avail = session.availability(for: entry)
                let isPinned = session.pinnedProof?.id == "history:\(entry.id)"
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(entry.label)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            if entry.hasScan { tag("Finish", accent: true) }
                            if isPinned { tag("Pinned", accent: true) }
                            if !avail.isAvailable { tag("Unavailable", accent: false, warning: true) }
                        }
                        Text("\(entry.stockName) · \(entry.outputLabel) · \(entry.timestamp.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Color.silver)
                        if let reason = avail.reason {
                            Text(reason)
                                .font(.system(size: 11))
                                .foregroundStyle(.orange)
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
                            .foregroundStyle(isPinned ? Color.marker : .white)
                            .frame(width: 34, height: 34)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .accessibilityLabel(isPinned ? "Unpin history step" : "Pin history step")
                    .disabled(!avail.isAvailable && !isPinned)
                    .opacity((avail.isAvailable || isPinned) ? 1 : 0.45)

                    Button {
                        do {
                            try session.restoreHistoryEntry(entry)
                            onRestored?()
                            dismiss()
                        } catch {
                            alertMessage = error.localizedDescription
                        }
                    } label: {
                        Text("Restore")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(Color.marker, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .disabled(!avail.isAvailable)
                    .opacity(avail.isAvailable ? 1 : 0.45)
                }
                .padding(11)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isPinned ? Color.marker.opacity(0.55) : Color.rule.opacity(0.6), lineWidth: 0.65))
            }
        }
    }

    @ViewBuilder
    private var otherFramesList: some View {
        if otherSessions.isEmpty {
            emptyState(
                icon: "photo.on.rectangle",
                title: "No other frames in Library",
                message: "Import another photograph to pin and compare two different frames side by side with independent zoom and pan."
            )
        } else {
            Text("Pin another frame beside this photograph using an independent view. Your active edit and export remain untouched.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.silver)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(otherSessions) { other in
                let isPinned = session.pinnedProof?.id == "frame:\(other.id)"
                HStack(spacing: 12) {
                    PrintThumbnail(print: other.printView(), width: 72, height: 50, selected: isPinned)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(other.frame.name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text("\(other.filmName) · \(other.edit.outputCaption)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Color.silver)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        if isPinned {
                            session.unpinProof()
                        } else {
                            session.pinOtherFrame(other)
                            if let err = session.pinnedError {
                                alertMessage = err
                            } else {
                                dismiss()
                            }
                        }
                    } label: {
                        Label(isPinned ? "Unpin" : "Pin Frame", systemImage: isPinned ? "pin.slash" : "pin")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(isPinned ? Color.marker : .black)
                            .padding(.horizontal, 11).frame(height: 34)
                            .background(isPinned ? Color.marker.opacity(0.16) : Color.marker,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isPinned ? Color.marker.opacity(0.55) : Color.rule.opacity(0.6), lineWidth: 0.65))
            }
        }
    }

    private func tag(_ text: String, accent: Bool, warning: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(warning ? .black : (accent ? .black : Color.silver))
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(warning ? Color.orange : (accent ? Color.marker : Color.white.opacity(0.10)),
                        in: RoundedRectangle(cornerRadius: 4))
    }

    private func emptyState(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(Color.silver.opacity(0.75))
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.silver)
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
        HStack(spacing: 10) {
            Image(systemName: "star.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.marker)
            VStack(alignment: .leading, spacing: 2) {
                Text("Personal default: \(def.name)")
                    .font(.system(size: 13, weight: .semibold))
                Text("Applies only when starting a new finish. Stock defaults and existing edits stay unchanged.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.silver)
            }
            Spacer()
            Button("Clear") {
                presetStore.setPersonalDefault(id: nil)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.marker)
            .padding(.horizontal, 10).frame(height: 30)
            .background(Color.marker.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityIdentifier("preset-clear-personal-default")
        }
        .padding(10)
        .background(Color.marker.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.45), lineWidth: 0.7))
    }

    private func activePresetBanner(_ active: FinishPreset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Active in Finish · \(active.name)")
                    .font(.system(size: 13.5, weight: .semibold))
                if activePresetModified {
                    Text("Modified")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 4))
                }
                Spacer()
            }
            HStack(spacing: 8) {
                actionChip("Reload", icon: "arrow.counterclockwise") {
                    onReloadActive()
                    dismiss()
                }
                actionChip("Update", icon: "arrow.triangle.2.circlepath") {
                    onUpdateActive()
                    noticeMessage = "Updated ‘\(active.name)’. Existing saved edits and recipes remain unchanged."
                }
                actionChip("Save As…", icon: "doc.badge.plus") {
                    saveAsName = "\(active.name) Copy"
                    saveAsGroup = active.group
                    showingSaveAs = true
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule.opacity(0.75), lineWidth: 0.65))
    }

    private var topActionsRow: some View {
        HStack(spacing: 8) {
            Button {
                newName = ""
                newGroup = presetStore.groups.first ?? "General"
                selectedGroups = defaultSelectedGroups()
                selectedIndividualFields = Set(selectedGroups.flatMap(\.fields))
                customFieldsMode = false
                storePreferredOutput = false
                showingCreate.toggle()
            } label: {
                Label(showingCreate ? "Hide Create" : "New Finish Preset", systemImage: "plus.circle.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityIdentifier("preset-create-toggle")

            Button { importingFile = true } label: {
                Label("Import (.fcpreset.json)", systemImage: "square.and.arrow.down")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.65))
            }
            .accessibilityIdentifier("preset-import-button")

            Spacer()
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.marker)
            Text(text).font(.system(size: 12)).foregroundStyle(.white)
            Spacer()
            Button { self.noticeMessage = nil } label: {
                Image(systemName: "xmark").font(.caption).foregroundStyle(Color.silver)
            }
        }
        .padding(10)
        .background(Color.marker.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var groupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(["All"] + presetStore.groups, id: \.self) { grp in
                    let sel = selectedGroupFilter == grp
                    Button { selectedGroupFilter = grp } label: {
                        Text(grp)
                            .font(.system(size: 12, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? .black : Color.silver)
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(sel ? Color.marker : Color.white.opacity(0.06),
                                        in: Capsule())
                    }
                }
            }
        }
    }

    private var savedPresetsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionCaption("Finish Presets (\(filteredPresets.count))")
            if filteredPresets.isEmpty {
                Text("No finish presets saved yet. Create one from your current finish or import a portable .fcpreset.json file.")
                    .font(.subheadline)
                    .foregroundStyle(Color.silver)
                    .padding(.vertical, 12)
            } else {
                ForEach(filteredPresets) { preset in
                    presetRow(preset)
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
        let fields = effectiveCreateFields
        let untouched = ScanFieldGroup.allCases.filter { grp in
            grp.fields.allSatisfy { !fields.contains($0) }
        }.map(\.title)

        return VStack(alignment: .leading, spacing: 10) {
            SectionCaption("Create from current finish")

            HStack(spacing: 8) {
                TextField("Preset name", text: $newName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 10).frame(height: 36)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.65))
                    .accessibilityIdentifier("preset-new-name")

                TextField("Group", text: $newGroup)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 10).frame(width: 140, height: 36)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.65))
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
                                .foregroundStyle(on ? Color.marker : Color.silver)
                            Text(grp.title)
                                .font(.system(size: 12, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? .white : Color.silver)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).frame(height: 32)
                        .background(on ? Color.marker.opacity(0.14) : Color.white.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(on ? Color.marker.opacity(0.55) : Color.rule.opacity(0.65), lineWidth: 0.65))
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
                .foregroundStyle(Color.marker)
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
                                    .foregroundStyle(on ? Color.marker : Color.silver)
                                Text(ScanFieldGroup.label(for: field))
                                    .font(.system(size: 11))
                                    .foregroundStyle(on ? .white : Color.silver)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6).frame(height: 26)
                            .background(Color.white.opacity(on ? 0.09 : 0.03), in: RoundedRectangle(cornerRadius: 5))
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
                        .foregroundStyle(storePreferredOutput ? Color.marker : Color.silver)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Store optional preferred output (\(ScanOutputLabels.title(for: currentOutputID)))")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                        Text("Never applied unless explicitly checked when applying the preset.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.silver)
                    }
                }
            }

            Text("Included: \(fields.count) fields · Untouched groups: \(untouched.isEmpty ? "None" : untouched.joined(separator: ", "))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.silver)

            HStack {
                Spacer()
                Button("Cancel") { showingCreate = false }
                    .font(.system(size: 13))
                    .foregroundStyle(Color.silver)
                    .padding(.horizontal, 12).frame(height: 34)
                Button("Save Preset") {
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
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 14).frame(height: 34)
                .background(Color.marker, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityIdentifier("preset-save-confirm")
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.marker.opacity(0.45), lineWidth: 0.75))
    }

    private func presetPreviewPanel(_ preset: FinishPreset) -> some View {
        let previewFinish = preset.apply(to: entryFinish, strength: previewStrength)
        let compatible = preset.supportsOutput(currentOutputID)
        let switchableOutput = canSwitchOutput(to: preset.preferred_output)
        let previewOutput = (switchableOutput && includePreferredOutput) ? preset.preferred_output : nil
        let entryEdit = editForPreview(entryFinish, nil)
        let previewEdit = editForPreview(previewFinish, previewOutput)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Preview · \(preset.name)")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Group: \(preset.group) · \(preset.fields.count) fields · v\(preset.scan_version)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.silver)
                }
                Spacer()
                if !compatible {
                    Text("Output incompatible")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 5))
                }
            }

            // Live side-by-side Entry vs Preview thumbnails
            HStack(spacing: 10) {
                VStack(spacing: 4) {
                    PrintThumbnail(print: PrintView(frame: frame, edit: entryEdit, secondary: true), width: 150, height: 100)
                    Text("Entry finish").font(.system(size: 11)).foregroundStyle(Color.silver)
                }
                VStack(spacing: 4) {
                    PrintThumbnail(print: PrintView(frame: frame, edit: previewEdit, secondary: true), width: 150, height: 100, selected: true)
                    Text("At \(Int((previewStrength * 100).rounded()))% strength")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.marker)
                }
                Spacer(minLength: 0)
            }

            // Included & Untouched field summaries
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    Text("Included:")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.marker)
                    Text(preset.includedGroupsSummary.joined(separator: ", "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white)
                }
                HStack(alignment: .top, spacing: 6) {
                    Text("Untouched:")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.silver)
                    Text(preset.untouchedGroupsSummary.isEmpty ? "None" : preset.untouchedGroupsSummary.joined(separator: ", "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.silver)
                }
            }

            // Non-cumulative 0-100% strength slider
            VStack(spacing: 4) {
                HStack {
                    Text("Strength (relative to entry)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.silver)
                    Spacer()
                    Text("\(Int((previewStrength * 100).rounded()))%")
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.marker)
                }
                Slider(value: $previewStrength, in: 0.0...1.0, step: 0.01)
                    .accessibilityIdentifier("preset-preview-strength")
                    .accessibilityLabel("Finish preset strength")
            }

            // Optional explicit output switch opt-in (NEVER applied unless checked)
            if let pref = preset.preferred_output, switchableOutput {
                Button { includePreferredOutput.toggle() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: includePreferredOutput ? "checkmark.square.fill" : "square")
                            .foregroundStyle(includePreferredOutput ? Color.marker : Color.silver)
                        Text("Include output (switch to \(ScanOutputLabels.title(for: pref)))")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
                .accessibilityIdentifier("preset-include-output-toggle")
            }

            HStack(spacing: 8) {
                Button {
                    onApplyPreset(preset, previewStrength, switchableOutput && includePreferredOutput)
                    dismiss()
                } label: {
                    Text("Apply at \(Int((previewStrength * 100).rounded()))%")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(height: 38)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(!compatible)
                .opacity(compatible ? 1 : 0.45)
                .accessibilityIdentifier("preset-apply-button")

                Spacer()
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule.opacity(0.8), lineWidth: 0.7))
    }

    private func presetRow(_ preset: FinishPreset) -> some View {
        let isSelected = selectedPreset?.id == preset.id
        let isDefault = presetStore.personalDefaultID == preset.id
        let isActive = activePreset?.id == preset.id

        return HStack(spacing: 10) {
            Button {
                selectedPresetID = preset.id
                previewStrength = 1.0
                includePreferredOutput = false
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(preset.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        if isActive {
                            Text(activePresetModified ? "Active · Modified" : "Active")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(activePresetModified ? Color.orange : Color.marker,
                                            in: RoundedRectangle(cornerRadius: 4))
                        }
                        if isDefault {
                            Text("Personal default")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.marker)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Color.marker.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    Text("\(preset.group) · \(preset.includedGroupsSummary.joined(separator: ", "))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.silver)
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
                    .foregroundStyle(Color.silver)
                    .frame(width: 36, height: 36)
            }
        }
        .padding(10)
        .background(Color.white.opacity(isSelected ? 0.08 : 0.035), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(isSelected ? Color.marker : Color.rule.opacity(0.6), lineWidth: isSelected ? 1.1 : 0.65))
    }

    private func actionChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.6))
        }
    }
}
