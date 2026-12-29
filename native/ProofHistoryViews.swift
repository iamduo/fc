import AppKit
import SwiftUI

/// Mac darkroom sheet for persistent per-frame Edit History, Named Proofs, and Pin & Compare.
struct ProofsHistorySheet: View {
    @ObservedObject var m: Studio
    let scan: ScanSession?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var selectedTab = 0 // 0: Named Proofs, 1: History, 2: Other Frames
    @ViewState private var newProofName = ""
    @ViewState private var renamingID: String? = nil
    @ViewState private var renameText = ""
    @ViewState private var feedback: String? = nil
    @ViewState private var pendingRestore: RestoreTarget? = nil
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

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
            ? "Save the current Finish draft as a proof without applying it to the photograph."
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
            OpticalSheetHeader(code: "01 / ARCHIVAL LEDGER", title: "Proofs & History", subtitle: proofHelp) {
                HStack(spacing: 8) {
                    if m.pinnedProof != nil {
                        OpticalSecondaryButton(title: "Unpin", active: true, height: 30) { m.unpinProof() }
                    }
                    OpticalSecondaryButton(title: "Done", height: 30) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            OpticalHairline()

            if let fb = feedback {
                HStack {
                    Text(fb).font(.system(size: 11)).foregroundStyle(p.signal)
                    Spacer()
                    Button("Dismiss") { feedback = nil }.font(.system(size: 10)).foregroundStyle(p.inkSecondary).buttonStyle(.plain)
                }
                .padding(8)
                .background(p.signal.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }

            // Save current state as Named Proof
            HStack(spacing: 8) {
                TextField("Name this proof (e.g. Warm Portrait Print)", text: $newProofName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.ink)
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.lineStrong, lineWidth: 0.75))
                OpticalPrimaryButton(
                    title: scan == nil ? "Save named proof" : "Save draft as proof",
                    disabled: !m.hasImage || !outputReady,
                    height: 32,
                    action: saveProof
                )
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
        .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .alert("Restore and close Finish?", isPresented: Binding(
            get: { pendingRestore != nil },
            set: { if !$0 { pendingRestore = nil } }
        ), presenting: pendingRestore) { target in
            Button("Restore and close Finish", role: .destructive) { restore(target) }
            Button("Cancel", role: .cancel) {}
        } message: { target in
            Text("Restoring “\(target.title)” discards the open Finish draft. Save the draft as a proof first if you want to keep it.")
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
                .font(.system(size: 12)).foregroundStyle(p.inkSecondary)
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
                                OpticalPrimaryButton(title: "Save", height: 24) {
                                    m.renameNamedProof(id: proof.id, to: renameText)
                                    renamingID = nil
                                }
                                OpticalSecondaryButton(title: "Cancel", height: 24) { renamingID = nil }
                            }
                        } else {
                            HStack(spacing: 6) {
                                Text(proof.name).font(.system(size: 13, weight: .medium)).foregroundStyle(p.ink)
                                if isPinned {
                                    OpticalTag(text: "PINNED", highlighted: true)
                                }
                                if proof.hasScan {
                                    OpticalTag(text: "FINISH V\(proof.schemaVersion)")
                                }
                            }
                        }
                        Text("\(proof.stockName) · \(proof.outputLabel) · \(proof.created.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(p.inkSecondary)
                        if let reason = avail.reason {
                            Text("Unavailable: \(reason)")
                                .font(.system(size: 10)).foregroundStyle(p.signal)
                        }
                    }
                    Spacer()
                    OpticalSecondaryButton(title: isPinned ? "Unpin" : "Pin", active: isPinned, disabled: !avail.isAvailable && !isPinned, height: 26) {
                        if isPinned { m.unpinProof() }
                        else { m.pinNamedProof(proof); dismiss() }
                    }
                    OpticalSecondaryButton(title: "Restore", disabled: !avail.isAvailable, height: 26) { requestRestore(.proof(proof)) }
                    Menu("···") {
                        Button("Rename") { renameText = proof.name; renamingID = proof.id }
                        Button("Duplicate") { _ = m.duplicateNamedProof(id: proof.id) }
                        Divider()
                        Button("Delete", role: .destructive) { m.deleteNamedProof(id: proof.id) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                .padding(10)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isPinned ? p.signal.opacity(0.7) : p.line, lineWidth: isPinned ? 1 : 0.75))
            }
        }
    }

    @ViewBuilder private var historyList: some View {
        if record.entries.isEmpty {
            Text("Committed edits for this photograph are recorded here and preserved across restarts.")
                .font(.system(size: 12)).foregroundStyle(p.inkSecondary)
                .padding(.vertical, 24)
        } else {
            ForEach(record.entries) { entry in
                let avail = m.availability(for: entry)
                let isPinned = m.pinnedProof?.id == "history:\(entry.id)"
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.label).font(.system(size: 12, weight: .medium)).foregroundStyle(p.ink)
                        Text("\(entry.stockName) · \(entry.outputLabel) · \(entry.timestamp.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(p.inkSecondary)
                        if let reason = avail.reason {
                            Text("Unavailable: \(reason)").font(.system(size: 10)).foregroundStyle(p.signal)
                        }
                    }
                    Spacer()
                    OpticalSecondaryButton(title: isPinned ? "Unpin" : "Pin", active: isPinned, disabled: !avail.isAvailable && !isPinned, height: 26) {
                        if isPinned { m.unpinProof() }
                        else { m.pinHistoryEntry(entry); dismiss() }
                    }
                    OpticalSecondaryButton(title: "Restore", disabled: !avail.isAvailable, height: 26) { requestRestore(.history(entry)) }
                }
                .padding(9)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isPinned ? p.signal.opacity(0.7) : p.line, lineWidth: 0.75))
            }
        }
    }

    @ViewBuilder private var otherFramesList: some View {
        if otherFrames.isEmpty {
            Text("Import additional photographs into the library to pin another frame beside the working image.")
                .font(.system(size: 12)).foregroundStyle(p.inkSecondary)
                .padding(.vertical, 24)
        } else {
            ForEach(otherFrames) { frame in
                let isPinned = m.pinnedProof?.id == "frame:\(frame.id)"
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(frame.url.lastPathComponent).font(.system(size: 12, weight: .medium)).foregroundStyle(p.ink)
                        Text("\(frame.edit.stockName) · \(frame.edit.outputCaption)")
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(p.inkSecondary)
                    }
                    Spacer()
                    OpticalSecondaryButton(title: isPinned ? "Unpin" : "Pin beside working", active: isPinned, height: 26) {
                        if isPinned { m.unpinProof() }
                        else { m.pinOtherFrame(frame.id); dismiss() }
                    }
                }
                .padding(9)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isPinned ? p.signal.opacity(0.7) : p.line, lineWidth: 0.75))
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
    @Environment(\.opticalLightTable) private var lightTable
    @ViewState private var sharedZoom: CGFloat = 1.0
    @ViewState private var sharedPan: CGSize = .zero
    @ViewState private var pinnedZoom: CGFloat = 1.0
    @ViewState private var pinnedPan: CGSize = .zero
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(p.signal)
                    Text("\(pinnedRef.kind.rawValue): \(pinnedRef.title)")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(p.ink)
                    Text("· \(pinnedRef.subtitle)").font(.system(size: 11)).foregroundStyle(p.inkSecondary)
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
                        .foregroundStyle(p.ink)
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

                    OpticalSecondaryButton(title: "Unpin", height: 24) { m.unpinProof() }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.7))

            if let err = m.pinnedProofError {
                Text(err).font(.system(size: 12)).foregroundStyle(p.signal).padding(16)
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
    @Environment(\.opticalLightTable) private var lightTable
    private var p: OpticalPalette { OpticalPalette(lightTable: lightTable) }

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
            OpticalSheetHeader(
                code: "01 / FINISH PRESETS",
                title: "Finish Presets",
                subtitle: "Reuse tone, color and detail adjustments across photographs. Save a named proof to keep an entire edit."
            ) {
                HStack(spacing: 8) {
                    OpticalSecondaryButton(title: "Import…", icon: "square.and.arrow.down", height: 30) {
                        if let res = m.importFinishPresetPanel() {
                            statusBanner = res.renamed
                                ? "Imported as renamed copy “\(res.preset.name)”."
                                : "Imported finish preset “\(res.preset.name)”."
                        } else if !m.libraryIssue.isEmpty {
                            statusBanner = m.libraryIssue
                            m.libraryIssue = ""
                        }
                    }
                    OpticalSecondaryButton(title: "Done", height: 30) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            OpticalHairline()

            if let msg = statusBanner {
                HStack {
                    Text(msg).font(.system(size: 11)).foregroundStyle(p.signal)
                    Spacer()
                    Button("Dismiss") { statusBanner = nil }.font(.system(size: 10)).foregroundStyle(p.inkSecondary).buttonStyle(.plain)
                }
                .padding(8)
                .background(p.signal.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }

            // Active preset strength & management bar
            if let active = s.activePreset {
                activePresetBar(active)
            }

            // Personal default banner (opt-in, visible, reversible)
            if let def = m.presetLibrary.personalDefault {
                HStack {
                    Text("Personal default · \(def.name) · Applies when you start a new finish")
                        .font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                    Spacer()
                    OpticalSecondaryButton(title: "Clear default", height: 24) { m.setPersonalDefaultPreset(id: nil) }
                }
                .padding(8)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.line, lineWidth: 0.7))
            }

            // Group filter + Preset list
            HStack(spacing: 6) {
                ForEach(["All"] + m.presetLibrary.groups, id: \.self) { grp in
                    let sel = selectedGroup == grp
                    Button { selectedGroup = grp } label: {
                        Text(grp).font(.system(size: 11, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? p.invInk : p.inkSecondary)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(sel ? p.invBg : p.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(sel ? p.invBg : p.line, lineWidth: 0.7))
                    }.buttonStyle(.plain)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if filteredPresets.isEmpty {
                        Text("No presets yet. Choose which adjustments to save from your current draft below.")
                            .font(.system(size: 12)).foregroundStyle(p.inkSecondary).padding(.vertical, 16)
                    }
                    ForEach(filteredPresets) { preset in
                        let compatible = preset.supportsOutput(s.draftOutputCode)
                        let isDefault = m.presetLibrary.personalDefaultID == preset.id
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                if renamingID == preset.id {
                                    HStack(spacing: 6) {
                                        TextField("Name", text: $renameText).textFieldStyle(.roundedBorder).frame(width: 180)
                                        OpticalPrimaryButton(title: "Save", height: 24) { m.renameFinishPreset(id: preset.id, to: renameText); renamingID = nil }
                                        OpticalSecondaryButton(title: "Cancel", height: 24) { renamingID = nil }
                                    }
                                } else {
                                    HStack(spacing: 6) {
                                        Text(preset.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.ink)
                                        OpticalTag(text: preset.group.uppercased())
                                        if isDefault {
                                            OpticalTag(text: "DEFAULT", highlighted: true)
                                        }
                                    }
                                }
                                Text("Includes: \(preset.includedGroupsSummary.joined(separator: ", ")) · Untouched: \(preset.untouchedGroupsSummary.isEmpty ? "None" : preset.untouchedGroupsSummary.joined(separator: ", "))")
                                    .font(.system(size: 10)).foregroundStyle(p.inkSecondary)
                                if !compatible {
                                    Text("Not marked compatible with \(s.draftOutputCode)").font(.system(size: 10)).foregroundStyle(p.signal)
                                }
                            }
                            Spacer()
                            OpticalSecondaryButton(title: "Preview / Apply", active: s.activePreset?.id == preset.id, disabled: !compatible, height: 26) {
                                s.selectFinishPreset(preset, studio: m)
                            }
                            Menu("···") {
                                Button("Export .fcpreset.json…") { m.exportFinishPresetPanel(preset) }
                                Button("Rename") { renameText = preset.name; renamingID = preset.id }
                                Button(isDefault ? "Clear personal default" : "Set as default for new finishes") {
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
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(p.line, lineWidth: 0.75))
                    }
                }
            }
            .frame(minHeight: 170)

            OpticalHairline()

            // Create a preset from the current Finish draft.
            VStack(alignment: .leading, spacing: 8) {
                Text("Save selected adjustments as a preset").font(.system(size: 12, weight: .semibold)).foregroundStyle(p.ink)
                HStack(spacing: 8) {
                    TextField("Preset name", text: $createName)
                        .textFieldStyle(.plain)
                        .foregroundStyle(p.ink)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.lineStrong, lineWidth: 0.75))
                    TextField("Group", text: $createGroup)
                        .textFieldStyle(.plain)
                        .foregroundStyle(p.ink)
                        .padding(.horizontal, 10).frame(width: 130, height: 30)
                        .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.lineStrong, lineWidth: 0.75))
                    OpticalPrimaryButton(
                        title: "Save preset",
                        disabled: createName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedGroups.isEmpty,
                        height: 30
                    ) {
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
                        .toggleStyle(.checkbox).font(.system(size: 11)).foregroundStyle(p.inkSecondary)
                }
            }
        }
        .padding(20)
        .frame(width: 720, height: 600)
        .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
        .preferredColorScheme(lightTable ? .light : .dark)
        .environment(\.opticalLightTable, lightTable)
        .sheet(item: $saveAsPreset) { base in
            VStack(alignment: .leading, spacing: 12) {
                OpticalSectionHeader(title: "DUPLICATE PRESET", detail: base.group)
                TextField("New preset name", text: $saveAsName)
                    .textFieldStyle(.plain).foregroundStyle(p.ink)
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.lineStrong, lineWidth: 0.75))
                HStack {
                    Spacer()
                    OpticalSecondaryButton(title: "Cancel", height: 28) { saveAsPreset = nil }
                    OpticalPrimaryButton(title: "Save", height: 28) {
                        if let res = try? m.saveAsFinishPreset(name: saveAsName, group: base.group, basedOn: base, from: s.draft) {
                            s.syncUpdatedPreset(res.preset)
                            statusBanner = "Saved copy “\(res.preset.name)”."
                        }
                        saveAsPreset = nil
                    }
                }
            }
            .padding(18).frame(width: 340)
            .background(p.bg).foregroundStyle(p.ink).tint(p.signal)
            .preferredColorScheme(lightTable ? .light : .dark)
            .environment(\.opticalLightTable, lightTable)
        }
    }

    @ViewBuilder private func activePresetBar(_ active: FinishPreset) -> some View {
        let modified = s.isActivePresetModified
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Active: \(active.name)").font(.system(size: 12, weight: .semibold)).foregroundStyle(p.ink)
                if modified {
                    OpticalTag(text: "MODIFIED", highlighted: true)
                }
                Spacer()
                OpticalSecondaryButton(title: "Reload", height: 24) { s.reloadActivePreset() }
                OpticalSecondaryButton(title: "Update", height: 24) {
                    m.updateFinishPreset(active, from: s.draft)
                    if let refreshed = m.presetLibrary.presets.first(where: { $0.id == active.id }) {
                        s.syncUpdatedPreset(refreshed)
                    }
                    statusBanner = "Updated “\(active.name)”. Earlier edits remain unchanged."
                }
                OpticalSecondaryButton(title: "Save As…", height: 24) {
                    saveAsPreset = active
                    saveAsName = "\(active.name) Copy"
                }
                OpticalSecondaryButton(title: "Clear", height: 24) { s.clearActivePreset() }
            }
            HStack(spacing: 10) {
                Text("STRENGTH").font(.system(size: 9.5, weight: .semibold, design: .monospaced)).foregroundStyle(p.inkSecondary)
                CalibratedScale(
                    value: s.presetStrength,
                    range: 0...1,
                    defaultValue: 1.0,
                    step: 0.01,
                    majorCount: 4,
                    minorPerMajor: 5,
                    height: 22,
                    focused: abs(s.presetStrength - 1.0) > 0.005,
                    onPreview: { s.setPresetStrength($0) },
                    onCommit: { s.endDrag() }
                )
                Text("\(Int((s.presetStrength * 100).rounded()))%")
                    .font(.system(size: 11, design: .monospaced)).monospacedDigit().foregroundStyle(p.ink).frame(width: 38, alignment: .trailing)
            }
            HStack(spacing: 12) {
                Text("Included: \(active.includedGroupsSummary.joined(separator: ", "))")
                    .font(.system(size: 10)).foregroundStyle(p.ink)
                if !active.untouchedGroupsSummary.isEmpty {
                    Text("Untouched: \(active.untouchedGroupsSummary.joined(separator: ", "))")
                        .font(.system(size: 10)).foregroundStyle(p.inkSecondary)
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
        .background(p.signal.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(p.signal.opacity(0.35), lineWidth: 0.75))
    }
}
