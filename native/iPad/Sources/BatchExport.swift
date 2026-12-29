import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Format Extensions & Proof Choice

extension BatchExportFormat {
    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png16: return .png
        case .tiff16: return .tiff
        }
    }

    var shortTitle: String {
        switch self {
        case .jpeg: return "JPEG"
        case .png16: return "16-bit PNG"
        case .tiff16: return "16-bit TIFF"
        }
    }

    var bitDepthLabel: String {
        self == .jpeg ? "8-bit sRGB" : "16-bit sRGB"
    }
}

struct BatchNamedProofChoice: Identifiable, Hashable {
    let sessionID: String
    let frameName: String
    let proofID: String
    let proofName: String
    let stockName: String
    let outputLabel: String

    var id: String { "\(sessionID)::\(proofID)" }
    var displayTitle: String { "\(frameName) · \(proofName)" }
}

// MARK: - Batch Export Runner (Frozen Snapshots, Bounded Concurrency, Atomic Publish & Recovery)

@MainActor @Observable final class BatchExportRunner {
    var setup: BatchExportSetup
    var scope: BatchExportScope = .selection
    var destinationURL: URL?
    var items: [FrozenExportItem] = []

    private(set) var isRunning: Bool = false
    private(set) var hasStarted: Bool = false
    private(set) var currentItemID: String? = nil
    private(set) var currentFileName: String = ""
    var lastError: String? = nil
    private(set) var usedTemporaryShareFolder: Bool = false

    let darkroom: Darkroom
    let defaults: UserDefaults
    /// Strictly bounded concurrency (`1...2`) to respect iPad memory budget during full-resolution renders.
    var maxConcurrent: Int = 1

    /// Optional hooks used in automated recovery tests (left `nil` in production).
    var afterItemHook: ((Int, FrozenExportItem) async -> Void)? = nil
    var beforePublishHook: ((Int, FrozenExportItem) async throws -> Void)? = nil

    private var frozenFrames: [String: Frame] = [:]
    private var cancelRequested: Bool = false
    private var runTask: Task<Void, Never>? = nil
    private var activeTempShareFolder: URL? = nil

    init(
        setup: BatchExportSetup = BatchExportSetup(),
        darkroom: Darkroom = .shared,
        defaults: UserDefaults = .standard,
        maxConcurrent: Int = 1
    ) {
        self.setup = setup
        self.darkroom = darkroom
        self.defaults = defaults
        self.maxConcurrent = max(1, min(2, maxConcurrent))
    }

    // MARK: Counters & Status

    var completedCount: Int {
        items.filter { $0.status == .completed }.count
    }

    var skippedCount: Int {
        items.filter {
            if case .skipped = $0.status { return true }
            return false
        }.count
    }

    var failedCount: Int {
        items.filter {
            if case .failed = $0.status { return true }
            return false
        }.count
    }

    var cancelledCount: Int {
        items.filter { $0.status == .cancelled }.count
    }

    var unfinishedCount: Int {
        items.filter { !$0.status.isFinished }.count
    }

    var hasRetryableItems: Bool {
        !isRunning && hasStarted && items.contains { !$0.status.isFinished }
    }

    var progressFraction: Double {
        guard !items.isEmpty else { return 0 }
        let processed = items.filter { status in
            switch status.status {
            case .completed, .skipped, .failed: return true
            default: return false
            }
        }.count
        return Double(processed) / Double(items.count)
    }

    var publishedURLs: [URL] {
        items.flatMap(\.publishedFiles)
    }

    var hasLastSetup: Bool {
        BatchExportSetup.loadLast(from: defaults) != nil
    }

    // MARK: Repeat Last Export Setup

    /// Restores the last saved format, recipe, paired proof, naming, and collision preferences
    /// without ever reusing the previous source list or destination directory.
    @discardableResult
    func applyLastSetup() -> Bool {
        guard let saved = BatchExportSetup.loadLast(from: defaults) else { return false }
        setup = saved
        return true
    }

    func saveCurrentSetupAsLast() {
        setup.saveAsLast(to: defaults)
    }

    // MARK: Freezing Queue Items (Immutable at Queue Time)

    static func freezeSession(
        _ session: Session,
        rollName: String? = nil,
        frameNumber: Int? = nil,
        itemID: String = UUID().uuidString
    ) throws -> (FrozenExportItem, Frame) {
        let frame = session.frame
        var snapshotEdit = session.edit
        let decision = session.activeDecision
        if snapshotEdit.assisted, let decision {
            snapshotEdit.frozen = decision
        }
        let editData = try ProofCoding.encodeEdit(snapshotEdit)
        let decisionData = decision.flatMap { try? ProofCoding.encodeDecision($0) }
        let expectedSHA = BatchExportNaming.sha256Hex(of: frame.url)
        let item = FrozenExportItem(
            id: itemID,
            frameID: frame.id,
            originalURL: frame.url,
            relinkedURL: nil,
            expectedSourceSHA256: expectedSHA,
            frozenEditData: editData,
            frozenDecisionData: decisionData,
            stockName: snapshotEdit.stockName,
            outputName: snapshotEdit.outputCaption,
            rollName: rollName,
            frameNumber: frameNumber,
            proofName: nil,
            hasScan: snapshotEdit.activeScan != nil,
            isVirtualStock: snapshotEdit.virtual != nil,
            variantID: snapshotEdit.stockVariant
        )
        return (item, frame)
    }

    static func freezeNamedProof(
        frame: Frame,
        proof: NamedProof,
        rollName: String? = nil,
        frameNumber: Int? = nil,
        itemID: String = UUID().uuidString
    ) -> (FrozenExportItem, Frame) {
        let decodedEdit = try? ProofCoding.decodeEdit(proof.editData)
        let expectedSHA = BatchExportNaming.sha256Hex(of: frame.url)
        let item = FrozenExportItem(
            id: itemID,
            frameID: frame.id,
            originalURL: frame.url,
            relinkedURL: nil,
            expectedSourceSHA256: expectedSHA,
            frozenEditData: proof.editData,
            frozenDecisionData: proof.decisionData,
            stockName: decodedEdit?.stockName ?? proof.stockName,
            outputName: decodedEdit?.outputCaption ?? proof.outputLabel,
            rollName: rollName,
            frameNumber: frameNumber,
            proofName: proof.name,
            hasScan: decodedEdit.map { $0.activeScan != nil } ?? proof.hasScan,
            isVirtualStock: (decodedEdit?.virtual != nil) || (proof.virtualFingerprint != nil),
            variantID: decodedEdit?.stockVariant ?? proof.variantID
        )
        return (item, frame)
    }

    static func collectNamedProofChoices(
        library: PhotoLibrary,
        currentSession: Session? = nil,
        roll: FilmRoll? = nil
    ) -> [BatchNamedProofChoice] {
        var orderedSessions: [Session] = []
        var seen = Set<String>()
        func add(_ s: Session?) {
            guard let s, seen.insert(s.id).inserted else { return }
            orderedSessions.append(s)
        }
        add(currentSession)
        if let roll {
            for s in library.members(roll) { add(s) }
        }
        for s in library.sessions { add(s) }

        var choices: [BatchNamedProofChoice] = []
        for s in orderedSessions {
            for proof in s.historyRecord.proofs {
                choices.append(BatchNamedProofChoice(
                    sessionID: s.id,
                    frameName: s.frame.name,
                    proofID: proof.id,
                    proofName: proof.name,
                    stockName: proof.stockName,
                    outputLabel: proof.outputLabel
                ))
            }
        }
        return choices
    }

    func queue(entries: [(FrozenExportItem, Frame)]) {
        cleanupTempShareFolderIfNeeded()
        items = entries.map(\.0)
        frozenFrames = Dictionary(uniqueKeysWithValues: entries.map { ($0.0.id, $0.1) })
        hasStarted = false
        lastError = nil
        currentItemID = nil
        currentFileName = ""
        usedTemporaryShareFolder = false
    }

    func queue(items newItems: [FrozenExportItem], framesByID: [String: Frame]) {
        let entries: [(FrozenExportItem, Frame)] = newItems.compactMap { item in
            guard let frame = framesByID[item.id] ?? framesByID[item.frameID] else { return nil }
            return (item, frame)
        }
        queue(entries: entries)
    }

    func freezeScope(
        _ scope: BatchExportScope,
        library: PhotoLibrary,
        currentSession: Session? = nil,
        selectedIDs: Set<String>? = nil,
        roll: FilmRoll? = nil,
        namedProofChoice: BatchNamedProofChoice? = nil
    ) {
        self.scope = scope
        let activeRoll = roll ?? library.sheet ?? library.editorRoll ?? currentSession.flatMap { library.owner($0) }
        var entries: [(FrozenExportItem, Frame)] = []

        func rollInfo(for session: Session) -> (String?, Int?) {
            guard let owner = library.owner(session) else { return (nil, nil) }
            let number = owner.frames.firstIndex(of: session.id).map { $0 + 1 }
            return (owner.name, number)
        }

        switch scope {
        case .current:
            let primary = currentSession
                ?? library.opened
                ?? library.primaryFrameID.flatMap { library.byID[$0] }
                ?? library.sessions.first
            if let s = primary {
                let (rName, fNum) = rollInfo(for: s)
                if let frozen = try? Self.freezeSession(s, rollName: rName, frameNumber: fNum) {
                    entries.append(frozen)
                }
            }

        case .namedProof:
            let targetChoice = namedProofChoice
                ?? Self.collectNamedProofChoices(library: library, currentSession: currentSession, roll: activeRoll).first
            if let choice = targetChoice,
               let s = library.byID[choice.sessionID],
               let proof = s.historyRecord.proofs.first(where: { $0.id == choice.proofID }) {
                let (rName, fNum) = rollInfo(for: s)
                entries.append(Self.freezeNamedProof(frame: s.frame, proof: proof, rollName: rName, frameNumber: fNum))
            }

        case .selection:
            let chosenIDs = selectedIDs ?? library.selectedIDs
            let orderedSource = activeRoll.map { library.members($0) } ?? library.sessions
            var added = Set<String>()
            for s in orderedSource where chosenIDs.contains(s.id) && added.insert(s.id).inserted {
                let (rName, fNum) = rollInfo(for: s)
                if let frozen = try? Self.freezeSession(s, rollName: rName, frameNumber: fNum) {
                    entries.append(frozen)
                }
            }
            for s in library.sessions where chosenIDs.contains(s.id) && added.insert(s.id).inserted {
                let (rName, fNum) = rollInfo(for: s)
                if let frozen = try? Self.freezeSession(s, rollName: rName, frameNumber: fNum) {
                    entries.append(frozen)
                }
            }

        case .picks:
            let base = activeRoll.map { library.members($0) } ?? library.sessions
            for s in base where library.index.picks.contains(s.id) {
                let (rName, fNum) = rollInfo(for: s)
                if let frozen = try? Self.freezeSession(s, rollName: rName, frameNumber: fNum) {
                    entries.append(frozen)
                }
            }

        case .roll:
            if let targetRoll = activeRoll ?? library.rolls.first {
                for (offset, s) in library.members(targetRoll).enumerated() {
                    if let frozen = try? Self.freezeSession(s, rollName: targetRoll.name, frameNumber: offset + 1) {
                        entries.append(frozen)
                    }
                }
            }
        }

        queue(entries: entries)
    }

    // MARK: Safe Source Naming & Live Preview

    func sourceName(for item: FrozenExportItem) -> String {
        if let name = frozenFrames[item.id]?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return item.effectiveSourceURL.lastPathComponent
    }

    func previewNames(in directory: URL? = nil) -> [String: [String]] {
        let dir = directory ?? destinationURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("fc-batch-preview", isDirectory: true)
        let scoped = (directory ?? destinationURL)?.startAccessingSecurityScopedResource() ?? false
        defer {
            if scoped, let target = directory ?? destinationURL {
                target.stopAccessingSecurityScopedResource()
            }
        }
        var reserved = Set<String>()
        let originals = Set(items.flatMap { [
            $0.originalURL.standardizedFileURL.path,
            $0.effectiveSourceURL.standardizedFileURL.path,
        ] })
        var map: [String: [String]] = [:]
        for item in items {
            let suffixes: [String] = (setup.includeUnadjustedPair && item.hasScan)
                ? ["unadjusted", "finished"]
                : [""]
            var names: [String] = []
            for suf in suffixes {
                let s = BatchExportNaming.stem(
                    sourceName: sourceName(for: item),
                    rollName: item.rollName,
                    frameNumber: item.frameNumber,
                    stockName: item.stockName,
                    outputName: item.outputName,
                    proofName: item.proofName,
                    template: setup.namingTemplate,
                    suffix: suf
                )
                if let resolved = BatchExportNaming.resolveDestination(
                    in: dir,
                    stem: s,
                    fileExtension: setup.format.fileExtension,
                    includeRecipe: setup.includeRecipes,
                    collisionPolicy: setup.collisionPolicy,
                    reserved: &reserved,
                    protectedOriginalPaths: originals
                ) {
                    names.append(resolved.imageURL.lastPathComponent)
                    if let sidecar = resolved.sidecarURL {
                        names.append(sidecar.lastPathComponent)
                    }
                } else {
                    names.append("(Skip existing: \(s).\(setup.format.fileExtension))")
                }
            }
            map[item.id] = names
        }
        return map
    }

    // MARK: Relink Failed Original

    /// Updates a missing or identity-changed item's source file URL for retry
    /// without altering its frozen edit, frozen decision, or expected SHA-256.
    func relink(itemID: String, to url: URL) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].relinkedURL = url
        items[idx].status = .pending
        items[idx].statusDetail = "Relinked to \(url.lastPathComponent) — tap Retry unfinished"
    }

    // MARK: Execution, Bounded Concurrency, Cancellation & Retry

    func startInBackground(to directory: URL? = nil, retryOnlyUnfinished: Bool = false) {
        guard !isRunning else { return }
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeBatch(to: directory, retryOnlyUnfinished: retryOnlyUnfinished)
        }
    }

    func run(to directory: URL? = nil, retryOnlyUnfinished: Bool = false) async {
        guard !isRunning else { return }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeBatch(to: directory, retryOnlyUnfinished: retryOnlyUnfinished)
        }
        runTask = task
        await task.value
    }

    func cancel() {
        cancelRequested = true
        runTask?.cancel()
    }

    func cleanupTempShareFolderIfNeeded() {
        guard let temp = activeTempShareFolder else { return }
        try? FileManager.default.removeItem(at: temp)
        activeTempShareFolder = nil
        usedTemporaryShareFolder = false
    }

    private func executeBatch(to explicitDirectory: URL?, retryOnlyUnfinished: Bool) async {
        guard !items.isEmpty else { return }
        lastError = nil
        cancelRequested = false
        isRunning = true
        hasStarted = true
        defer {
            isRunning = false
            currentItemID = nil
            currentFileName = ""
            runTask = nil
        }

        // Persist export preferences (never source list or destination folder) for "Repeat last export setup".
        saveCurrentSetupAsLast()

        let fm = FileManager.default
        let destDir: URL
        if let target = explicitDirectory ?? destinationURL {
            destDir = target
            usedTemporaryShareFolder = false
        } else if retryOnlyUnfinished, let existingTemp = activeTempShareFolder, fm.fileExists(atPath: existingTemp.path) {
            destDir = existingTemp
            usedTemporaryShareFolder = true
        } else {
            cleanupTempShareFolderIfNeeded()
            let folder = fm.temporaryDirectory.appendingPathComponent("fc-batch-share-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                lastError = "Could not prepare export folder: \(error.localizedDescription)"
                return
            }
            activeTempShareFolder = folder
            destDir = folder
            usedTemporaryShareFolder = true
        }

        let destScoped = destDir.startAccessingSecurityScopedResource()
        defer {
            if destScoped { destDir.stopAccessingSecurityScopedResource() }
        }

        if !retryOnlyUnfinished {
            for i in items.indices {
                items[i].status = .pending
                items[i].statusDetail = ""
                items[i].publishedFiles = []
            }
        } else {
            for i in items.indices where !items[i].status.isFinished {
                items[i].status = .pending
                if items[i].relinkedURL == nil {
                    items[i].statusDetail = ""
                }
                items[i].publishedFiles = []
            }
        }

        let indicesToProcess = items.indices.filter { !items[$0].status.isFinished }
        guard !indicesToProcess.isEmpty else { return }

        var reservedPaths = Set(
            items.filter { $0.status.isFinished }
                .flatMap(\.publishedFiles)
                .map { $0.standardizedFileURL.path }
        )
        let protectedOriginalPaths = Set(items.flatMap { [
            $0.originalURL.standardizedFileURL.path,
            $0.effectiveSourceURL.standardizedFileURL.path,
        ] })

        let limit = max(1, min(2, maxConcurrent))
        if limit == 1 {
            for pos in indicesToProcess.indices {
                let idx = indicesToProcess[pos]
                if cancelRequested || Task.isCancelled {
                    markRemainingCancelled(indicesToProcess[pos...])
                    break
                }
                let wasCancelled = await processSingleItem(
                    at: idx,
                    destDir: destDir,
                    reservedPaths: &reservedPaths,
                    protectedOriginalPaths: protectedOriginalPaths
                )
                if wasCancelled || cancelRequested || Task.isCancelled {
                    if pos + 1 < indicesToProcess.count {
                        markRemainingCancelled(indicesToProcess[(pos + 1)...])
                    }
                    break
                }
            }
        } else {
            // Bounded concurrent dispatch (max 2 on iPad) with MainActor-serialized path reservation.
            var cursor = 0
            var activeCount = 0
            await withTaskGroup(of: (Int, Bool).self) { group in
                @MainActor func launchNext() {
                    while activeCount < limit && cursor < indicesToProcess.count && !cancelRequested && !Task.isCancelled {
                        let idx = indicesToProcess[cursor]
                        cursor += 1
                        activeCount += 1
                        // Reserve paths synchronously on MainActor via preflight + reservation before parallel encode.
                        let planned = prepareAndReserveItem(
                            at: idx,
                            destDir: destDir,
                            reservedPaths: &reservedPaths,
                            protectedOriginalPaths: protectedOriginalPaths
                        )
                        guard let plan = planned else {
                            activeCount -= 1
                            continue
                        }
                        group.addTask { @MainActor [weak self] in
                            guard let self else { return (idx, true) }
                            let cancelled = await self.renderAndPublishPrepared(
                                plan,
                                destDir: destDir
                            )
                            return (idx, cancelled)
                        }
                    }
                }

                launchNext()
                while let (_, cancelled) = await group.next() {
                    activeCount -= 1
                    if cancelled || cancelRequested || Task.isCancelled {
                        group.cancelAll()
                        if cursor < indicesToProcess.count {
                            markRemainingCancelled(indicesToProcess[cursor...])
                            cursor = indicesToProcess.count
                        }
                    } else {
                        launchNext()
                    }
                }
            }
            // Release reservations for any items that failed or cancelled.
            for idx in indicesToProcess where !items[idx].status.isFinished {
                for url in items[idx].publishedFiles {
                    reservedPaths.remove(url.standardizedFileURL.path)
                }
            }
        }
    }

    private func markRemainingCancelled(_ remaining: ArraySlice<Int>) {
        for idx in remaining where !items[idx].status.isFinished {
            items[idx].status = .cancelled
            items[idx].statusDetail = "Cancelled — tap Retry unfinished to resume"
        }
    }

    private struct PlannedVariant {
        let edit: Edit
        let finalImage: URL
        let finalSidecar: URL?
        let tempImage: URL
        let tempSidecar: URL?
    }

    private struct PreparedItemPlan {
        let index: Int
        let frame: Frame
        let sourceURL: URL
        let variants: [PlannedVariant]
        let reservedKeys: [String]
    }

    private func failItem(_ index: Int, kind: BatchExportFailureKind, message: String) {
        items[index].status = .failed(kind: kind, message: message)
        items[index].statusDetail = message
    }

    private func processSingleItem(
        at index: Int,
        destDir: URL,
        reservedPaths: inout Set<String>,
        protectedOriginalPaths: Set<String>
    ) async -> Bool {
        if cancelRequested || Task.isCancelled {
            items[index].status = .cancelled
            items[index].statusDetail = "Cancelled — tap Retry unfinished to resume"
            return true
        }

        let item = items[index]
        items[index].status = .running
        items[index].statusDetail = "Checking source…"
        currentItemID = item.id
        currentFileName = sourceName(for: item)

        let sourceURL = item.effectiveSourceURL
        let srcScoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if srcScoped { sourceURL.stopAccessingSecurityScopedResource() }
        }

        // Pre-flight check 1 & 2 (off-main SHA-256 verification)
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            failItem(index, kind: .missingOriginal,
                     message: "Original file ‘\(sourceURL.lastPathComponent)’ is missing or unreachable. Relink the original file before retrying.")
            return false
        }

        let actualSHA = await Task.detached(priority: .userInitiated) {
            BatchExportNaming.sha256Hex(of: sourceURL)
        }.value

        if cancelRequested || Task.isCancelled {
            items[index].status = .cancelled
            items[index].statusDetail = "Cancelled — tap Retry unfinished to resume"
            return true
        }

        guard let actualSHA else {
            failItem(index, kind: .missingOriginal,
                     message: "Could not read original file ‘\(sourceURL.lastPathComponent)’. Relink the original file before retrying.")
            return false
        }
        if let expectedSHA = item.expectedSourceSHA256, actualSHA != expectedSHA {
            failItem(index, kind: .sourceIdentityChanged,
                     message: "Original file changed since queuing — relink the original file before retrying.")
            return false
        }
        if item.expectedSourceSHA256 == nil,
           let frozenFrame = frozenFrames[item.id],
           frozenFrame.id.count == 64,
           frozenFrame.id.allSatisfy(\.isHexDigit),
           actualSHA != frozenFrame.id {
            failItem(index, kind: .sourceIdentityChanged,
                     message: "Relinked file does not match the original photograph — choose the matching original before retrying.")
            return false
        }

        guard let plan = validateStockDestinationAndReserve(
            at: index,
            sourceURL: sourceURL,
            destDir: destDir,
            reservedPaths: &reservedPaths,
            protectedOriginalPaths: protectedOriginalPaths
        ) else {
            return false
        }

        let cancelled = await renderAndPublishPrepared(plan, destDir: destDir)
        if !items[index].status.isFinished {
            for key in plan.reservedKeys { reservedPaths.remove(key) }
        }
        return cancelled
    }

    private func prepareAndReserveItem(
        at index: Int,
        destDir: URL,
        reservedPaths: inout Set<String>,
        protectedOriginalPaths: Set<String>
    ) -> PreparedItemPlan? {
        let item = items[index]
        items[index].status = .running
        items[index].statusDetail = "Checking source…"
        currentItemID = item.id
        currentFileName = sourceName(for: item)

        let sourceURL = item.effectiveSourceURL
        let srcScoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if srcScoped { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            failItem(index, kind: .missingOriginal,
                     message: "Original file ‘\(sourceURL.lastPathComponent)’ is missing or unreachable. Relink the original file before retrying.")
            return nil
        }
        guard let actualSHA = BatchExportNaming.sha256Hex(of: sourceURL) else {
            failItem(index, kind: .missingOriginal,
                     message: "Could not read original file ‘\(sourceURL.lastPathComponent)’. Relink the original file before retrying.")
            return nil
        }
        if let expectedSHA = item.expectedSourceSHA256, actualSHA != expectedSHA {
            failItem(index, kind: .sourceIdentityChanged,
                     message: "Original file changed since queuing — relink the original file before retrying.")
            return nil
        }
        if item.expectedSourceSHA256 == nil,
           let frozenFrame = frozenFrames[item.id],
           frozenFrame.id.count == 64,
           frozenFrame.id.allSatisfy(\.isHexDigit),
           actualSHA != frozenFrame.id {
            failItem(index, kind: .sourceIdentityChanged,
                     message: "Relinked file does not match the original photograph — choose the matching original before retrying.")
            return nil
        }

        return validateStockDestinationAndReserve(
            at: index,
            sourceURL: sourceURL,
            destDir: destDir,
            reservedPaths: &reservedPaths,
            protectedOriginalPaths: protectedOriginalPaths
        )
    }

    private func validateStockDestinationAndReserve(
        at index: Int,
        sourceURL: URL,
        destDir: URL,
        reservedPaths: inout Set<String>,
        protectedOriginalPaths: Set<String>
    ) -> PreparedItemPlan? {
        let item = items[index]
        let fm = FileManager.default

        // Pre-flight check 3: Frozen frame, edit & stock pack / variant availability
        guard var exportFrame = frozenFrames[item.id] else {
            failItem(index, kind: .missingOriginal,
                     message: "Frozen photograph metadata is missing for ‘\(item.frameID)’.")
            return nil
        }

        let decodedEdit: Edit
        do {
            decodedEdit = try ProofCoding.decodeEdit(item.frozenEditData)
        } catch {
            failItem(index, kind: .renderFailed,
                     message: "Could not decode frozen edit snapshot: \(error.localizedDescription)")
            return nil
        }

        guard Catalog.shared.stocks.indices.contains(decodedEdit.index) else {
            failItem(index, kind: .unavailableStockPack,
                     message: "Required film stock ‘\(item.stockName)’ is unavailable in this installation.")
            return nil
        }
        let stock = Catalog.shared.stocks[decodedEdit.index]
        if let variantID = item.variantID ?? decodedEdit.stockVariant {
            let matchedVariant = stock.variants?.first(where: { $0.id == variantID })
            let fcvURL = Catalog.folder.appendingPathComponent(variantID + ".fcv")
            guard let matchedVariant, fm.fileExists(atPath: fcvURL.path) else {
                failItem(index, kind: .unavailableStockPack,
                         message: "Required stock variant pack ‘\(variantID)’ is unavailable in this installation.")
                return nil
            }
            if matchedVariant.isHighlightRecovery {
                let fcpURL = Catalog.folder.appendingPathComponent(stock.id + ".fcp")
                guard fm.fileExists(atPath: fcpURL.path) else {
                    failItem(index, kind: .unavailableStockPack,
                             message: "Required stock pack ‘\(stock.name)’ is unavailable in this installation.")
                    return nil
                }
            }
        } else {
            let fcpURL = Catalog.folder.appendingPathComponent(stock.id + ".fcp")
            guard fm.fileExists(atPath: fcpURL.path) else {
                failItem(index, kind: .unavailableStockPack,
                         message: "Required stock pack ‘\(stock.name)’ is unavailable in this installation.")
                return nil
            }
        }
        if let virtual = decodedEdit.virtual, !virtual.valid(for: stock) {
            failItem(index, kind: .unavailableStockPack,
                     message: "Virtual stock ‘\(virtual.name)’ is incompatible or unavailable in this installation.")
            return nil
        }
        if let paper = decodedEdit.paper, Catalog.shared.paperModels[paper] == nil {
            failItem(index, kind: .unavailableStockPack,
                     message: "Output ‘\(paper)’ is unavailable in this installation.")
            return nil
        }

        // Pre-flight check 4: Destination folder exists and is writable
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: destDir.path, isDirectory: &isDir), isDir.boolValue else {
            failItem(index, kind: .permissionDenied,
                     message: "Destination folder is unavailable or was removed.")
            return nil
        }
        guard fm.isWritableFile(atPath: destDir.path) else {
            failItem(index, kind: .permissionDenied,
                     message: "Folder access permission was denied or lost.")
            return nil
        }

        // Apply relinked URL (if any) and frozen Lab Tech decision to export snapshot
        if exportFrame.url.standardizedFileURL != sourceURL.standardizedFileURL {
            exportFrame.externalURL = sourceURL
            if exportFrame.raw {
                let profile = CameraExposure.profile(sourceURL)
                exportFrame.cameraEV = profile.legacyEV
                exportFrame.cameraCurve = profile.curve
            }
        }
        var baseEdit = decodedEdit
        if baseEdit.assisted, let decData = item.frozenDecisionData,
           let frozenDec = try? ProofCoding.decodeDecision(decData) {
            baseEdit.frozen = frozenDec
        }

        // Resolve output variants (single or paired unadjusted + finished)
        let variantSpecs: [(suffix: String, edit: Edit)]
        if setup.includeUnadjustedPair && baseEdit.activeScan != nil {
            var unadjusted = baseEdit
            unadjusted.scan = nil
            unadjusted.scans = [:]
            variantSpecs = [("unadjusted", unadjusted), ("finished", baseEdit)]
        } else {
            variantSpecs = [("", baseEdit)]
        }

        var planned: [PlannedVariant] = []
        var reservedKeys: [String] = []
        let srcName = sourceName(for: item)
        for spec in variantSpecs {
            let s = BatchExportNaming.stem(
                sourceName: srcName,
                rollName: item.rollName,
                frameNumber: item.frameNumber,
                stockName: item.stockName,
                outputName: item.outputName,
                proofName: item.proofName,
                template: setup.namingTemplate,
                suffix: spec.suffix
            )
            guard let resolved = BatchExportNaming.resolveDestination(
                in: destDir,
                stem: s,
                fileExtension: setup.format.fileExtension,
                includeRecipe: setup.includeRecipes,
                collisionPolicy: setup.collisionPolicy,
                reserved: &reservedPaths,
                protectedOriginalPaths: protectedOriginalPaths
            ) else {
                for key in reservedKeys { reservedPaths.remove(key) }
                items[index].status = .skipped(reason: "File already exists")
                items[index].statusDetail = "Skipped existing \(s).\(setup.format.fileExtension)"
                return nil
            }
            reservedKeys.append(resolved.imageURL.path)
            if let side = resolved.sidecarURL { reservedKeys.append(side.path) }
            let token = String(UUID().uuidString.prefix(8))
            let tempImg = BatchExportAtomicPublisher.tempURL(for: resolved.imageURL, token: token)
            let tempSide = resolved.sidecarURL.map { BatchExportAtomicPublisher.tempURL(for: $0, token: token) }
            planned.append(PlannedVariant(
                edit: spec.edit,
                finalImage: resolved.imageURL,
                finalSidecar: resolved.sidecarURL,
                tempImage: tempImg,
                tempSidecar: tempSide
            ))
        }

        return PreparedItemPlan(
            index: index,
            frame: exportFrame,
            sourceURL: sourceURL,
            variants: planned,
            reservedKeys: reservedKeys
        )
    }

    private func renderAndPublishPrepared(_ plan: PreparedItemPlan, destDir: URL) async -> Bool {
        let index = plan.index
        let fm = FileManager.default
        let srcScoped = plan.sourceURL.startAccessingSecurityScopedResource()
        defer {
            if srcScoped { plan.sourceURL.stopAccessingSecurityScopedResource() }
            for v in plan.variants {
                if fm.fileExists(atPath: v.tempImage.path) { try? fm.removeItem(at: v.tempImage) }
                if let ts = v.tempSidecar, fm.fileExists(atPath: ts.path) { try? fm.removeItem(at: ts) }
            }
        }

        let format = setup.format
        let includeRecipes = setup.includeRecipes

        do {
            for v in plan.variants {
                if cancelRequested || Task.isCancelled { throw CancellationError() }
                currentItemID = items[index].id
                currentFileName = v.finalImage.lastPathComponent
                items[index].statusDetail = "Developing \(v.finalImage.lastPathComponent)…"

                let decision = try await darkroom.resolve(plan.frame, v.edit)
                let stock = plan.frame.stocks[v.edit.index]
                let ol = v.edit.oneLight == true
                // Read working metadata BEFORE native decode so sidecars never hold a RAW decode beside a native print.
                let meta: (Double, [Double]?)? = includeRecipes
                    ? try await darkroom.workingMeta(plan.frame, v.edit)
                    : nil

                if cancelRequested || Task.isCancelled { throw CancellationError() }

                let rawImage = try await darkroom.develop(plan.frame, v.edit, resolution: .native)
                if cancelRequested || Task.isCancelled { throw CancellationError() }

                let image = ExportMetadata.resizeCGImage(rawImage, maxEdge: setup.exportOptions.clampedEdge)
                try await Self.writeImage(image, to: v.tempImage, format: format, destDir: destDir,
                                          sourceURL: plan.sourceURL, options: setup.exportOptions)
                await darkroom.trimNativeScratch()

                if cancelRequested || Task.isCancelled { throw CancellationError() }

                if includeRecipes, let tempSidecar = v.tempSidecar {
                    let (anchor, wb) = meta ?? (plan.frame.anchor, nil)
                    let sceneWB = (!ol && stock.usesLabTiming && plan.frame.raw) ? wb : nil
                    let recipe = Recipe(plan.frame, edit: v.edit, decision: decision, anchor: anchor, sceneWB: sceneWB)
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    let data = try encoder.encode(recipe)
                    try data.write(to: tempSidecar, options: [])
                }
            }

            if let beforePublishHook {
                try await beforePublishHook(index, items[index])
            }
            if cancelRequested || Task.isCancelled { throw CancellationError() }

            // Atomically validate and publish every requested variant for this item.
            // If a second variant fails to publish, roll back already-published files for this item.
            var published: [URL] = []
            do {
                for v in plan.variants {
                    try BatchExportAtomicPublisher.validateAndPublish(
                        tempImage: v.tempImage,
                        finalImage: v.finalImage,
                        tempSidecar: v.tempSidecar,
                        finalSidecar: v.finalSidecar,
                        includeRecipe: includeRecipes
                    )
                    published.append(v.finalImage)
                    if includeRecipes, let sidecar = v.finalSidecar {
                        published.append(sidecar)
                    }
                }
            } catch {
                for url in published { try? fm.removeItem(at: url) }
                throw error
            }

            items[index].publishedFiles = published
            items[index].status = .completed
            items[index].statusDetail = published.map(\.lastPathComponent).joined(separator: " · ")

            if let afterItemHook {
                await afterItemHook(index, items[index])
            }
            return cancelRequested || Task.isCancelled
        } catch is CancellationError {
            items[index].status = .cancelled
            items[index].statusDetail = "Cancelled — tap Retry unfinished to resume"
            return true
        } catch {
            let (kind, message) = BatchExportNaming.classifyError(error)
            failItem(index, kind: kind, message: message)
            return false
        }
    }

    private static func writeImage(
        _ image: CGImage,
        to tempURL: URL,
        format: BatchExportFormat,
        destDir: URL,
        sourceURL: URL? = nil,
        options exportOptions: ExportOptions = ExportOptions()
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            // Probe writability with a zero-byte write first so permission or disk-full errors
            // produce structured Cocoa/POSIX error codes for accurate recovery classification.
            try Data().write(to: tempURL, options: [])
            try autoreleasepool {
                guard let dst = CGImageDestinationCreateWithURL(tempURL as CFURL, format.utType.identifier as CFString, 1, nil) else {
                    throw NSError(
                        domain: "FilmComputer.BatchExport",
                        code: 10,
                        userInfo: [NSLocalizedDescriptionKey: "Could not create export file \(tempURL.lastPathComponent)."]
                    )
                }
                let options = ExportMetadata.destinationProperties(
                    from: sourceURL,
                    outputWidth: image.width,
                    outputHeight: image.height,
                    isJPEG: format == .jpeg,
                    jpegQuality: exportOptions.clampedQuality,
                    preserveMetadata: exportOptions.preserveMetadata
                )
                CGImageDestinationAddImage(dst, image, options as CFDictionary)
                guard CGImageDestinationFinalize(dst) else {
                    if let vals = try? destDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
                       let avail = vals.volumeAvailableCapacityForImportantUsage, avail < 4 * 1024 * 1024 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC), userInfo: nil)
                    }
                    if !FileManager.default.isWritableFile(atPath: destDir.path) {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES), userInfo: nil)
                    }
                    throw NSError(
                        domain: "FilmComputer.BatchExport",
                        code: 11,
                        userInfo: [NSLocalizedDescriptionKey: "Could not finalize export image. Check available disk space."]
                    )
                }
            }
        }.value
    }
}

// MARK: - iPad Batch Export Sheet UI

struct BatchExportSheet: View {
    @Environment(PhotoLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable

    let initialScope: BatchExportScope
    let currentSession: Session?
    let currentRoll: FilmRoll?
    let applyLastSetup: Bool

    @State private var runner = BatchExportRunner()
    @State private var selectedScope: BatchExportScope
    @State private var selectedProofChoiceID: String? = nil
    @State private var selectedRollID: String? = nil
    @State private var pickingDestinationFolder = false
    @State private var relinkingItemID: String? = nil
    @State private var showingShareSheet = false
    @State private var shareURLs: [URL] = []
    @State private var setupAppliedNotice: String? = nil

    init(
        initialScope: BatchExportScope = .selection,
        currentSession: Session? = nil,
        currentRoll: FilmRoll? = nil,
        applyLastSetup: Bool = false
    ) {
        self.initialScope = initialScope
        self.currentSession = currentSession
        self.currentRoll = currentRoll
        self.applyLastSetup = applyLastSetup
        _selectedScope = State(initialValue: initialScope)
        _selectedRollID = State(initialValue: currentRoll?.id)
    }

    private var activeRoll: FilmRoll? {
        if let id = selectedRollID, let found = library.rolls.first(where: { $0.id == id }) {
            return found
        }
        return currentRoll ?? library.sheet ?? library.editorRoll ?? currentSession.flatMap { library.owner($0) } ?? library.rolls.first
    }

    private var proofChoices: [BatchNamedProofChoice] {
        BatchExportRunner.collectNamedProofChoices(
            library: library,
            currentSession: currentSession,
            roll: activeRoll
        )
    }

    private var activeProofChoice: BatchNamedProofChoice? {
        if let id = selectedProofChoiceID, let found = proofChoices.first(where: { $0.id == id }) {
            return found
        }
        return proofChoices.first
    }

    private var controlsLocked: Bool {
        runner.isRunning || runner.hasRetryableItems
    }

    var body: some View {
        let p = OpticalPalette(lightTable: lightTable)
        let previews = runner.previewNames(in: runner.destinationURL)
        let content = AnyView(
            VStack(spacing: 0) {
                AnyView(headerBar)
                OpticalHairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        OpticalLedger(items: [
                            OpticalLedgerItem(label: "QUEUE ITEMS", value: "\(runner.items.count) \(runner.items.count == 1 ? "FRAME" : "FRAMES")"),
                            OpticalLedgerItem(label: "OUTPUT FORMAT", value: runner.setup.format.shortTitle.uppercased()),
                            OpticalLedgerItem(label: "SIDECAR RECIPES", value: runner.setup.includeRecipes ? ".FILM.JSON" : "IMAGES ONLY", tint: runner.setup.includeRecipes ? p.coral : nil),
                        ])
                        if let notice = setupAppliedNotice {
                            noticeBanner(notice)
                        }
                        if let err = runner.lastError {
                            errorBanner(err)
                        }
                        AnyView(scopeSection)
                        AnyView(destinationSection)
                        AnyView(formatAndOptionsSection)
                        AnyView(namingAndCollisionSection)
                        if runner.isRunning || runner.hasStarted {
                            AnyView(progressSection)
                        }
                        AnyView(previewAndQueueSection(previews: previews))
                    }
                    .padding(20)
                }
                OpticalHairline()
                AnyView(footerBar)
            }
            .background(p.bg)
            .foregroundStyle(p.ink)
            .preferredColorScheme(lightTable ? .light : .dark)
            .tint(p.coral)
            .buttonStyle(.plain)
            .interactiveDismissDisabled(runner.isRunning)
        )
        return content
        .onAppear {
            if applyLastSetup && runner.applyLastSetup() {
                setupAppliedNotice = "Loaded last export setup (choose destination folder or Share)."
            }
            if selectedProofChoiceID == nil {
                selectedProofChoiceID = proofChoices.first?.id
            }
            if selectedRollID == nil {
                selectedRollID = activeRoll?.id
            }
            refreshFrozenQueue()
        }
        .onChange(of: selectedScope) { _, _ in
            guard !controlsLocked else { return }
            refreshFrozenQueue()
        }
        .onChange(of: selectedProofChoiceID) { _, _ in
            guard !controlsLocked && selectedScope == .namedProof else { return }
            refreshFrozenQueue()
        }
        .onChange(of: selectedRollID) { _, _ in
            guard !controlsLocked && (selectedScope == .roll || selectedScope == .picks) else { return }
            refreshFrozenQueue()
        }
        .onDisappear {
            if !runner.isRunning {
                runner.cleanupTempShareFolderIfNeeded()
            }
        }
        .sheet(isPresented: $showingShareSheet) {
            BatchExportActivitySheet(
                urls: shareURLs,
                cleanupDirectoryOnComplete: false
            )
        }
    }

    private func refreshFrozenQueue() {
        runner.freezeScope(
            selectedScope,
            library: library,
            currentSession: currentSession,
            selectedIDs: library.selectedIDs,
            roll: activeRoll,
            namedProofChoice: activeProofChoice
        )
    }

    // MARK: Header

    private var headerBar: some View {
        let p = OpticalPalette(lightTable: lightTable)
        return VStack(alignment: .leading, spacing: 8) {
            OpticalSectionHeader(title: "PRINT ORDER · BATCH EXPORT", detail: "FROZEN QUEUE")
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Batch Export")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(p.ink)
                    Text("\(runner.items.count) \(runner.items.count == 1 ? "item" : "items") · \(runner.setup.format.title) · \(runner.setup.includeRecipes ? "Recipes on" : "Images only")")
                        .font(.caption.monospaced())
                        .foregroundStyle(p.inkSecondary)
                }
                Spacer(minLength: 8)
                if runner.hasLastSetup {
                    Button {
                        if runner.applyLastSetup() {
                            setupAppliedNotice = "Applied last export setup (source list and folder unchanged)."
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise").font(.caption)
                            Text("Repeat last setup").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(p.coral)
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(p.coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.coral.opacity(0.45), lineWidth: 0.75))
                    }
                    .disabled(controlsLocked)
                    .opacity(controlsLocked ? 0.45 : 1)
                    .accessibilityIdentifier("batch-export-repeat-last")
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(p.inkSecondary)
                        .frame(width: 36, height: 36)
                        .background(p.surface, in: Circle())
                        .overlay(Circle().strokeBorder(p.line, lineWidth: 0.7))
                }
                .disabled(runner.isRunning)
                .opacity(runner.isRunning ? 0.35 : 1)
                .accessibilityLabel("Close Batch Export")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(p.rail)
    }

    // MARK: Scope Section

    private var scopeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionCaption("Scope")
                Spacer()
                Text("\(runner.items.count) \(runner.items.count == 1 ? "frame" : "frames")")
                    .font(.caption.monospaced())
                    .foregroundStyle(runner.items.isEmpty ? Color.silver : Color.marker)
            }
            Picker("Export scope", selection: $selectedScope) {
                ForEach(BatchExportScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)
            .disabled(controlsLocked)
            .accessibilityIdentifier("batch-export-scope")

            if selectedScope == .namedProof {
                if proofChoices.isEmpty {
                    Text("No saved Named Proofs yet. Save a proof in Proofs & History to export it here.")
                        .font(.caption)
                        .foregroundStyle(Color.silver)
                } else {
                    Menu {
                        ForEach(proofChoices) { choice in
                            Button {
                                selectedProofChoiceID = choice.id
                            } label: {
                                if choice.id == activeProofChoice?.id {
                                    Label("\(choice.displayTitle) (\(choice.stockName))", systemImage: "checkmark")
                                } else {
                                    Text("\(choice.displayTitle) (\(choice.stockName))")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(Color.marker)
                            Text(activeProofChoice?.displayTitle ?? "Select named proof")
                                .font(.subheadline.weight(.medium)).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(Color.silver)
                        }
                        .padding(.horizontal, 12).frame(height: 40)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.75))
                    }
                    .disabled(controlsLocked)
                    .accessibilityIdentifier("batch-export-proof-picker")
                }
            }

            if selectedScope == .roll && library.rolls.count > 1 {
                Menu {
                    ForEach(library.rolls) { roll in
                        Button {
                            selectedRollID = roll.id
                        } label: {
                            if roll.id == activeRoll?.id {
                                Label("\(roll.name) (\(roll.frames.count))", systemImage: "checkmark")
                            } else {
                                Text("\(roll.name) (\(roll.frames.count))")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "film").font(.caption).foregroundStyle(Color.marker)
                        Text(activeRoll.map { "\($0.name) · \($0.frames.count) frames" } ?? "Choose roll")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(Color.silver)
                    }
                    .padding(.horizontal, 12).frame(height: 40)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.75))
                }
                .disabled(controlsLocked)
                .accessibilityIdentifier("batch-export-roll-picker")
            }

            if runner.hasRetryableItems {
                HStack {
                    Text("Queue is frozen for retry so later edits cannot alter queued frames.")
                        .font(.caption)
                        .foregroundStyle(Color.silver)
                    Spacer()
                    Button("New batch") {
                        refreshFrozenQueue()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.marker)
                }
            }
        }
    }

    // MARK: Destination Section (Files Folder + Share Sheet)

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionCaption("Destination")
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    if let folder = runner.destinationURL {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill").foregroundStyle(Color.marker)
                            Text(folder.lastPathComponent)
                                .font(.subheadline.weight(.medium)).lineLimit(1)
                        }
                        Text("Files folder · writes atomically, never overwrites originals")
                            .font(.caption).foregroundStyle(Color.silver)
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(Color.silver)
                            Text("Share sheet delivery")
                                .font(.subheadline.weight(.medium))
                        }
                        Text("Choose a Files folder for direct saving, or export directly to Share.")
                            .font(.caption).foregroundStyle(Color.silver)
                    }
                }
                Spacer(minLength: 8)
                if runner.destinationURL != nil && !runner.isRunning {
                    Button {
                        runner.destinationURL = nil
                    } label: {
                        Text("Clear")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.silver)
                            .padding(.horizontal, 8).frame(height: 36)
                    }
                }
                Button {
                    pickingDestinationFolder = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.badge.plus")
                        Text(runner.destinationURL == nil ? "Choose folder…" : "Change…")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.75))
                }
                .disabled(runner.isRunning)
                .accessibilityIdentifier("batch-export-choose-folder")
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.5))
        }
        .fileImporter(
            isPresented: $pickingDestinationFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    runner.destinationURL = url
                    runner.lastError = nil
                }
            case .failure(let error):
                runner.lastError = error.localizedDescription
            }
        }
    }

    // MARK: Format, Recipes & Paired Proof Options

    private var formatAndOptionsSection: some View {
        @Bindable var runner = runner
        return VStack(alignment: .leading, spacing: 12) {
            SectionCaption("Format & Delivery")
            HStack(spacing: 0) {
                ForEach(BatchExportFormat.allCases) { fmt in
                    PanelOption(
                        title: fmt.shortTitle,
                        selected: runner.setup.format == fmt,
                        detail: fmt.bitDepthLabel
                    ) {
                        runner.setup.format = fmt
                    }
                    .accessibilityIdentifier("batch-format-\(fmt.rawValue)")
                }
            }
            .disabled(controlsLocked)

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Text("Long edge").font(.subheadline.weight(.medium))
                    Spacer()
                    Menu {
                        ForEach(ExportOptions.edgePresets, id: \.self) { edge in
                            Button(ExportOptions.edgeLabel(edge)) { runner.setup.outputEdge = edge }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(ExportOptions.edgeLabel(runner.setup.outputEdge))
                                .font(.subheadline.monospaced())
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .foregroundStyle(Color.marker)
                    }
                }

                if runner.setup.format == .jpeg {
                    Divider().overlay(Color.rule)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("JPEG quality").font(.subheadline.weight(.medium))
                            Spacer()
                            Text("\(runner.setup.jpegQuality)%").font(.caption.monospacedDigit()).foregroundStyle(Color.marker)
                        }
                        CalibratedScale(
                            value: Double(runner.setup.jpegQuality),
                            range: 60...100,
                            defaultValue: 96,
                            step: 1,
                            majorCount: 4,
                            minorPerMajor: 5,
                            height: 36,
                            onPreview: { runner.setup.jpegQuality = Int($0.rounded()) },
                            onCommit: {},
                            onCancel: {}
                        )
                    }
                }

                Divider().overlay(Color.rule)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Preserve EXIF metadata")
                            .font(.subheadline.weight(.medium))
                        Text("Keep capture date, camera, lens and GPS in exported prints")
                            .font(.caption).foregroundStyle(Color.silver)
                    }
                    Spacer()
                    PanelSwitch(label: "Preserve EXIF metadata", enabled: $runner.setup.preserveMetadata)
                }

                Divider().overlay(Color.rule)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include .film.json recipes")
                            .font(.subheadline.weight(.medium))
                        Text(runner.setup.includeRecipes
                             ? "Writes matching .film.json sidecar beside each exported image"
                             : "Disabled — writes images only (zero sidecar files)")
                            .font(.caption).foregroundStyle(Color.silver)
                    }
                    Spacer()
                    PanelSwitch(label: "Include recipes", enabled: $runner.setup.includeRecipes)
                }

                Divider().overlay(Color.rule)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Paired unadjusted + finished proof")
                            .font(.subheadline.weight(.medium))
                        Text("For frames with Finish edits, export both -unadjusted (v1) and -finished (v2)")
                            .font(.caption).foregroundStyle(Color.silver)
                    }
                    Spacer()
                    PanelSwitch(label: "Paired unadjusted and finished", enabled: $runner.setup.includeUnadjustedPair)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.5))
            .disabled(controlsLocked)
            .opacity(controlsLocked ? 0.65 : 1)
        }
    }

    // MARK: Naming & Collision Policy

    private var namingAndCollisionSection: some View {
        @Bindable var runner = runner
        let tokens = ["{source}", "{roll}", "{frame}", "{stock}", "{output}", "{proof}"]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionCaption("Naming & Collisions")
                Spacer()
                if runner.setup.namingTemplate != BatchExportSetup().namingTemplate {
                    Button("Reset template") {
                        runner.setup.namingTemplate = BatchExportSetup().namingTemplate
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.marker)
                    .disabled(controlsLocked)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                TextField("{source}-{stock}-{output}", text: $runner.setup.namingTemplate)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, design: .monospaced))
                    .padding(.horizontal, 10).frame(height: 38)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.rule, lineWidth: 0.75))
                    .disabled(controlsLocked)
                    .accessibilityIdentifier("batch-naming-template")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tokens, id: \.self) { token in
                            Button {
                                if !runner.setup.namingTemplate.contains(token) {
                                    runner.setup.namingTemplate += runner.setup.namingTemplate.isEmpty ? token : "-\(token)"
                                }
                            } label: {
                                Text(token)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(runner.setup.namingTemplate.contains(token) ? Color.marker : Color.silver)
                                    .padding(.horizontal, 8).frame(height: 26)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                            }
                            .disabled(controlsLocked)
                        }
                    }
                }

                Divider().overlay(Color.rule)

                HStack {
                    Text("On filename collision")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Picker("Collision policy", selection: $runner.setup.collisionPolicy) {
                        ForEach(BatchExportCollisionPolicy.allCases) { policy in
                            Text(policy.rawValue).tag(policy)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 270)
                    .disabled(controlsLocked)
                    .accessibilityIdentifier("batch-collision-policy")
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.5))
        }
    }

    // MARK: Progress Banner

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if runner.isRunning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(.marker)
                        Text("Exporting \(runner.currentFileName)…")
                            .font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                } else if runner.unfinishedCount == 0 {
                    Label("Batch export complete", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.marker)
                } else {
                    Label("\(runner.unfinishedCount) unfinished \(runner.unfinishedCount == 1 ? "item" : "items") ready to retry",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Text("\(Int((runner.progressFraction * 100).rounded()))%")
                    .font(.caption.monospaced()).foregroundStyle(Color.silver)
            }

            ProgressView(value: runner.progressFraction)
                .tint(Color.marker)

            HStack(spacing: 8) {
                statusPill("Completed", runner.completedCount, tint: Color.marker)
                if runner.skippedCount > 0 {
                    statusPill("Skipped", runner.skippedCount, tint: Color.silver)
                }
                if runner.failedCount > 0 {
                    statusPill("Failed", runner.failedCount, tint: .red)
                }
                if runner.cancelledCount > 0 {
                    statusPill("Cancelled", runner.cancelledCount, tint: .orange)
                }
                Spacer()
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.rule, lineWidth: 0.75))
    }

    // MARK: Live Filename Preview & Item Status List

    private func previewAndQueueSection(previews: [String: [String]]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionCaption(runner.hasStarted ? "Queue & Results" : "Filename Preview")
                Spacer()
                Text("Frozen at queue time")
                    .font(.caption2.monospaced()).foregroundStyle(Color.silver)
            }

            if runner.items.isEmpty {
                Text("No photographs match the selected scope.")
                    .font(.subheadline).foregroundStyle(Color.silver)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(runner.items) { item in
                        itemRow(item, plannedNames: previews[item.id] ?? [])
                    }
                }
            }
        }
        .fileImporter(
            isPresented: Binding(
                get: { relinkingItemID != nil },
                set: { if !$0 { relinkingItemID = nil } }
            ),
            allowedContentTypes: [.image, .rawImage, .data],
            allowsMultipleSelection: false
        ) { result in
            guard let targetID = relinkingItemID else { return }
            relinkingItemID = nil
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    runner.relink(itemID: targetID, to: url)
                }
            case .failure(let error):
                runner.lastError = error.localizedDescription
            }
        }
    }

    private func itemRow(_ item: FrozenExportItem, plannedNames: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(runner.sourceName(for: item))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let proof = item.proofName {
                            Text(proof)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.marker, in: RoundedRectangle(cornerRadius: 4))
                        }
                        if item.hasScan {
                            Text("FINISH")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.marker)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.marker.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    Text("\(item.stockName) · \(item.outputName)")
                        .font(.caption).foregroundStyle(Color.silver)
                }
                Spacer(minLength: 8)
                statusBadge(item.status)
            }

            if !item.publishedFiles.isEmpty {
                ForEach(item.publishedFiles, id: \.path) { url in
                    Text(url.lastPathComponent)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.marker)
                        .lineLimit(1)
                }
            } else if !plannedNames.isEmpty {
                ForEach(plannedNames, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color.silver)
                        .lineLimit(1)
                }
            }

            if !item.statusDetail.isEmpty && item.publishedFiles.isEmpty {
                Text(item.statusDetail)
                    .font(.caption)
                    .foregroundStyle(detailColor(for: item.status))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if item.status.needsRelink && !runner.isRunning {
                HStack {
                    Button {
                        relinkingItemID = item.id
                    } label: {
                        Label("Relink original…", systemImage: "link.badge.plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Color.marker, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .accessibilityIdentifier("batch-relink-\(item.id)")
                    Spacer()
                }
                .padding(.top, 2)
            }
        }
        .padding(11)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(borderColor(for: item.status), lineWidth: 0.75))
    }

    // MARK: Footer Actions

    private var footerBar: some View {
        HStack(spacing: 10) {
            if !runner.publishedURLs.isEmpty && !runner.isRunning {
                Button {
                    shareURLs = runner.publishedURLs
                    showingShareSheet = true
                } label: {
                    Label("Share exported (\(runner.publishedURLs.count))", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.rule, lineWidth: 0.75))
                }
                .accessibilityIdentifier("batch-export-share")
            }

            Spacer(minLength: 8)

            if runner.isRunning {
                Button {
                    runner.cancel()
                } label: {
                    Label("Cancel", systemImage: "xmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(Color.red.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityIdentifier("batch-export-cancel")
            } else if runner.hasRetryableItems {
                Button {
                    runner.startInBackground(retryOnlyUnfinished: true)
                } label: {
                    Label("Retry unfinished (\(runner.unfinishedCount))", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityIdentifier("batch-export-retry")
            } else {
                Button {
                    let shareAfter = runner.destinationURL == nil
                    Task {
                        await runner.run(retryOnlyUnfinished: false)
                        if shareAfter && !runner.publishedURLs.isEmpty {
                            shareURLs = runner.publishedURLs
                            showingShareSheet = true
                        }
                    }
                } label: {
                    Label(
                        runner.destinationURL == nil
                            ? "Export & Share (\(runner.items.count))"
                            : "Export \(runner.items.count) \(runner.items.count == 1 ? "item" : "items")",
                        systemImage: runner.destinationURL == nil ? "square.and.arrow.up" : "arrow.down.doc"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18).frame(height: 44)
                    .background(Color.marker, in: RoundedRectangle(cornerRadius: 8))
                }
                .disabled(runner.items.isEmpty)
                .opacity(runner.items.isEmpty ? 0.45 : 1)
                .accessibilityIdentifier("batch-export-start")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    // MARK: Badges & Banners

    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.marker)
            Text(text).font(.caption).foregroundStyle(.white)
            Spacer()
            Button { setupAppliedNotice = nil } label: {
                Image(systemName: "xmark").font(.caption2).foregroundStyle(Color.silver)
            }
        }
        .padding(10)
        .background(Color.marker.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(text).font(.caption).foregroundStyle(.white)
            Spacer()
            Button { runner.lastError = nil } label: {
                Image(systemName: "xmark").font(.caption2).foregroundStyle(Color.silver)
            }
        }
        .padding(10)
        .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
    }

    private func statusPill(_ title: String, _ count: Int, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.caption2.weight(.medium)).foregroundStyle(Color.silver)
            Text("\(count)").font(.caption.monospaced().weight(.bold)).foregroundStyle(tint)
        }
        .padding(.horizontal, 8).frame(height: 24)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
    }

    private func statusBadge(_ status: BatchExportItemStatus) -> some View {
        let color: Color = {
            switch status {
            case .pending: return Color.silver
            case .running: return Color.marker
            case .completed: return Color.marker
            case .skipped: return Color.silver
            case .cancelled: return .orange
            case .failed: return .red
            }
        }()
        return Text(status.label)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
    }

    private func detailColor(for status: BatchExportItemStatus) -> Color {
        switch status {
        case .failed: return .red.opacity(0.95)
        case .cancelled: return .orange
        default: return Color.silver
        }
    }

    private func borderColor(for status: BatchExportItemStatus) -> Color {
        switch status {
        case .failed: return .red.opacity(0.55)
        case .cancelled: return .orange.opacity(0.5)
        case .running: return Color.marker.opacity(0.65)
        default: return Color.rule
        }
    }
}

private struct BatchExportActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]
    let cleanupDirectoryOnComplete: Bool

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            if cleanupDirectoryOnComplete, let first = urls.first {
                try? FileManager.default.removeItem(at: first.deletingLastPathComponent())
            }
        }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
