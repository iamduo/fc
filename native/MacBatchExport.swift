import AppKit
import SwiftUI

/// Isolated, frozen-snapshot batch export controller for Mac.
/// Calls the local worker with `atomic: true` + `expected_sha256` so every item is rendered
/// via temp files, pair-validated, atomically published, and cleanly recoverable on cancel/error.
@MainActor
final class MacBatchExportController: ObservableObject {
    @Published var scope: BatchExportScope
    @Published var setup: BatchExportSetup
    @Published var destinationURL: URL? = nil
    @Published var items: [FrozenExportItem] = []
    @Published var running = false
    @Published var currentFileName: String? = nil
    @Published var bannerMessage: String? = nil
    @Published var selectedProofID: String? = nil

    private var cancelRequested = false
    private var runTask: Task<Void, Never>? = nil
    private let defaults: UserDefaults

    init(
        defaultScope: BatchExportScope = .selection,
        setup: BatchExportSetup? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.scope = defaultScope
        self.defaults = defaults
        self.setup = setup ?? BatchExportSetup.loadLast(from: defaults) ?? BatchExportSetup()
    }

    var completedCount: Int { items.filter { $0.status == .completed }.count }
    var skippedCount: Int {
        items.filter { if case .skipped = $0.status { return true }; return false }.count
    }
    var failedCount: Int {
        items.filter { if case .failed = $0.status { return true }; return false }.count
    }
    var unfinishedCount: Int { items.filter { !$0.status.isFinished }.count }

    func repeatLastSetup() {
        if let last = BatchExportSetup.loadLast(from: defaults) {
            setup = last
            bannerMessage = "Loaded last export setup (source list and destination remain fresh)."
        } else {
            bannerMessage = "No previous export setup saved yet."
        }
    }

    func chooseDestinationPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Export Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            destinationURL = url
        }
    }

    func relinkPanel(for itemID: String) {
        let panel = NSOpenPanel()
        panel.title = "Locate Original Photograph"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            relink(itemID: itemID, to: url)
        }
    }

    func relink(itemID: String, to newURL: URL) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].relinkedURL = newURL
        items[idx].status = .pending
        items[idx].statusDetail = "Relinked to \(newURL.lastPathComponent); ready to retry."
    }

    /// Freeze committed edits & source SHA-256 digests immediately when queuing.
    func buildFrozenQueue(from studio: Studio, rollOverride: FilmRoll? = nil, explicitIDs: [String]? = nil) {
        var queued: [FrozenExportItem] = []

        func freezeFrame(_ frame: MacFrame, rollName: String?, number: Int?, proof: NamedProof? = nil) {
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            let editData: Data
            let decData: Data?
            let stockName: String
            let outputName: String
            let hasScan: Bool
            let isVirtual: Bool
            let variantID: String?
            if let proof {
                editData = proof.editData
                decData = proof.decisionData
                stockName = proof.stockName
                outputName = proof.outputLabel
                hasScan = proof.hasScan
                isVirtual = proof.virtualFingerprint != nil
                variantID = proof.variantID
            } else {
                editData = (try? enc.encode(frame.edit)) ?? Data()
                decData = frame.decision
                stockName = frame.edit.stockName
                outputName = frame.edit.outputCaption
                hasScan = frame.edit.activeScan != nil
                isVirtual = frame.edit.virtual != nil
                variantID = frame.edit.stock_variant
            }
            let sha = FileManager.default.fileExists(atPath: frame.url.path)
                ? BatchExportNaming.sha256Hex(of: frame.url)
                : nil
            queued.append(FrozenExportItem(
                id: UUID().uuidString,
                frameID: frame.id,
                originalURL: frame.url,
                expectedSourceSHA256: sha,
                frozenEditData: editData,
                frozenDecisionData: decData,
                stockName: stockName,
                outputName: outputName,
                rollName: rollName,
                frameNumber: number,
                proofName: proof?.name,
                hasScan: hasScan,
                isVirtualStock: isVirtual,
                variantID: variantID
            ))
        }

        switch scope {
        case .current:
            if let id = studio.currentID, let f = studio.library.frames[id] {
                let roll = studio.library.owner(id)
                let num = roll?.frames.firstIndex(of: id).map { $0 + 1 }
                freezeFrame(f, rollName: roll?.name, number: num)
            } else if let url = studio.source {
                var tmp = MacFrame(url: url)
                tmp.edit = studio.edit
                freezeFrame(tmp, rollName: nil, number: 1)
            }

        case .namedProof:
            let proofs = studio.currentHistoryRecord.proofs
            let chosen = proofs.first(where: { $0.id == selectedProofID }) ?? proofs.first
            if let proof = chosen, let url = studio.source {
                let f = studio.library.frames[url.path] ?? MacFrame(url: url)
                let roll = studio.library.owner(f.id)
                let num = roll?.frames.firstIndex(of: f.id).map { $0 + 1 }
                freezeFrame(f, rollName: roll?.name, number: num, proof: proof)
            }

        case .selection:
            let ids = explicitIDs ?? Array(studio.contactSelection)
            let ordered = studio.library.order.filter { ids.contains($0) }
            let finalIDs = ordered.isEmpty ? ids : ordered
            for (i, id) in finalIDs.enumerated() {
                if let f = studio.library.frames[id] {
                    let roll = studio.library.owner(id)
                    freezeFrame(f, rollName: roll?.name, number: i + 1)
                }
            }

        case .picks:
            let picks = studio.library.index.picks
            let ordered: [String]
            if let roll = rollOverride ?? studio.sheet {
                ordered = roll.frames.filter { picks.contains($0) }
            } else {
                ordered = studio.library.order.filter { picks.contains($0) }
            }
            for (i, id) in ordered.enumerated() {
                if let f = studio.library.frames[id] {
                    freezeFrame(f, rollName: studio.library.owner(id)?.name, number: i + 1)
                }
            }

        case .roll:
            if let roll = rollOverride ?? studio.sheet ?? studio.currentRoll {
                for (i, id) in roll.frames.enumerated() {
                    if let f = studio.library.frames[id] {
                        freezeFrame(f, rollName: roll.name, number: i + 1)
                    }
                }
            }
        }

        items = queued
    }

    func cancel() {
        cancelRequested = true
        bannerMessage = "Cancelling after current atomic step… Completed pairs will stay intact."
    }

    /// Execute or retry unfinished items strictly from their frozen queue snapshots.
    func start(
        studio: Studio,
        onlyUnfinished: Bool = false,
        afterItemHook: ((Int) -> Void)? = nil
    ) async {
        guard let dest = destinationURL else {
            bannerMessage = "Choose a destination folder first."
            return
        }
        guard !running else { return }
        running = true
        cancelRequested = false
        bannerMessage = nil
        setup.saveAsLast(to: defaults)
        defer {
            running = false
            currentFileName = nil
        }

        var reserved = Set<String>()
        for it in items where it.status == .completed {
            for p in it.publishedFiles { reserved.insert(p.standardizedFileURL.path) }
        }
        let protectedOriginals = Set(items.map { $0.effectiveSourceURL.standardizedFileURL.path })

        for idx in items.indices {
            if onlyUnfinished && items[idx].status.isFinished { continue }
            if cancelRequested {
                items[idx].status = .cancelled
                items[idx].statusDetail = "Cancelled before starting; ready to retry."
                continue
            }

            items[idx].status = .running
            items[idx].statusDetail = ""
            currentFileName = items[idx].effectiveSourceURL.lastPathComponent

            do {
                let item = items[idx]
                let srcURL = item.effectiveSourceURL
                guard FileManager.default.fileExists(atPath: srcURL.path) else {
                    throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError,
                                  userInfo: [NSLocalizedDescriptionKey: "Missing original photograph ‘\(srcURL.lastPathComponent)’."])
                }
                if let expected = item.expectedSourceSHA256 {
                    let actual = BatchExportNaming.sha256Hex(of: srcURL)
                    if actual != expected {
                        throw Problem("SOURCE_IDENTITY_CHANGED: Original ‘\(srcURL.lastPathComponent)’ changed since queuing. Relink the exact original file before retrying.")
                    }
                }
                if let v = item.variantID, !v.isEmpty, !allStockVariants.contains(where: { $0.id == v }) {
                    throw Problem("UNAVAILABLE_STOCK_PACK: Required stock variant ‘\(v)’ is unavailable.")
                }

                let frozenEdit = try JSONDecoder().decode(Edit.self, from: item.frozenEditData)
                let frozenDecision: Object? = item.frozenDecisionData.flatMap {
                    try? JSONSerialization.jsonObject(with: $0) as? Object
                }

                let passes: [(Edit, String)]
                if setup.includeUnadjustedPair && frozenEdit.activeScan != nil {
                    var unadj = frozenEdit
                    unadj.scan = nil
                    unadj.scans = nil
                    passes = [(unadj, "unadjusted"), (frozenEdit, "finished")]
                } else {
                    passes = [(frozenEdit, "")]
                }

                var written: [URL] = []
                var skipped = false

                for (passEdit, suffix) in passes {
                    if cancelRequested {
                        throw CancellationError()
                    }
                    let stem = BatchExportNaming.stem(
                        sourceName: srcURL.lastPathComponent,
                        rollName: item.rollName,
                        frameNumber: item.frameNumber,
                        stockName: item.stockName,
                        outputName: item.outputName,
                        proofName: item.proofName,
                        template: setup.namingTemplate,
                        suffix: suffix
                    )
                    guard let resolved = BatchExportNaming.resolveDestination(
                        in: dest,
                        stem: stem,
                        fileExtension: setup.format.fileExtension,
                        includeRecipe: setup.includeRecipes,
                        collisionPolicy: setup.collisionPolicy,
                        reserved: &reserved,
                        protectedOriginalPaths: protectedOriginals
                    ) else {
                        skipped = true
                        items[idx].status = .skipped(reason: "Destination exists")
                        items[idx].statusDetail = "Skipped existing \(stem).\(setup.format.fileExtension)"
                        break
                    }

                    var req: Object = [
                        "source": srcURL.path,
                        "settings": passEdit.json,
                        "mode": "export",
                        "target": resolved.imageURL.path,
                        "accelerated": setup.accelerated && passEdit.virtual == nil,
                        "sidecar": setup.includeRecipes,
                        "output_edge": setup.outputEdge,
                        "jpeg_quality": setup.jpegQuality,
                        "preserve_metadata": setup.preserveMetadata,
                        "atomic": true,
                    ]
                    if let expected = item.expectedSourceSHA256 {
                        req["expected_sha256"] = expected
                    }
                    if let frozenDecision { req["frozen"] = frozenDecision }
                    _ = try await studio.callWorkerDirect(req)
                    written.append(resolved.imageURL)
                    if setup.includeRecipes, let side = resolved.sidecarURL {
                        written.append(side)
                    }
                }

                if !skipped {
                    items[idx].publishedFiles = written
                    items[idx].status = .completed
                    let imgCount = written.filter { !$0.lastPathComponent.hasSuffix(".film.json") }.count
                    items[idx].statusDetail = "Published \(imgCount) file\(imgCount == 1 ? "" : "s")."
                }
            } catch is CancellationError {
                items[idx].status = .cancelled
                items[idx].statusDetail = "Interrupted; incomplete temp files cleaned. Ready to retry."
            } catch {
                let (kind, msg) = BatchExportNaming.classifyError(error)
                items[idx].status = .failed(kind: kind, message: msg)
                items[idx].statusDetail = msg
            }

            afterItemHook?(idx)
        }
    }
}

/// Mac Batch Export & Failure Recovery sheet.
struct MacBatchExportSheet: View {
    @ObservedObject var m: Studio
    @StateObject private var ctrl: MacBatchExportController
    let rollOverride: FilmRoll?
    let explicitSelectionIDs: [String]?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    init(m: Studio, defaultScope: BatchExportScope = .selection,
         rollOverride: FilmRoll? = nil, explicitSelectionIDs: [String]? = nil,
         repeatLast: Bool = false, prefilledController: MacBatchExportController? = nil) {
        self.m = m
        self.rollOverride = rollOverride
        self.explicitSelectionIDs = explicitSelectionIDs
        let c = prefilledController ?? MacBatchExportController(defaultScope: defaultScope)
        if repeatLast { c.repeatLastSetup() }
        self._ctrl = StateObject(wrappedValue: c)
    }

    var body: some View {
        let previewDir = ctrl.destinationURL ?? URL(fileURLWithPath: "/Exports")
        let namePreviews = BatchExportNaming.previewNames(for: ctrl.items, in: previewDir, setup: ctrl.setup)

        VStack(alignment: .leading, spacing: 14) {
            OpticalSheetHeader(
                code: "01 / DELIVERY MANIFEST",
                title: "Batch Export & Recipe Delivery",
                subtitle: "Queued edits and source hashes are frozen on start. Exports publish atomically via temp files and never overwrite originals."
            ) {
                OpticalSecondaryButton(title: "Repeat last setup", icon: "clock.arrow.circlepath", disabled: ctrl.running, height: 30) {
                    ctrl.repeatLastSetup()
                }
            }
            OpticalHairline()

            // Scope + Format + Destination row
            HStack(spacing: 10) {
                Text("SCOPE").font(.system(size: 9.5, weight: .semibold, design: .monospaced)).tracking(0.8).foregroundStyle(p.inkSecondary).fixedSize()
                Picker("Scope", selection: $ctrl.scope) {
                    ForEach(BatchExportScope.allCases) { sc in
                        Text(sc.rawValue).tag(sc)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 370)
                .disabled(ctrl.running)

                Spacer()
                OpticalTag(text: "\(ctrl.items.count) ITEM\(ctrl.items.count == 1 ? "" : "S")", highlighted: true)
            }

            if ctrl.scope == .namedProof {
                let proofs = m.currentHistoryRecord.proofs
                if proofs.isEmpty {
                    Text("No named proofs saved on the active photograph yet.").font(.system(size: 11)).foregroundStyle(p.signal)
                } else {
                    Picker("Named proof", selection: Binding(
                        get: { ctrl.selectedProofID ?? proofs.first?.id ?? "" },
                        set: { ctrl.selectedProofID = $0; ctrl.buildFrozenQueue(from: m, rollOverride: rollOverride, explicitIDs: explicitSelectionIDs) }
                    )) {
                        ForEach(proofs) { pr in
                            Text("\(pr.name) · \(pr.stockName) · \(pr.outputLabel)").tag(pr.id)
                        }
                    }
                    .frame(maxWidth: 420)
                }
            }

            // Export configuration grid
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Picker("Format", selection: $ctrl.setup.format) {
                        ForEach(BatchExportFormat.allCases) { f in Text(f.title).tag(f) }
                    }.frame(width: 210)

                    Picker("Long edge", selection: $ctrl.setup.outputEdge) {
                        ForEach(ExportOptions.edgePresets, id: \.self) { edge in
                            Text(ExportOptions.edgeLabel(edge)).tag(edge)
                        }
                    }.frame(width: 175)

                    if ctrl.setup.format == .jpeg {
                        HStack(spacing: 6) {
                            Text("Quality").font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                            CalibratedScale(
                                value: Double(ctrl.setup.jpegQuality),
                                range: 60...100,
                                defaultValue: 96,
                                step: 1,
                                majorCount: 4,
                                minorPerMajor: 5,
                                height: 22,
                                focused: true,
                                onPreview: { ctrl.setup.jpegQuality = Int($0.rounded()) },
                                onCommit: {}
                            ).frame(width: 96)
                            Text("\(ctrl.setup.jpegQuality)%")
                                .font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(p.ink).frame(width: 36, alignment: .trailing)
                        }
                    }
                    Spacer()
                }
                .disabled(ctrl.running)

                HStack(spacing: 12) {
                    Toggle("Fast renderer", isOn: $ctrl.setup.accelerated)
                        .toggleStyle(.checkbox).font(.system(size: 11))
                    Toggle("Preserve EXIF", isOn: $ctrl.setup.preserveMetadata)
                        .toggleStyle(.checkbox).font(.system(size: 11))
                    Toggle("Include .film.json recipes", isOn: $ctrl.setup.includeRecipes)
                        .toggleStyle(.checkbox).font(.system(size: 11))
                    Toggle("Paired unadjusted + finished", isOn: $ctrl.setup.includeUnadjustedPair)
                        .toggleStyle(.checkbox).font(.system(size: 11))
                }
                .disabled(ctrl.running)

                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Template").font(.system(size: 11)).foregroundStyle(p.inkSecondary).fixedSize()
                        TextField("{roll}-{frame}-{stock}-{output}", text: $ctrl.setup.namingTemplate)
                            .textFieldStyle(.plain).foregroundStyle(p.ink)
                            .font(.system(size: 11.5, design: .monospaced))
                            .padding(.horizontal, 8).frame(width: 215, height: 26)
                            .background(p.elevated, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(p.lineStrong, lineWidth: 0.7))
                    }
                    Picker("Collision", selection: $ctrl.setup.collisionPolicy) {
                        ForEach(BatchExportCollisionPolicy.allCases) { pol in Text(pol.rawValue).tag(pol) }
                    }.frame(width: 200)

                    Spacer()
                    OpticalSecondaryButton(
                        title: ctrl.destinationURL == nil ? "Choose folder…" : ctrl.destinationURL!.lastPathComponent,
                        icon: "folder",
                        active: ctrl.destinationURL != nil,
                        height: 28
                    ) {
                        ctrl.chooseDestinationPanel()
                    }
                }
                .disabled(ctrl.running)
            }
            .padding(12)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.line, lineWidth: 0.75))

            if let msg = ctrl.bannerMessage {
                Text(msg).font(.system(size: 11)).foregroundStyle(p.signal)
            }

            // Progress & status counts
            HStack(spacing: 10) {
                if let cur = ctrl.currentFileName {
                    ProgressView().controlSize(.small)
                    Text("Exporting \(cur)…").font(.system(size: 11, weight: .medium)).foregroundStyle(p.ink)
                } else {
                    Text("FILENAME PREVIEW & QUEUE STATUS").font(.system(size: 9.5, weight: .semibold, design: .monospaced)).tracking(0.8).foregroundStyle(p.inkSecondary)
                }
                Spacer()
                Text("Completed: \(ctrl.completedCount)  ·  Skipped: \(ctrl.skippedCount)  ·  Failed: \(ctrl.failedCount)")
                    .font(.system(size: 10, design: .monospaced)).monospacedDigit().foregroundStyle(ctrl.failedCount > 0 ? p.signal : p.inkSecondary)
            }

            // Queue list with filename preview & per-frame failure recovery
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(ctrl.items) { item in
                        let names = namePreviews[item.id] ?? []
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.effectiveSourceURL.lastPathComponent).font(.system(size: 12, weight: .medium)).foregroundStyle(p.ink)
                                    Text("\(item.stockName) · \(item.outputName)")
                                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(p.inkSecondary)
                                    if let pr = item.proofName {
                                        Text("Proof: \(pr)").font(.system(size: 10)).foregroundStyle(p.signal)
                                    }
                                    statusPill(item.status)
                                }
                                if item.status == .completed, !item.publishedFiles.isEmpty {
                                    let imgs = item.publishedFiles.filter { !$0.lastPathComponent.hasSuffix(".film.json") }.map(\.lastPathComponent)
                                    let hasSide = item.publishedFiles.contains { $0.lastPathComponent.hasSuffix(".film.json") }
                                    Text("✓ \(imgs.joined(separator: " + "))\(hasSide ? " (+ .film.json)" : " (images only)")")
                                        .font(.system(size: 10).monospaced()).foregroundStyle(p.ink.opacity(0.85))
                                } else if !names.isEmpty {
                                    Text("→ \(names.joined(separator: " + "))\(ctrl.setup.includeRecipes ? " (+ .film.json)" : " (images only)")")
                                        .font(.system(size: 10).monospaced()).foregroundStyle(p.inkSecondary)
                                }
                                if !item.statusDetail.isEmpty {
                                    Text(item.statusDetail).font(.system(size: 10))
                                        .foregroundStyle(item.status.needsRelink ? p.signal : p.inkSecondary)
                                }
                            }
                            Spacer()
                            if item.status.needsRelink {
                                OpticalSecondaryButton(title: "Locate original…", active: true, disabled: ctrl.running, height: 26) {
                                    ctrl.relinkPanel(for: item.id)
                                }
                            }
                        }
                        .padding(9)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.7))
                    }
                }
            }
            .frame(minHeight: 210)

            OpticalHairline()
            HStack {
                if ctrl.running {
                    OpticalSecondaryButton(title: "Cancel Export", active: true, height: 32) { ctrl.cancel() }
                } else {
                    OpticalSecondaryButton(title: "Close", height: 32) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Spacer()
                if !ctrl.running && ctrl.unfinishedCount > 0 && (ctrl.completedCount > 0 || ctrl.failedCount > 0) {
                    OpticalSecondaryButton(title: "Retry Unfinished (\(ctrl.unfinishedCount))", active: true, disabled: ctrl.destinationURL == nil, height: 32) {
                        Task { await ctrl.start(studio: m, onlyUnfinished: true) }
                    }
                }
                OpticalPrimaryButton(
                    title: "Export \(ctrl.items.count) Item\(ctrl.items.count == 1 ? "" : "s")",
                    icon: "arrow.up.right",
                    disabled: ctrl.running || ctrl.items.isEmpty || ctrl.destinationURL == nil,
                    height: 32
                ) {
                    Task { await ctrl.start(studio: m, onlyUnfinished: false) }
                }
            }
        }
        .padding(20).frame(width: 780, height: 615)
        .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .onAppear {
            if ctrl.items.isEmpty {
                ctrl.buildFrozenQueue(from: m, rollOverride: rollOverride, explicitIDs: explicitSelectionIDs)
            }
        }
        .onChange(of: ctrl.scope) { _, _ in
            if !ctrl.running {
                ctrl.buildFrozenQueue(from: m, rollOverride: rollOverride, explicitIDs: explicitSelectionIDs)
            }
        }
    }

    private func statusPill(_ status: BatchExportItemStatus) -> some View {
        let color: Color
        switch status {
        case .completed: color = .green
        case .running: color = p.signal
        case .failed: color = Color(red: 0.86, green: 0.34, blue: 0.28)
        case .cancelled: color = p.signal.opacity(0.8)
        case .pending, .skipped: color = p.inkSecondary
        }
        return Text(status.label)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(color.opacity(0.15), in: Capsule())
    }
}
