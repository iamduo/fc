import SwiftUI

extension Edit {
    var guideStockID: String {
        #if os(iOS)
        parentStock.id
        #else
        stockID
        #endif
    }
}

struct InsideFilmButton: View {
    let stockID: String
    var startOnLayers = false
    @ViewState private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "info.circle").font(.title3).foregroundStyle(accent)
                #if os(iOS)
                .frame(width: 44, height: 44)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("How film works")
        .accessibilityLabel("How film works")
        .sheet(isPresented: $showing) {
            InsideFilm(stockID: stockID, page: startOnLayers ? .layers : .pixels)
        }
    }
}

// The examples have no bindings to an edit, including when opened from a virtual draft.
struct FilmExample: Decodable {
    let sensitivity, bounce, points: [[Double]]
    let plain, halation: [[Int]]
    let negative, spectralReturn: Bool

    static let folder = Bundle.main.resourceURL?.appendingPathComponent("InsideFilm")
    // Keep disk reads out of wavelength scrubbing, rotation and wipe gestures.
    @MainActor private static var profiles = [String: FilmExample]()
    @MainActor private static let images = NSCache<NSString, LabImage>()

    @MainActor static func load(_ id: String) -> FilmExample? {
        if let example = profiles[id] { return example }
        guard let url = folder?.appendingPathComponent(id + ".json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let example = try? JSONDecoder().decode(Self.self, from: data)
        profiles[id] = example
        return example
    }

    @MainActor static func image(_ id: String, _ effect: String) -> Image? {
        let name = "\(id)-\(effect).png"
        if let cached = images.object(forKey: name as NSString) { return Image(nsImage: cached) }
        guard let file = folder?.appendingPathComponent(name),
              let image = LabImage(contentsOfFile: file.path) else { return nil }
        images.setObject(image, forKey: name as NSString)
        return Image(nsImage: image)
    }
}

struct InsideFilm: View {
    enum Page: String, CaseIterable {
        case pixels = "LUT test", layers = "Layers", finish = "Finish loupe"
    }
    enum Effect: String, CaseIterable {
        case halation = "Halation", diffusion = "Diffusion", grain = "Grain"
    }

    @Environment(\.dismiss) private var dismiss
    @ViewState var stockID: String
    @ViewState var page: Page
    @ViewState private var returned = true
    @ViewState var effect = Effect.halation
    @ViewState private var split = 0.32
    @ViewState var returning = false
    @ViewState var enlarged = false
    @ViewState private var record = 0
    @ViewState private var wavelength = 580.0
    @ViewState private var yaw = 0.48
    @ViewState private var tilt = 0.34
    @ViewState private var expanded = true

    private var choices: [(String, String)] {
        #if os(iOS)
        Catalog.shared.stocks.filter { $0.id != "neutral" }.map { ($0.id, $0.name) }
        #else
        selectableStocks.filter { $0.0 != "neutral" }
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("How film works").font(.title2.bold())
                Spacer()
                Menu {
                    Picker("Example stock", selection: $stockID) {
                        ForEach(choices, id: \.0) { item in Text(item.1).tag(item.0) }
                    }
                } label: {
                    HStack {
                        Text(choices.first { $0.0 == stockID }?.1 ?? "Example stock")
                        Image(systemName: "chevron.down").font(.caption)
                    }.foregroundStyle(silver)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .foregroundStyle(accent).padding(.leading, 8)
            }.padding(.horizontal, 22).frame(minHeight: 58)
            HStack(spacing: 0) {
                ForEach(Page.allCases, id: \.self) { tab in
                    Button { page = tab } label: {
                        Text(tab.rawValue).font(.headline)
                            .foregroundStyle(page == tab ? .white : silver)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                if page == tab { Rectangle().fill(accent).frame(height: 3) }
                            }
                    }.accessibilityAddTraits(page == tab ? .isSelected : [])
                }
            }.padding(.horizontal, 22)
            Divider()
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content }.id(page)
            }.frame(maxHeight: .infinity, alignment: .top)
            Divider()
            Text("Base stock   ·   Illustrative model   ·   Your edit stays unchanged")
                .font(.callout).foregroundStyle(silver).padding(12)
        }
        .font(.system(size: 15)).foregroundStyle(.white).buttonStyle(.plain)
        .tint(accent).background(graphite).preferredColorScheme(.dark)
        #if os(macOS)
        .frame(width: 650, height: 700)
        #else
        .presentationBackground(graphite)
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: page == .layers ? 10 : 14) {
            if let example = FilmExample.load(stockID) {
                switch page {
                case .pixels: pixels(example)
                case .layers: layers(example)
                case .finish: loupe(example)
                }
            } else {
                Text("This stock’s examples are unavailable.")
            }
        }.padding(.horizontal, 22).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func switcher<T: Hashable>(_ items: [(T, String)], selection: Binding<T>) -> some View {
        HStack(spacing: 3) {
            ForEach(items, id: \.0) { value, title in
                let active = selection.wrappedValue == value
                Button { selection.wrappedValue = value } label: {
                    Text(title).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(active ? .white : silver)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(active ? Color(white: 0.23) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.accessibilityAddTraits(active ? .isSelected : [])
            }
        }.padding(3).background(.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 8))
    }

    private func caption(_ text: String) -> some View {
        Text(text).foregroundStyle(silver).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    private func reading(_ label: String, _ values: [Int]) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(.sRGB, red: Double(values[0])/255, green: Double(values[1])/255,
                            blue: Double(values[2])/255))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(hairline))
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.callout).foregroundStyle(silver)
                Text(values.map(String.init).joined(separator: "  ")).monospaced()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func pixels(_ example: FilmExample) -> some View {
        let values = returned ? example.halation : example.plain
        Text("Two pixels start as the same gray.").font(.title2.bold())
        caption("A sits beside the sun. B is farther away. A color lookup table (LUT) gives the same output for the same RGB input at both points.")
        switcher([(false, "Color only"), (true, "With halation")], selection: $returned)
        if let image = FilmExample.image(stockID, returned ? "halation" : "plain") {
            image.resizable().scaledToFit().overlay {
                GeometryReader { box in
                    ForEach(0..<2, id: \.self) { i in
                        let point = example.points[i]
                        let x = point[0] * box.size.width, y = point[1] * box.size.height
                        Circle().stroke(.white, lineWidth: 1.5).frame(width: 10, height: 10)
                            .position(x: x, y: y)
                        Rectangle().frame(width: 1, height: 19).position(x: x, y: y-15)
                        Text(i == 0 ? "A" : "B").font(.system(size: 13, weight: .bold))
                            .frame(width: 23, height: 23).background(.black.opacity(0.8), in: Circle())
                            .position(x: x, y: y-35)
                    }
                }
            }.accessibilityLabel("Synthetic sunset with two gray sky samples")
        }
        HStack {
            reading("A   Near", values[0])
            reading("B   Far", values[1])
            Text("8-bit sRGB").font(.callout).foregroundStyle(silver)
        }
        Divider()
        caption(returned
            ? "Light from the sun returns through the film base and spreads into nearby sky. The first number is red. It rises more at A because A is closer to the light."
            : "With all three finish effects off, both pixels match. Film Computer uses lookup tables to speed up color calculations. A single RGB table can’t see the sun next door.")
    }

    @ViewBuilder private func layers(_ example: FilmExample) -> some View {
        let band = Int((wavelength-380)/5)
        let response = (returning ? example.bounce : example.sensitivity).map { $0[band] }
        Text("One wavelength can expose several layers.").font(.title2.bold())
        caption("Many spectra can produce the same RGB color. We estimate one across 81 bands. Each color record adds up the light in those bands according to its sensitivity.")
        switcher([(false, "Direct light"), (true, "Halation return")], selection: $returning)
        FilmStack(index: $record, wavelength: wavelength, negative: example.negative,
                  yaw: $yaw, tilt: $tilt, expanded: $expanded, response: response, returning: returning)
            .frame(height: 268)
            .background(RadialGradient(colors: [Color(white: 0.17), .black.opacity(0.52)],
                                       center: .center, startRadius: 5, endRadius: 340))
        HStack {
            Text("380").foregroundStyle(silver).padding(.trailing, 4)
            GeometryReader { box in
                ZStack(alignment: .leading) {
                    LinearGradient(gradient: wavelengthGradient, startPoint: .leading, endPoint: .trailing)
                        .frame(height: 10).clipShape(Capsule())
                    Capsule().strokeBorder(.white, lineWidth: 2)
                        .frame(width: 10, height: 24).shadow(radius: 2)
                        .offset(x: box.size.width * Double(band)/80 - 5)
                }.frame(height: box.size.height).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let index = (80 * drag.location.x / max(1, box.size.width)).rounded()
                    wavelength = 380 + 5 * min(80, max(0, index))
                })
            }.frame(height: 36)
            .accessibilityRepresentation {
                Slider(value: $wavelength, in: 380...780, step: 5) { Text("Wavelength") }
                    .accessibilityValue("\(Int(wavelength)) nanometers")
            }
            Text("780").foregroundStyle(silver).padding(.leading, 4)
            Text("\(Int(wavelength)) nm").monospaced().frame(minWidth: 70)
        }
        if returning {
            caption(example.spectralReturn
                ? "CineStill 800T models how much of each wavelength returns through the layers. The values compare the light feeding the halo to each record’s direct peak, before spreading and balancing."
                : "The rising ray feeds the halo. This stock returns a fixed fraction of each record’s exposure. Values are relative to each record’s direct peak, before spreading.")
        } else {
            caption("Drag the spectrum to isolate one band. Each percentage compares a record’s response with its own peak. The \(recordNames[record].lowercased()) record’s total exposure helps set the amount of \(dyeNames[record].lowercased()) dye during development.")
        }
    }

    private func explanation(_ example: FilmExample) -> String {
        switch effect {
        case .halation:
            return example.spectralReturn
                ? "On CineStill 800T, we estimate how much of each wavelength passes through the layers, reflects and exposes them again nearby. Red light returns strongly. Look for a wide red halo around the sun."
                : "The spectrum sets the exposure of each record. This stock spreads a fixed fraction of each record’s light over a wider area, with the strongest return in red. Look just outside the sun."
        case .diffusion:
            return "Wavelengths expose the records in different proportions. Light spreads a short distance in each record, more in red than blue. Local development also changes edge contrast. Watch the fine lines across the sun."
        case .grain:
            return "The spectrum affects grain indirectly. Each record develops a different dye density. We vary that density most in the middle of its range, then average grain over the pixel area. Look in the smooth sky."
        }
    }

    @ViewBuilder private func loupe(_ example: FilmExample) -> some View {
        HStack {
            Text("Isolate one part of the finish.").font(.title2.bold())
            Spacer()
            Button { enlarged.toggle() } label: {
                Label(enlarged ? "Fit" : "3×", systemImage: enlarged ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    .foregroundStyle(accent).padding(6)
            }.accessibilityLabel(enlarged ? "Show full scene" : "Magnify three times")
        }
        switcher(Effect.allCases.map { ($0, $0.rawValue) }, selection: $effect)
        if let before = FilmExample.image(stockID, "plain"),
           let after = FilmExample.image(stockID, effect.rawValue.lowercased()) {
            FilmWipe(before: before, after: after, enlarged: enlarged, fraction: $split)
        }
        HStack {
            Text("Color only")
            Spacer()
            Label("Drag to compare", systemImage: "arrow.left.and.right").foregroundStyle(silver)
            Spacer()
            Text(effect.rawValue + "  1.0")
        }.font(.callout)
        Divider()
        caption(explanation(example))
        caption("Both sides use the same synthetic scene and 8 mm frame. The other two finish controls stay at zero.")
    }
}

private struct FilmWipe: View {
    let before, after: Image
    let enlarged: Bool
    @Binding var fraction: Double
    private let focus = UnitPoint(x: 0.37, y: 0.44)

    var body: some View {
        // Clipping is visual only. Keep zoomed pixels from intercepting taps on
        // the controls above the crop. Only the in-frame drag surface handles input.
        before.resizable().scaledToFit().scaleEffect(enlarged ? 3 : 1, anchor: focus).clipped()
            .allowsHitTesting(false)
            .overlay {
                GeometryReader { box in
                    let x = box.size.width * fraction
                    after.resizable().scaleEffect(enlarged ? 3 : 1, anchor: focus).clipped()
                        .allowsHitTesting(false)
                        .mask(alignment: .trailing) { Rectangle().frame(width: box.size.width - x) }
                    Rectangle().frame(width: 1.5).offset(x: x-0.75)
                    Image(systemName: "chevron.left.chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 32, height: 32).background(.black.opacity(0.8), in: Circle())
                        .position(x: max(16, min(box.size.width - 16, x)), y: box.size.height / 2)
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            fraction = min(1, max(0, drag.location.x / box.size.width))
                        })
                }
            }
            .accessibilityRepresentation {
                Slider(value: $fraction, in: 0...1, step: 0.05) { Text("Color only portion") }
            }
    }
}
