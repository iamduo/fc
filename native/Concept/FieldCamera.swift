import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Viewfinder: View {
    @ObservedObject var m: Studio
    @Binding var focused: Bool
    @Environment(\.displayScale) var scale

    static let views = [
        ("current", "Develop", "rectangle"),
        ("unassisted", "Without assist", "circle.lefthalf.filled"),
        ("compare", "Four views", "square.grid.2x2"),
        ("strips", "Test strips", "rectangle.split.3x1"),
        ("proof", "Final proof", "checkmark.seal")
    ]
    var mode: String { m.mode == "detail" ? m.detailOrigin : m.mode }
    var status: String {
        if m.exporting { return "Exporting" }
        if m.refining { return "Refining" }
        if m.waiting { return "Developing" }
        if !m.error.isEmpty { return "Check edit" }
        if !m.hasImage { return "Standby" }
        if m.mode == "detail" { return "Detail" }
        return Self.views.first { $0.0 == mode }?.1 ?? "Develop"
    }

    var viewKeys: some View {
        VStack(spacing: 12) {
            ForEach(Self.views, id: \.0) { view in
                let selected = mode == view.0
                Button { m.setMode(view.0) } label: {
                    Image(systemName: view.2).font(.system(size: 17, weight: .regular))
                        .frame(width: Field.rail, height: 38)
                        .foregroundStyle(selected ? .white : Field.silver)
                        .overlay(alignment: .leading) {
                            if selected { Capsule().fill(Field.lamp).frame(width: 3, height: 19).padding(.leading, 4) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(view.1)
                    .accessibilityLabel(view.1).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(width: Field.rail)
    }
    var zoomKeys: some View {
        let detail = m.mode == "detail"
        let inspection = m.inspection
        return VStack(spacing: 8) {
            Button { m.stepZoom(inward: true) } label: {
                Image(systemName: "plus").frame(width: 38, height: 36).contentShape(Rectangle())
            }.keyboardShortcut("=").help("Zoom in (⌘=)").accessibilityLabel("Zoom in")
                .disabled(inspection.step(inward: true, fromFit: !detail) == nil)
            Menu {
                ForEach(inspection.levels, id: \.self) { level in
                    Button("\(Int(level * 100))%") { m.magnify(level) }
                }
            } label: {
                Text(String(format: "%.0f%%", 100 * (detail ? m.zoom : inspection.fit)))
                    .font(Field.data)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Zoom level")
            Button { m.stepZoom(inward: false) } label: {
                Image(systemName: "minus").frame(width: 38, height: 36).contentShape(Rectangle())
            }.keyboardShortcut("-").help("Zoom out (⌘−)").accessibilityLabel("Zoom out")
                .disabled(!detail || (inspection.fit >= 1 && m.zoom <= 1))
            Rectangle().fill(Field.gray(64)).frame(width: 18, height: 1).padding(.vertical, 5)
            Button { m.fitPhoto() } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left").frame(width: 38, height: 32)
                    .foregroundStyle(detail ? Field.silver : .white).contentShape(Rectangle())
            }.keyboardShortcut("0").help("Fit (⌘0)").accessibilityLabel("Fit")
            Button { m.magnify(1) } label: {
                Text("1:1").font(Field.data).frame(width: 38, height: 32).contentShape(Rectangle())
                    .foregroundStyle(detail && m.zoom == 1 ? Field.lamp : Field.silver)
            }.keyboardShortcut("1").help("Actual pixels (⌘1)").accessibilityLabel("Actual pixels")
        }.buttonStyle(.plain).frame(width: Field.rail).foregroundStyle(Field.silver)
            .disabled(!m.canInspect).opacity(m.canInspect ? 1 : 0.35)
    }
    @ViewBuilder var image: some View {
        let sheet = m.presentation
        if m.mode == "detail" && m.hasImage {
            GeometryReader { geo in
                let area = m.inspection.bounds
                InspectionSurface(studio: m, scale: scale)
                    .frame(width: area.width / scale, height: area.height / scale)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        } else if sheet.items.count == 4 {
            ContactSheet(items: sheet.items, assisted: m.edit.assist)
        } else if sheet.items.count == 3 {
            FieldStrips(items: sheet.items, m: m)
        } else if let photo = sheet.items.first {
            Picture(m: m, image: sheet.region == nil ? photo.image : m.overview ?? photo.image)
        } else if m.waiting {
            ProgressView().controlSize(.small)
        } else {
            VStack(spacing: 18) {
                Image(systemName: "photo").font(.system(size: 32, weight: .light))
                Text("Drop a photograph here").font(Field.title)
                Button("Open…") { m.open() }.controlSize(.large)
            }
        }
    }
    var readout: some View {
        HStack(spacing: 12) {
            Pilot(on: m.hasImage && m.error.isEmpty)
            Engraving(status)
            if m.picking {
                Text("Click the subject").foregroundStyle(Field.lamp)
                Button("Cancel") { m.picking = false }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            } else if let saved = m.fileSaved {
                Button("Show export") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                    .buttonStyle(.plain).foregroundStyle(Field.lamp)
            } else if m.mode == "detail" {
                Text(m.proofLabel)
            }
            Spacer()
            if !m.credit.isEmpty {
                Link(m.credit, destination: URL(string: "https://discuss.pixls.us/t/playing-with-different-light-colors/48178")!)
            }
            Text(m.meta).help(m.proofLabel)
        }.font(Field.data).lineLimit(1).foregroundStyle(Field.silver)
            .padding(.horizontal, 24).frame(height: 36)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !focused && m.hasImage { viewKeys }
                ZStack { image }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .background(GeometryReader { geo in
                        let pixels = CGSize(width: geo.size.width * scale, height: geo.size.height * scale)
                        Color.clear.onChange(of: pixels, initial: true) { _, size in m.resizeInspection(size) }
                    })
                if !focused && m.hasImage { zoomKeys.opacity(m.canInspect ? 1 : 0) }
            }.padding(.top, focused ? 0 : 18)
            if !focused { readout }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white).environment(\.colorScheme, .dark)
        .background { if focused { Field.glass } else { Recess() } }
        .overlay(alignment: .topTrailing) {
            if focused {
                Button { focused = false } label: {
                    Image(systemName: "arrow.down.forward.and.arrow.up.backward")
                        .frame(width: 32, height: 32).background(.black.opacity(0.58), in: Circle())
                }.foregroundStyle(.white).buttonStyle(.plain).help("Return to controls (Esc)")
                    .accessibilityLabel("Return to controls").keyboardShortcut(.cancelAction).padding(24)
            }
        }
    }
}

struct FieldCamera: View {
    @ObservedObject var m: Studio
    @State private var focused = false
    @Environment(\.openWindow) private var openWindow
    var titleInset: CGFloat = 86
    static let study = root.appendingPathComponent(".work/Breakwater.png")

    var header: some View {
        ZStack {
            HStack(spacing: 10) {
                FilmMark(width: 30, monochrome: true).accessibilityHidden(true)
                Text("Film Computer").font(.system(size: 19, weight: .semibold)).tracking(-0.65)
                Spacer()
                Button { focused = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut("f", modifiers: [.command, .shift])
                    .accessibilityLabel("Hide controls").help("Hide controls (⇧⌘F)").disabled(!m.hasImage || m.picking)
                Menu {
                    Button("Open photograph…") { m.open() }.keyboardShortcut("o")
                    if FileManager.default.fileExists(atPath: Self.study.path) {
                        Button("Open design study") { m.load(Self.study) }
                    }
                    Button("Load recipe…") { m.loadRecipe() }.disabled(!m.hasImage || m.waiting)
                    Divider()
                    Button("Reset edit") {
                        let stock = m.edit.slide_stock
                        let neg = m.edit.negative_stock
                        let inst = m.edit.instant_stock
                        m.edit = Edit(material: m.edit.material, slide_stock: stock,
                                      negative_stock: neg, instant_stock: inst, raw: m.isRaw)
                        m.picking = false
                        m.changed()
                    }.disabled(!m.hasImage)
                    Button("Instrument guide") { openWindow(id: "guide") }.keyboardShortcut("/")
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 32).tint(Field.ink)
                    .accessibilityLabel("More options").help("File, recipe and instrument guide")
                Menu {
                    Button("JPEG and recipe…") { m.save(accelerated: m.edit.virtual == nil, jpeg: true) }
                    if m.edit.virtual == nil {
                        Button("Fast PNG and recipe…") { m.save(accelerated: true) }
                        Button("Fast TIFF and recipe…") { m.save(tiff: true, accelerated: true) }
                    }
                    Divider()
                    Button("Reference PNG and recipe…") { m.save() }.keyboardShortcut("e")
                    Button("Reference TIFF and recipe…") { m.save(tiff: true) }
                } label: {
                    HStack(spacing: 12) {
                        Text("Export")
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                    }.padding(.horizontal, 16)
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(KeyStyle(hot: true))
                    .fixedSize().disabled(!m.hasImage || m.waiting || !m.error.isEmpty)
            }.padding(.leading, titleInset).padding(.trailing, 22)
            Button { m.open() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "folder").font(.system(size: 14))
                    Text(m.source == nil ? "Open photograph" : m.name)
                        .font(Field.label).lineLimit(1).truncationMode(.middle)
                }.frame(height: Field.key).contentShape(Rectangle())
            }.buttonStyle(.plain).frame(maxWidth: 320).help("Open photograph (⌘O)")
        }.frame(height: 62)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !focused { header }
            if !m.error.isEmpty {
                HStack {
                    Text(m.error).lineLimit(3)
                    Spacer()
                    Button("Dismiss") { m.error = "" }
                }.padding(12).background(Field.orange.opacity(0.15))
            }
            Viewfinder(m: m, focused: $focused).padding(.horizontal, focused ? 0 : Field.rim)
            if !focused { Console(m: m).disabled(!m.hasImage) }
        }
        .frame(minWidth: 1000, minHeight: 672)
        .background(AlloyFace())
        .foregroundStyle(Field.ink).tint(Field.orange).preferredColorScheme(.light)
        .ignoresSafeArea()
        .overlay { if m.over { Rectangle().stroke(Field.orange, lineWidth: 4) } }
        .disabled(m.exporting)
        .onDrop(of: [UTType.fileURL], isTargeted: $m.over) { items in
            guard !m.exporting, let item = items.first else { return false }
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async { focused = false; m.load(url) }
            }
            return true
        }
    }
}

#if !FIELD_TEST
@main struct FieldApp: App {
    @StateObject private var studio = Studio()
    init() {
        // Preserve an explicit launch override, otherwise use this build's lab.
        if let url = Bundle.main.url(forResource: "FieldLab", withExtension: "txt"),
           let lab = try? String(contentsOf: url, encoding: .utf8), !lab.isEmpty {
            setenv("FC_LAB", lab, 0)
        }
    }
    var body: some Scene {
        Window("Film Computer Field", id: "field") {
            FieldCamera(m: studio).onAppear {
                if studio.source == nil && FileManager.default.fileExists(atPath: FieldCamera.study.path) {
                    studio.load(FieldCamera.study)
                }
            }
        }.defaultSize(width: 1344, height: 912).windowStyle(.hiddenTitleBar)
        Window("Instrument guide", id: "guide") { InstrumentGuide() }.windowResizability(.contentSize)
    }
}
#endif
