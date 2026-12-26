import SwiftUI

// A live reference. The guide has its own setting and cannot touch the open edit.
struct InstrumentGuide: View {
    @State private var system = false
    @State private var exposure = 0.5
    let colors: [(String, Color, String)] = [
        ("Glass", Field.glass, "121212"), ("Ink", Field.ink, "1A1A1A"),
        ("Graphite", Field.secondary, "535353"), ("Silver", Field.silver, "B5B5B5"),
        ("Alloy", Field.alloy, "D1D1CF"), ("Signal", Field.orange, "FF5413")
    ]

    var header: some View {
        HStack(spacing: 10) {
            FilmMark(width: 32, monochrome: true).accessibilityHidden(true)
            Text("Film Computer").font(Field.title).tracking(-0.5)
            Spacer()
            Picker("Guide page", selection: $system) {
                Text("Operation").tag(false)
                Text("Design system").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 235)
        }
    }

    var instrument: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Engraving(system ? "01    /    Input" : "Try the dial")
                Text(system ? "One axis at a time" : "Exposure").font(Field.title)
                Text(system ? "A 270° turn spans the scale. The orange index follows the same value on both surfaces."
                            : "Drag up or right to add light. Hold Shift for fine steps. Double-click to reset.")
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(Field.secondary)
            }.frame(width: 206, alignment: .leading)
            Dial(axis: .film, value: $exposure)
            HStack(spacing: 12) {
                Scale(axis: .film, value: Binding(get: { exposure }, set: {
                    exposure = min(3, max(-3, ($0 * 100).rounded() / 100))
                }))
                Text(AxisControl.film.label(exposure)).font(Field.figure).tracking(-1.5)
                Text("EV").font(Field.data).foregroundStyle(Field.silver)
            }.padding(.leading, 8).padding(.trailing, 20).foregroundStyle(.white)
                .frame(height: 72).background(Recess(radius: 10))
        }
    }

    var stocks: some View {
        HStack(spacing: 0) {
            ForEach(Stock.all) { item in
                VStack(spacing: 13) {
                    Cartridge(stock: item)
                    Text(item.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                }.frame(maxWidth: .infinity)
            }
        }.padding(.horizontal, 12).frame(height: 150).background(Recess())
    }

    var systemSheet: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 18) {
                Engraving("03    /    Surface")
                HStack(spacing: 10) {
                    ForEach(colors, id: \.0) { item in
                        VStack(alignment: .leading, spacing: 9) {
                            RoundedRectangle(cornerRadius: 4).fill(item.1).frame(height: 54)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.18)))
                            Text(item.0).font(Field.label)
                            Text(item.2).font(Field.data).foregroundStyle(Field.secondary)
                        }.frame(width: 68)
                    }
                }
            }
            Seam()
            VStack(alignment: .leading, spacing: 13) {
                Engraving("04    /    Type")
                HStack {
                    Text("+0.50").font(Field.figure).tracking(-1.5)
                    Spacer()
                    Text("SF Mono   31").font(Field.data)
                }
                HStack {
                    Text("Portra 400").font(Field.title)
                    Spacer()
                    Text("SF Pro    18").font(Field.data)
                }
                HStack {
                    Text("Exposure").font(Field.label)
                    Spacer()
                    Text("SF Pro    13").font(Field.data)
                }
                HStack {
                    Engraving("Film stock")
                    Spacer()
                    Text("SF Mono   10").font(Field.data)
                }
            }
        }.frame(height: 135)
    }

    var operation: some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 9) {
                Engraving("Left rail")
                ForEach(Viewfinder.views, id: \.0) { view in
                    Label(view.1, systemImage: view.2)
                }
            }.frame(width: 158, alignment: .leading)
            Seam()
            VStack(alignment: .leading, spacing: 10) {
                Engraving("Develop")
                Text("Choose a control under the scale. Turn the dial or use ← and →. The number shows your offset.")
                Text("Open Lab Tech to see its contribution. Lock a setting to keep the total when switching film.")
            }.frame(maxWidth: .infinity, alignment: .leading)
            Seam()
            VStack(alignment: .leading, spacing: 9) {
                Engraving("Inspect")
                ForEach([("Actual pixels", "⌘1"), ("Fit", "⌘0"), ("Zoom", "⌘−  ⌘="),
                         ("Hide controls", "⇧⌘F"), ("Return", "Esc")], id: \.0) { row in
                    HStack { Text(row.0); Spacer(); Text(row.1).font(Field.data) }
                }
            }.frame(width: 185)
        }.frame(height: 140)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text("Field 01").font(.system(size: 50, weight: .medium)).tracking(-2)
                Spacer()
                Engraving(system ? "Mac    /    Design system" : "Mac    /    Instrument guide")
            }
            instrument
            Engraving(system ? "02    /    Stock identity" : "Open the cartridge to change stock, format or filter")
            stocks
            if system { systemSheet } else { operation }
        }.font(.system(size: 13)).padding(.horizontal, 36).padding(.vertical, 28)
            .frame(width: 928, height: 694)
            .foregroundStyle(Field.ink).background(AlloyFace()).preferredColorScheme(.light)
    }

    init(system: Bool = false) { _system = State(initialValue: system) }
}
