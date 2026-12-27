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
                Divider()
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
                        Text("Film long edge")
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
                    if session.edit.stockVariant == nil { effect("Halation", \.halation) }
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
            FinishScale(amount: amount, standard: standard) { next in
                var draft = value
                draft[keyPath: path] = next
                session.finishPreview = draft
            } commit: {
                session.commitFinish()
            } cancel: {
                session.finishPreview = nil
            }
            .accessibilityLabel(title + " amount")
            .accessibilityIdentifier("finish-" + title)
        }
    }
}

private struct FinishScale: View {
    let amount: Double
    let standard: Double
    let preview: (Double) -> Void
    let commit: () -> Void
    let cancel: () -> Void
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let length = max(1, geo.size.width - 12)
            Canvas { ctx, _ in
                for i in 0...40 {
                    let x = 6 + length * CGFloat(i) / 40
                    let h: CGFloat = i.isMultiple(of: 10) ? 17 : i.isMultiple(of: 5) ? 12 : 7
                    ctx.fill(Path(CGRect(x: x - 0.5, y: 21 - h / 2, width: 1, height: h)),
                             with: .color(.white.opacity(Double(i) <= amount * 20 ? 0.86 : 0.35)))
                }
                let reference = 6 + length * standard / 2
                ctx.fill(Path(ellipseIn: CGRect(x: reference - 1.5, y: 34, width: 3, height: 3)), with: .color(.silver))
                let x = 6 + length * amount / 2
                ctx.fill(Path(CGRect(x: x - 1.5, y: 7, width: 3, height: 28)), with: .color(.marker))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { gesture in
                    let n = (40 * (gesture.location.x - 6) / length).rounded() / 20
                    preview(min(2, max(0, n)))
                }
                .onEnded { _ in commit() })
            .onChange(of: dragging) { _, active in if !active { cancel() } }
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(String(format: "%.2f", amount))
        .accessibilityAdjustableAction { direction in
            preview(min(2, max(0, amount + (direction == .increment ? 0.05 : -0.05))))
            commit()
        }
    }
}

struct ExportPanel: View {
    let session: Session
    var onBatchExport: ((Bool) -> Void)? = nil
    @State private var format = Format.tiff
    @State private var sidecar = true
    @State private var pending = false
    @State private var error: String?
    @State private var output: [URL] = []
    private var hasLastBatchSetup: Bool { BatchExportSetup.loadLast() != nil }
    var body: some View {
        ToolPanel(width: 386) {
            VStack(alignment: .leading, spacing: 18) {
                PanelHeading(title: "Export print", caption: session.frame.name)
                HStack(spacing: 14) {
                    PrintThumbnail(print: session.printView(), width: 106, height: 74)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(session.filmName).font(.body.weight(.medium))
                        Text("\(Int(session.printSize.width)) × \(Int(session.printSize.height)) px").monospacedDigit()
                        Text("\(format == .jpeg ? 8 : 16)-bit sRGB").foregroundStyle(Color.silver)
                    }.font(.subheadline)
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
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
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
                        Task {
                            do { output = try await Darkroom.shared.export(session.frame, session.edit, format: format, sidecar: sidecar) }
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
