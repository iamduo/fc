import SwiftUI

struct FinishPanel: View {
    let session: Session
    var embedded = false
    var showHeading = true
    private var value: Finish { session.finishPreview ?? session.edit.finish }
    private let gates = FilmOptions.gates

    private var isDefault: Bool {
        value == Finish() && session.edit.lens == nil && session.edit.oneLight != true
            && session.stock.overridePaper(session.edit.paper) == nil && session.edit.stockGrain != true
            && (!session.stock.slide || session.edit.lightbox)
    }

    var body: some View {
        Group {
            if embedded { panel }
            else { ToolPanel { panel } }
        }
        .onDisappear { session.finishPreview = nil }
    }

    private var resetButton: some View {
        Button("Reset") {
            session.update {
                $0.finish = Finish(); $0.lens = nil; $0.oneLight = nil; $0.paper = nil; $0.stockGrain = nil
                if $0.parentStock.slide { $0.slideView = "lightbox" }
            }
        }
        .frame(minHeight: 44).foregroundStyle(Color.marker)
        .disabled(isDefault)
        .opacity(isDefault ? 0.45 : 1)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showHeading {
                HStack {
                    PanelHeading(title: "Film finish", caption: session.filmName)
                    if session.stock.id != "neutral" { resetButton }
                }
            } else if session.stock.id != "neutral" && !isDefault {
                HStack {
                    Text(session.filmName).font(.subheadline).foregroundStyle(Color.silver)
                    Spacer()
                    resetButton
                }
            }
            if session.stock.id == "neutral" {
                Text("Select a film to adjust grain, halation and diffusion.")
                    .foregroundStyle(Color.silver).fixedSize(horizontal: false, vertical: true)
            } else {
                SpectralFilters(
                    mounted: Binding(get: { session.edit.lens }, set: { lens in
                        session.update { $0.lens = lens }
                    }),
                    stockID: session.stock.id
                ) {
                    let port = Viewport(size: .zero, aspect: session.aspect)
                    session.printView(crop: port.crop(point: session.point, tileAspect: 1))
                }
                Hairline()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Lab balance")
                        Spacer()
                        if !session.frame.raw {
                            Text("Requires RAW").font(.subheadline).foregroundStyle(Color.silver)
                        }
                    }
                    HStack(spacing: 0) {
                        PanelOption(title: "Balanced", selected: session.edit.oneLight != true) {
                            session.update { $0.oneLight = nil }
                        }
                        PanelOption(title: "One-light", selected: session.edit.oneLight == true) {
                            session.update { $0.oneLight = true }
                        }
                        .disabled(!session.frame.raw)
                    }
                    .opacity(session.frame.raw ? 1 : 0.45)
                }
                if session.stock.slide {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Slide view")
                        SlideViewPicker(selection: Binding(get: { session.edit.effectiveSlideView }, set: { view in
                            session.update { $0.slideView = view }
                        }))
                    }
                } else if session.stock.paper {
                    let activePaper = session.stock.effectivePaper(session.edit.paper)
                    let defaultPaper = session.stock.defaultPaper ?? "endura"
                    let options = [
                        ("endura", "Endura"), ("crystal_archive", "Crystal Archive"),
                        ("kodak_2383", "Kodak 2383"), ("lab_scan_m", "Lab Scan M"),
                    ]
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Output")
                        VStack(spacing: 0) {
                            ForEach(0..<2) { row in
                                HStack(spacing: 0) {
                                    ForEach(options.dropFirst(row * 2).prefix(2), id: \.0) { code, title in
                                        PanelOption(title: title, selected: activePaper == code) {
                                            session.update { $0.paper = (code == defaultPaper) ? nil : code }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                GeometryReader { geo in
                    let port = Viewport(size: geo.size, aspect: session.aspect)
                    let crop = port.crop(point: session.point, tileAspect: geo.size.width / geo.size.height)
                    session.printView(crop: crop).allowsHitTesting(false)
                }.frame(height: 86)
                VStack(spacing: 3) {
                    HStack {
                        Text("Film format")
                        Spacer()
                        Text(String(format: "%g mm", value.gate_mm))
                            .font(.system(.subheadline, design: .monospaced)).foregroundStyle(Color.marker)
                    }
                    HStack(spacing: 0) {
                        ForEach(gates, id: \.self) { mm in
                            let selected = Double(mm) == value.gate_mm
                            Button { session.update { $0.finish.gate_mm = Double(mm) } } label: {
                                Text("\(mm)").font(.system(size: 15, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.white : .silver)
                                    .frame(maxWidth: .infinity).frame(height: 44)
                                    .contentShape(Rectangle())
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(selected ? Color.marker : .rule).frame(height: selected ? 2 : 0.5)
                                    }
                            }
                            .accessibilityLabel("\(mm) mm")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                VStack(spacing: 2) {
                    effect("Grain", \.grain)
                    if session.edit.supportsHalation { effect("Halation", \.halation) }
                    effect("Diffusion", \.diffusion)
                }
                if session.stock.slide && session.edit.virtual == nil && session.edit.stockVariant == nil && session.edit.versions.supportsStockGrain {
                    HStack {
                        Text("Stock grain · Experimental")
                        Spacer()
                        PanelSwitch(label: "Stock grain", enabled: .init(get: { session.edit.stockGrain == true },
                            set: { on in session.update { $0.stockGrain = on ? true : nil } }))
                    }
                }
            }
        }.font(.system(size: 16, weight: .medium)).padding(20)
    }

    private func effect(_ title: String, _ path: WritableKeyPath<Finish, Double>) -> some View {
        let amount = value[keyPath: path]
        let standard = Finish()[keyPath: path]
        let changed = abs(amount - standard) > 0.001
        return VStack(spacing: -5) {
            HStack {
                Text(title)
                Spacer()
                Button {
                    session.update { $0.finish[keyPath: path] = standard }
                } label: {
                    HStack(spacing: 8) {
                        if changed { Image(systemName: "arrow.counterclockwise").font(.caption) }
                        Text(String(format: "%.2f×", amount)).font(.system(.subheadline, design: .monospaced))
                    }
                    .frame(minWidth: 72, minHeight: 38, alignment: .trailing).contentShape(Rectangle())
                    .foregroundStyle(changed ? Color.marker : .silver)
                }.accessibilityLabel("Reset " + title)
            }
            CalibratedScale(
                value: amount,
                range: 0...2,
                defaultValue: standard,
                step: 0.05,
                majorCount: 4,
                minorPerMajor: 10,
                height: 44,
                onPreview: { next in
                    var draft = value
                    draft[keyPath: path] = next
                    session.finishPreview = draft
                },
                onCommit: {
                    session.commitFinish()
                },
                onCancel: {
                    session.finishPreview = nil
                }
            )
            .accessibilityLabel(title + " amount")
            .accessibilityIdentifier("finish-" + title)
        }
    }
}

struct ExportPanel: View {
    let session: Session
    var onBatchExport: ((Bool) -> Void)? = nil
    @State private var format = Format.tiff
    @State private var options = ExportOptions()
    @State private var sidecar = true
    @State private var pending = false
    @State private var error: String?
    @State private var output: [URL] = []
    private var hasLastBatchSetup: Bool { BatchExportSetup.loadLast() != nil }
    private var exportDimensions: CGSize { options.resolvedDimensions(for: session.printSize) }
    var body: some View {
        ToolPanel(width: 400) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PanelHeading(title: "Export print", caption: session.frame.name)
                    HStack(spacing: 14) {
                        PrintThumbnail(print: session.printView(), width: 106, height: 74)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(session.filmName).font(.body.weight(.medium))
                            Text("\(Int(exportDimensions.width)) × \(Int(exportDimensions.height)) px").monospacedDigit()
                            Text("\(format == .jpeg ? 8 : 16)-bit sRGB").foregroundStyle(Color.silver)
                        }.font(.subheadline)
                    }
                    if let meta = ExportMetadata.summary(for: session.frame.url) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let cam = meta.camera { Text(cam).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85)) }
                            if let lens = meta.lens { Text(lens).font(.caption).foregroundStyle(Color.silver) }
                            if let exp = meta.exposureLine { Text(exp).font(.caption.monospacedDigit()).foregroundStyle(Color.silver) }
                            if let dt = meta.captureDate { Text("Captured " + dt).font(.caption).foregroundStyle(Color.silver) }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        SectionCaption("File format")
                        HStack(spacing: 0) {
                            ForEach(Format.allCases, id: \.self) { item in
                                PanelOption(title: item.rawValue, selected: format == item,
                                            detail: item == .jpeg ? "8-bit" : "16-bit") {
                                    format = item
                                }.accessibilityIdentifier("format-" + item.rawValue)
                            }
                        }
                    }.disabled(pending)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            SectionCaption("Long edge")
                            Spacer()
                            Text(ExportOptions.edgeLabel(options.outputEdge))
                                .font(.caption.monospaced()).foregroundStyle(Color.marker)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                            ForEach(ExportOptions.edgePresets, id: \.self) { edge in
                                let active = options.outputEdge == edge
                                Button { options.outputEdge = edge } label: {
                                    Text(ExportOptions.edgeLabel(edge))
                                        .font(.caption.weight(active ? .semibold : .medium))
                                        .foregroundStyle(active ? .black : .white)
                                        .frame(maxWidth: .infinity).frame(height: 34)
                                        .background(active ? Color.marker : Color.white.opacity(0.06),
                                                    in: RoundedRectangle(cornerRadius: 7))
                                }
                                .accessibilityIdentifier("export-edge-\(edge)")
                            }
                        }
                    }.disabled(pending)
                    if format == .jpeg {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                SectionCaption("JPEG quality")
                                Spacer()
                                Text("\(options.clampedQuality)%")
                                    .font(.caption.monospacedDigit()).foregroundStyle(Color.marker)
                            }
                            CalibratedScale(
                                value: Double(options.clampedQuality),
                                range: 60...100,
                                defaultValue: 96,
                                step: 1,
                                majorCount: 4,
                                minorPerMajor: 5,
                                height: 40,
                                onPreview: { options.jpegQuality = Int($0.rounded()) },
                                onCommit: {},
                                onCancel: {}
                            )
                            .accessibilityLabel("JPEG quality")
                            .accessibilityIdentifier("export-jpeg-quality")
                        }.disabled(pending)
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Preserve EXIF metadata").font(.body.weight(.medium))
                            Text("Capture date, camera, lens, GPS").font(.footnote).foregroundStyle(Color.silver)
                        }
                        Spacer()
                        PanelSwitch(label: "Preserve EXIF metadata", enabled: $options.preserveMetadata)
                    }.disabled(pending)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Include recipe").font(.body.weight(.medium))
                            Text(".film.json").font(.footnote.monospaced()).foregroundStyle(Color.silver)
                        }
                        Spacer()
                        PanelSwitch(label: "Recipe", enabled: $sidecar)
                    }.disabled(pending)
                    if let error { Text(error).font(.footnote).foregroundStyle(Color.marker) }
                    if pending {
                        HStack { ProgressView(); Text("Developing full resolution…") }
                            .frame(maxWidth: .infinity).frame(height: 50)
                    } else {
                        Button {
                            pending = true
                            error = nil
                            let chosen = options
                            Task {
                                do { output = try await Darkroom.shared.export(session.frame, session.edit, format: format, sidecar: sidecar, options: chosen) }
                                catch { self.error = error.localizedDescription }
                                pending = false
                            }
                        } label: {
                            Label("Save or share", systemImage: "square.and.arrow.up")
                                .font(.body.weight(.semibold)).foregroundStyle(.black)
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .background(Color.marker, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    if let onBatchExport {
                        Divider().overlay(Color.rule)
                        VStack(spacing: 8) {
                            Button {
                                onBatchExport(false)
                            } label: {
                                HStack {
                                    Label("Batch Export…", systemImage: "square.and.arrow.up.on.square")
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.silver)
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12).frame(height: 42)
                                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .disabled(pending)
                            .accessibilityIdentifier("studio-batch-export")
                            if hasLastBatchSetup {
                                Button {
                                    onBatchExport(true)
                                } label: {
                                    HStack {
                                        Label("Repeat last export…", systemImage: "arrow.clockwise")
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.silver)
                                    }
                                    .foregroundStyle(Color.marker)
                                    .padding(.horizontal, 12).frame(height: 42)
                                    .background(Color.marker.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.marker.opacity(0.35), lineWidth: 0.75))
                                }
                                .disabled(pending)
                                .accessibilityIdentifier("studio-repeat-last-export")
                            }
                        }
                    }
                }.padding(20)
            }
        }
        .interactiveDismissDisabled(pending)
        .sheet(isPresented: Binding(get: { !output.isEmpty }, set: { if !$0 { output = [] } })) {
            ActivitySheet(urls: output)
        }
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            if let url = urls.first { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        }
        return sheet
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
