import SwiftUI

struct FinishPanel: View {
    let session: Session
    @State private var draft: Finish?
    var value: Finish { draft ?? session.edit.finish }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Film finish").font(.title3.weight(.semibold))
                    Spacer()
                    Button("Reset") { session.update { $0.finish = Finish(); $0.filter = false } }
                        .foregroundStyle(Color.marker)
                }
                if session.stock.id == "neutral" {
                    Text("Neutral shows the source with a display shoulder. Select a film to adjust its physical finish.")
                        .foregroundStyle(Color.silver)
                } else {
                    HStack {
                        Text("Film long edge")
                        Spacer()
                        Menu(String(format: "%.0f mm", value.gate_mm)) {
                            ForEach([16, 24, 36, 56, 69, 90, 120], id: \.self) { mm in
                                Button("\(mm) mm") { session.update { $0.finish.gate_mm = Double(mm) } }
                            }
                        }.foregroundStyle(Color.marker)
                    }
                    Divider()
                    effect("Grain", \.grain)
                    effect("Halation", \.halation)
                    effect("Diffusion", \.diffusion)
                    if session.stock.slide {
                        Divider()
                        Toggle("81C warming filter", isOn: .init(get: { session.edit.filter }, set: { enabled in
                            session.update { $0.filter = enabled }
                        }))
                        Text("Lab Tech meters the scene before the filter.").font(.caption).foregroundStyle(Color.silver)
                    }
                }
                Text(session.stock.revision).font(.caption.monospaced()).foregroundStyle(Color.silver)
            }.padding(22)
        }.frame(idealWidth: 330, idealHeight: session.stock.slide ? 486 : 408).tint(.marker)
    }
    func effect(_ title: String, _ path: WritableKeyPath<Finish, Double>) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(value[keyPath: path], format: .number.precision(.fractionLength(2))).monospacedDigit()
            }
            Slider(value: Binding(get: { value[keyPath: path] }, set: { n in
                var next = value
                next[keyPath: path] = n
                draft = next
            }), in: 0...2, step: 0.05) { editing in
                if !editing, let draft { session.update { $0.finish = draft }; self.draft = nil }
            }.accessibilityLabel(title)
        }
    }
}

struct ExportPanel: View {
    let session: Session
    @State private var format = Format.tiff
    @State private var sidecar = true
    @State private var pending = false
    @State private var error: String?
    @State private var output: [URL] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Export print").font(.title3.weight(.semibold))
            Text("\(session.frame.width) × \(session.frame.height)  ·  \(format == .jpeg ? 8 : 16)-bit sRGB")
                .font(.subheadline.monospacedDigit()).foregroundStyle(Color.silver)
            Picker("File format", selection: $format) {
                ForEach(Format.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).disabled(pending)
            Toggle("Include .film.json recipe", isOn: $sidecar).disabled(pending)
            if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            if pending {
                HStack { ProgressView(); Text("Developing full resolution…") }.frame(height: 44)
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
                    Label("Save or share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(.marker).foregroundStyle(.black)
            }
        }
        .padding(22).frame(idealWidth: 330)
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
