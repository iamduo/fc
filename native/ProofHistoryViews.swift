import AppKit
import SwiftUI

/// Mac darkroom sheet for persistent per-frame Edit History, Named Proofs, and Pin & Compare.
struct ProofsHistorySheet: View {
    @ObservedObject var m: Studio
    let scan: ScanSession?
    @Environment(\.dismiss) private var dismiss
    @ViewState private var selectedTab = 0 // 0: Named Proofs, 1: History, 2: Other Frames
    @ViewState private var newProofName = ""
    @ViewState private var renamingID: String? = nil
    @ViewState private var renameText = ""
    @ViewState private var feedback: String? = nil
    @ViewState private var pendingRestore: RestoreTarget? = nil

    private enum RestoreTarget {
        case proof(NamedProof)
        case history(FrameHistoryEntry)

        var title: String {
            switch self {
            case .proof(let proof): return proof.name
            case .history(let entry): return entry.label
            }
        }
    }

    private var record: FrameHistoryRecord { m.currentHistoryRecord }
    private var outputReady: Bool { m.canCommitScan(outputPaper: scan?.draftOutputCode) }
    private var proofHelp: String {
        guard scan != nil else { return "Named proofs save this frame’s edit and Lab Tech decision. You can undo a restore." }
        return outputReady
            ? "Save the current Scan draft as a proof without applying it to the photograph."
            : "Wait for the selected output preview before saving this draft as a proof."
    }
    private var otherFrames: [MacFrame] {
        m.library.order.compactMap { id -> MacFrame? in
            guard id != m.currentFrameKey else { return nil }
            return m.library.frames[id]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Proofs & History").font(.system(size: 16, weight: .semibold))
                    Text(proofHelp)
                        .font(.system(size: 11)).foregroundStyle(silver)
                }
                Spacer()
                if m.pinnedProof != nil {
                    Button("Unpin") { m.unpinProof() }
                        .buttonStyle(.bordered)
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            if let fb = feedback {
                HStack {
                    Text(fb).font(.system(size: 11)).foregroundStyle(accent)
                    Spacer()
                    Button("Dismiss") { feedback = nil }.font(.system(size: 10)).buttonStyle(.plain)
                }
                .padding(8)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }

            // Save current state as Named Proof
            HStack(spacing: 8) {
                TextField("Name this proof (e.g. Warm Portrait Print)", text: $newProofName)
                    .textFieldStyle(.roundedBorder)
                Button(scan == nil ? "Save named proof" : "Save draft as proof", action: saveProof)
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(!m.hasImage || !outputReady)
            }

            Picker("", selection: $selectedTab) {
                Text("Named Proofs (\(record.proofs.count))").tag(0)
                Text("History (\(record.entries.count))").tag(1)
                Text("Other Frames (\(otherFrames.count))").tag(2)
            }
            .pickerStyle(.segmented)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if selectedTab == 0 {
                        proofsList
                    } else if selectedTab == 1 {
                        historyList
                    } else {
                        otherFramesList
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 280)
        }
        .padding(20)
        .frame(width: 640, height: 500)
        .background(graphite).foregroundStyle(.white).preferredColorScheme(.dark)
        .alert("Restore and close Scan?", isPresented: Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        ), presenting: pendingRestore) { target in
            Button("Restore and close Scan", role: .destructive) { restore(target) }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text("Restoring “\(target.title)” discards the open Scan draft. Save the draft as a proof first if you want to keep it.")
        }
    }

    private func saveProof() {
        let trimmed = newProofName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = scan?.outputLabel ?? "\(m.edit.stockName) · \(m.edit.outputCaption)"
        let negativeScan = scan?.isNegative == true ? scan : nil
        if let saved = m.saveNamedProof(
            name: trimmed.isEmpty ? fallback : trimmed,
            scanDraft: scan?.draft,
            outputPaper: negativeScan?.draftOutputCode,
            outputDrafts: negativeScan?.resolvedOutputDrafts
        ) {
            newProofName = ""
            feedback = "Saved proof “\(saved.name)”."
        } else {
            feedback = "Could not save this proof."
        }
    }

    private func requestRestore(_ target: RestoreTarget) {
        if scan != nil { pendingRestore = target }
        else { restore(target) }
    }

    private func restore(_ target: RestoreTarget) {
        do {
            switch target {
            case .proof(let proof): try m.restoreNamedProof(proof)
            case .history(let entry): try m.restoreHistoryEntry(entry)
            }
            // A failed restore must leave both the editor and its draft available.
            if let scan {
                scan.cancelTasks()
                m.showProofsSheet = false
                m.cancelScanDraft()
            } else {
                feedback = "Restored “\(target.title)” as a new undoable edit."
            }
        } catch {
            feedback = error.localizedDescription
        }
    }

    @ViewBuilder private var proofsList: some View {
        if record.proofs.isEmpty {
            Text("No saved proofs for this photograph yet. Save a named proof above to preserve a frozen edit alongside future changes.")
                .font(.system(size: 12)).foregroundStyle(silver)
                .padding(.vertical, 24)
        } else {
            ForEach(record.proofs) { proof in
                let avail = m.availability(for: proof)
                let isPinned = m.pinnedProof?.id == "proof:\(proof.id)"
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        if renamingID == proof.id {
                            HStack(spacing: 6) {
                                TextField("Proof name", text: $renameText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 220)
                                Button("Save") {
                                    m.renameNamedProof(id: proof.id, to: renameText)
                                    renamingID = nil
                                }
                                Button("Cancel") { renamingID = nil }
                            }
                        } else {
                            HStack(spacing: 6) {
                                Text(proof.name).font(.system(size: 13, weight: .medium))
                                if isPinned {
                                    Text("Pinned").font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(accent, in: Capsule())
                                }
                                if proof.hasScan {
                                    Text("Scan v\(proof.schemaVersion)")
                                        .font(.system(size: 10)).foregroundStyle(silver)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.white.opacity(0.08), in: Capsule())
                                }
                            }
                        }
                        Text("\(proof.stockName) · \(proof.outputLabel) · \(proof.created.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 11)).foregroundStyle(silver)
                        if let reason = avail.reason {
                            Text("Unavailable: \(reason)")
                                .font(.system(size: 10)).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    Button(isPinned ? "Unpin" : "Pin") {
                        if isPinned { m.unpinProof() }
                        else { m.pinNamedProof(proof); dismiss() }
                    }
                    .disabled(!avail.isAvailable && !isPinned)
                    Button("Restore") { requestRestore(.proof(proof)) }
                    .disabled(!avail.isAvailable)
                    Menu("···") {
                        Button("Rename") { renameText = proof.name; renamingID = proof.id }
                        Button("Duplicate") { _ = m.duplicateNamedProof(id: proof.id) }
                        Divider()
                        Button("Delete", role: .destructive) { m.deleteNamedProof(id: proof.id) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder private var historyList: some View {
        if record.entries.isEmpty {
            Text("Committed edits for this photograph are recorded here and preserved across restarts.")
                .font(.system(size: 12)).foregroundStyle(silver)
                .padding(.vertical, 24)
        } else {
            ForEach(record.entries) { entry in
                let avail = m.availability(for: entry)
                let isPinned = m.pinnedProof?.id == "history:\(entry.id)"
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.label).font(.system(size: 12, weight: .medium))
                        Text("\(entry.stockName) · \(entry.outputLabel) · \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 10)).foregroundStyle(silver)
                        if let reason = avail.reason {
                            Text("Unavailable: \(reason)").font(.system(size: 10)).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    Button(isPinned ? "Unpin" : "Pin") {
                        if isPinned { m.unpinProof() }
                        else { m.pinHistoryEntry(entry); dismiss() }
                    }
                    .disabled(!avail.isAvailable && !isPinned)
                    Button("Restore") { requestRestore(.history(entry)) }
                    .disabled(!avail.isAvailable)
                }
                .padding(9)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    @ViewBuilder private var otherFramesList: some View {
        if otherFrames.isEmpty {
            Text("Import additional photographs into the library to pin another frame beside the working image.")
                .font(.system(size: 12)).foregroundStyle(silver)
                .padding(.vertical, 24)
        } else {
            ForEach(otherFrames) { frame in
                let isPinned = m.pinnedProof?.id == "frame:\(frame.id)"
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(frame.url.lastPathComponent).font(.system(size: 12, weight: .medium))
                        Text("\(frame.edit.stockName) · \(frame.edit.outputCaption)")
                            .font(.system(size: 10)).foregroundStyle(silver)
                    }
                    Spacer()
                    Button(isPinned ? "Unpin" : "Pin beside working") {
                        if isPinned { m.unpinProof() }
                        else { m.pinOtherFrame(frame.id); dismiss() }
                    }
                }
                .padding(9)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }
}

/// Interactive Pin & Compare stage supporting Side-by-side, Stacked, and Wipe with linked or independent zoom/pan.
/// Viewing or comparing never modifies the pinned proof or active export.
struct PinnedComparisonStage: View {
    @ObservedObject var m: Studio
    let workingImage: NSImage
    let pinnedRef: PinnedProofRef
    @ViewState private var sharedZoom: CGFloat = 1.0
    @ViewState private var sharedPan: CGSize = .zero
    @ViewState private var pinnedZoom: CGFloat = 1.0
    @ViewState private var pinnedPan: CGSize = .zero

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(accent)
                    Text("\(pinnedRef.kind.rawValue): \(pinnedRef.title)")
                        .font(.system(size: 11, weight: .semibold))
                    Text("· \(pinnedRef.subtitle)").font(.system(size: 11)).foregroundStyle(silver)
                }.lineLimit(1)
                HStack(spacing: 10) {
                    Picker("", selection: $m.pinnedLayout) {
                        ForEach(ProofCompareLayout.allCases) { layout in
                            Text(layout.rawValue).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)

                    Spacer(minLength: 0)
                    Toggle("Linked view", isOn: $m.pinnedLinkedView)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .help("Link zoom and pan across both views, or uncheck for independent inspection of different compositions")

                    HStack(spacing: 4) {
                        Button("-") { sharedZoom = max(1.0, sharedZoom - 0.5) }
                        Text("\(Int(sharedZoom * 100))%").font(.system(size: 10).monospacedDigit()).frame(width: 34)
                        Button("+") { sharedZoom = min(4.0, sharedZoom + 0.5) }
                        if sharedZoom > 1 || pinnedZoom > 1 || sharedPan != .zero || pinnedPan != .zero {
                            Button("Reset") { sharedZoom = 1; sharedPan = .zero; pinnedZoom = 1; pinnedPan = .zero }
                        }
                    }
                    .font(.system(size: 10)).buttonStyle(.bordered)

                    Button("Unpin") { m.unpinProof() }
                        .font(.system(size: 11)).buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))

            if let err = m.pinnedProofError {
                Text(err).font(.system(size: 12)).foregroundStyle(.orange).padding(16)
            } else if let pinnedImg = m.pinnedProofImage {
                comparisonContent(pinnedImg: pinnedImg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("Rendering pinned proof…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private func comparisonContent(pinnedImg: NSImage) -> some View {
        switch m.pinnedLayout {
        case .sideBySide:
            HStack(spacing: 10) {
                pane(image: pinnedImg, title: "Pinned · \(pinnedRef.title)",
                     zoom: m.pinnedLinkedView ? $sharedZoom : $pinnedZoom,
                     pan: m.pinnedLinkedView ? $sharedPan : $pinnedPan)
                pane(image: workingImage, title: "Working · \(m.edit.stockName)",
                     zoom: $sharedZoom, pan: $sharedPan)
            }
        case .stacked:
            VStack(spacing: 10) {
                pane(image: pinnedImg, title: "Pinned · \(pinnedRef.title)",
                     zoom: m.pinnedLinkedView ? $sharedZoom : $pinnedZoom,
                     pan: m.pinnedLinkedView ? $sharedPan : $pinnedPan)
                pane(image: workingImage, title: "Working · \(m.edit.stockName)",
                     zoom: $sharedZoom, pan: $sharedPan)
            }
        case .wipe:
            GeometryReader { geo in
                let splitX = max(24, min(geo.size.width - 24, geo.size.width * m.pinnedWipeSplit))
                ZStack {
                    Image(nsImage: workingImage).resizable().scaledToFit()
                        .scaleEffect(sharedZoom).offset(sharedPan)
                    Image(nsImage: pinnedImg).resizable().scaledToFit()
                        .scaleEffect(sharedZoom).offset(sharedPan)
                        .mask(alignment: .leading) { Rectangle().frame(width: splitX) }
                    Rectangle().fill(accent).frame(width: 2, height: geo.size.height)
                        .position(x: splitX, y: geo.size.height / 2)
                    VStack {
                        HStack {
                            Text("Pinned · \(pinnedRef.title)").font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                            Spacer()
                            Text("Working").font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        }
                        Spacer()
                    }.padding(10)
                }
                .clipped()
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in m.pinnedWipeSplit = max(0.05, min(0.95, v.location.x / max(1, geo.size.width))) }
                )
            }
        }
    }

    private func pane(image: NSImage, title: String, zoom: Binding<CGFloat>, pan: Binding<CGSize>) -> some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                Image(nsImage: image)
                    .resizable().scaledToFit()
                    .scaleEffect(zoom.wrappedValue)
                    .offset(pan.wrappedValue)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .gesture(
                        DragGesture()
                            .onChanged { v in
                                guard zoom.wrappedValue > 1.0 else { return }
                                pan.wrappedValue = CGSize(width: v.translation.width, height: v.translation.height)
                            }
                    )
            }
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                .padding(8)
        }
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Reusable Finish Presets sheet for ScanStudio (Mac).
struct ScanPresetsSheet: View {
    @ObservedObject var m: Studio
    @ObservedObject var s: ScanSession
    @Environment(\.dismiss) private var dismiss

    @ViewState private var selectedGroup = "All"
    @ViewState private var createName = ""
    @ViewState private var createGroup = "General"
    @ViewState private var selectedGroups: Set<ScanFieldGroup> = [.tone]
    @ViewState private var savePreferredOutput = false
    @ViewState private var renamingID: String? = nil
    @ViewState private var renameText = ""
    @ViewState private var saveAsPreset: FinishPreset? = nil
    @ViewState private var saveAsName = ""
    @ViewState private var statusBanner: String? = nil

    private var preferredOutput: NegativeOutputCode? {
        s.isNegative ? NegativeOutputCode(rawValue: s.draftOutputCode) : nil
    }

    private var filteredPresets: [FinishPreset] {
        let all = m.presetLibrary.presets
        if selectedGroup == "All" { return all }
        return all.filter { $0.group == selectedGroup }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Finish Presets").font(.system(size: 16, weight: .semibold))
                    Text("Reusable Scan values only · Distinct from My Stock (material), Named Proof (one frame), and Export Recipe.")
                        .font(.system(size: 11)).foregroundStyle(silver)
                }
                Spacer()
                Button("Import…") {
                    if let res = m.importFinishPresetPanel() {
                        statusBanner = res.renamed
                            ? "Imported as renamed copy “\(res.preset.name)”."
                            : "Imported finish preset “\(res.preset.name)”."
                    } else if !m.libraryIssue.isEmpty {
                        statusBanner = m.libraryIssue
                        m.libraryIssue = ""
                    }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }

            if let msg = statusBanner {
                HStack {
                    Text(msg).font(.system(size: 11)).foregroundStyle(accent)
                    Spacer()
                    Button("Dismiss") { statusBanner = nil }.font(.system(size: 10)).buttonStyle(.plain)
                }
                .padding(8)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }

            // Active preset strength & management bar
            if let active = s.activePreset {
                let modified = s.isActivePresetModified
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Active: \(active.name)").font(.system(size: 12, weight: .semibold))
                        if modified {
                            Text("Modified").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(accent, in: Capsule())
                        }
                        Spacer()
                        Button("Reload") { s.reloadActivePreset() }
                        Button("Update") {
                            m.updateFinishPreset(active, from: s.draft)
                            if let refreshed = m.presetLibrary.presets.first(where: { $0.id == active.id }) {
                                s.syncUpdatedPreset(refreshed)
                            }
                            statusBanner = "Updated “\(active.name)”. Earlier edits remain unchanged."
                        }
                        Button("Save As…") {
                            saveAsPreset = active
                            saveAsName = "\(active.name) Copy"
                        }
                        Button("Clear") { s.clearActivePreset() }
                    }
                    HStack(spacing: 10) {
                        Text("Strength").font(.system(size: 11)).foregroundStyle(silver)
                        Slider(value: Binding(
                            get: { s.presetStrength },
                            set: { s.setPresetStrength($0) }
                        ), in: 0...1, onEditingChanged: { editing in
                            if !editing { s.endDrag() }
                        })
                        Text("\(Int((s.presetStrength * 100).rounded()))%")
                            .font(.system(size: 11).monospacedDigit()).frame(width: 38, alignment: .trailing)
                    }
                    HStack(spacing: 12) {
                        Text("Included: \(active.includedGroupsSummary.joined(separator: ", "))")
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.85))
                        if !active.untouchedGroupsSummary.isEmpty {
                            Text("Untouched: \(active.untouchedGroupsSummary.joined(separator: ", "))")
                                .font(.system(size: 10)).foregroundStyle(silver)
                        }
                    }
                    if s.isNegative, let pref = active.preferred_output, let output = NegativeOutputCode(rawValue: pref) {
                        Toggle("Use \(output.title) output",
                               isOn: Binding(
                                get: { s.includePresetOutput },
                                set: { s.setIncludePresetOutput($0, studio: m) }
                               ))
                            .toggleStyle(.checkbox).font(.system(size: 11))
                    }
                }
                .padding(10)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            // Personal default banner (opt-in, visible, reversible)
            if let def = m.presetLibrary.personalDefault {
                HStack {
                    Text("Personal default for future fresh scans: \(def.name) (stock defaults unchanged)")
                        .font(.system(size: 11)).foregroundStyle(silver)
                    Spacer()
                    Button("Clear default") { m.setPersonalDefaultPreset(id: nil) }
                        .font(.system(size: 11))
                }
                .padding(8)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }

            // Group filter + Preset list
            HStack(spacing: 6) {
                ForEach(["All"] + m.presetLibrary.groups, id: \.self) { grp in
                    let sel = selectedGroup == grp
                    Button { selectedGroup = grp } label: {
                        Text(grp).font(.system(size: 11, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? .black : silver)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(sel ? accent : Color.white.opacity(0.07), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if filteredPresets.isEmpty {
                        Text("No presets yet. Create one from selected fields of your current Scan finish below.")
                            .font(.system(size: 12)).foregroundStyle(silver).padding(.vertical, 16)
                    }
                    ForEach(filteredPresets) { preset in
                        let compatible = preset.supportsOutput(s.draftOutputCode)
                        let isDefault = m.presetLibrary.personalDefaultID == preset.id
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                if renamingID == preset.id {
                                    HStack(spacing: 6) {
                                        TextField("Name", text: $renameText).textFieldStyle(.roundedBorder).frame(width: 180)
                                        Button("Save") { m.renameFinishPreset(id: preset.id, to: renameText); renamingID = nil }
                                        Button("Cancel") { renamingID = nil }
                                    }
                                } else {
                                    HStack(spacing: 6) {
                                        Text(preset.name).font(.system(size: 12, weight: .semibold))
                                        Text(preset.group).font(.system(size: 10)).foregroundStyle(silver)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Color.white.opacity(0.07), in: Capsule())
                                        if isDefault {
                                            Text("Personal default").font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(accent, in: Capsule())
                                        }
                                    }
                                }
                                Text("Includes: \(preset.includedGroupsSummary.joined(separator: ", ")) · Untouched: \(preset.untouchedGroupsSummary.isEmpty ? "None" : preset.untouchedGroupsSummary.joined(separator: ", "))")
                                    .font(.system(size: 10)).foregroundStyle(silver)
                                if !compatible {
                                    Text("Not marked compatible with \(s.draftOutputCode)").font(.system(size: 10)).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            Button("Preview / Apply") {
                                s.selectFinishPreset(preset, studio: m)
                            }
                            .disabled(!compatible)
                            Menu("···") {
                                Button("Export .fcpreset.json…") { m.exportFinishPresetPanel(preset) }
                                Button("Rename") { renameText = preset.name; renamingID = preset.id }
                                Button(isDefault ? "Clear personal default" : "Set as personal default (future scans)") {
                                    m.setPersonalDefaultPreset(id: isDefault ? nil : preset.id)
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    if s.activePreset?.id == preset.id { s.detachActivePresetWithoutReverting() }
                                    m.deleteFinishPreset(id: preset.id)
                                    statusBanner = "Deleted “\(preset.name)”. Earlier edits and recipes stay intact."
                                }
                            }.menuStyle(.borderlessButton).fixedSize()
                        }
                        .padding(9)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
            .frame(minHeight: 170)

            Divider()

            // Create new preset from current Scan finish
            VStack(alignment: .leading, spacing: 8) {
                Text("Save current Scan fields as Finish Preset").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("Preset name", text: $createName).textFieldStyle(.roundedBorder)
                    TextField("Group", text: $createGroup).textFieldStyle(.roundedBorder).frame(width: 130)
                    Button("Save preset") {
                        do {
                            let res = try m.createFinishPreset(
                                name: createName, group: createGroup, from: s.draft,
                                groups: selectedGroups,
                                preferredOutput: savePreferredOutput ? preferredOutput?.rawValue : nil
                            )
                            createName = ""
                            statusBanner = res.renamed
                                ? "Saved as “\(res.preset.name)” (renamed to avoid conflict)."
                                : "Saved finish preset “\(res.preset.name)”."
                        } catch {
                            statusBanner = error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent).tint(accent)
                    .disabled(createName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedGroups.isEmpty)
                }
                HStack(spacing: 12) {
                    ForEach(ScanFieldGroup.allCases) { grp in
                        Toggle(grp.title, isOn: Binding(
                            get: { selectedGroups.contains(grp) },
                            set: { on in if on { selectedGroups.insert(grp) } else { selectedGroups.remove(grp) } }
                        ))
                        .toggleStyle(.checkbox).font(.system(size: 11))
                    }
                }
                if let preferredOutput {
                    Toggle("Save \(preferredOutput.title) as the preferred output", isOn: $savePreferredOutput)
                        .toggleStyle(.checkbox).font(.system(size: 11)).foregroundStyle(silver)
                }
            }
        }
        .padding(20)
        .frame(width: 720, height: 600)
        .background(graphite).foregroundStyle(.white).preferredColorScheme(.dark)
        .sheet(item: $saveAsPreset) { base in
            VStack(alignment: .leading, spacing: 12) {
                Text("Save Preset Copy").font(.system(size: 14, weight: .semibold))
                TextField("New preset name", text: $saveAsName).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { saveAsPreset = nil }
                    Button("Save") {
                        if let res = try? m.saveAsFinishPreset(name: saveAsName, group: base.group, basedOn: base, from: s.draft) {
                            s.syncUpdatedPreset(res.preset)
                            statusBanner = "Saved copy “\(res.preset.name)”."
                        }
                        saveAsPreset = nil
                    }.buttonStyle(.borderedProminent).tint(accent)
                }
            }
            .padding(18).frame(width: 340)
            .background(graphite).foregroundStyle(.white).preferredColorScheme(.dark)
        }
    }
}
