import SwiftUI

// The case reflects light. Only the image, the scale and the pilot lights emit it.
enum Field {
    static func gray(_ byte: Int) -> Color { Color(.sRGB, white: Double(byte) / 255, opacity: 1) }
    static let alloy = Color(.sRGB, red: 0.82, green: 0.82, blue: 0.81)
    static let ink = gray(26), secondary = gray(83), glass = gray(18), silver = gray(181)
    static let orange = Color(.sRGB, red: 1, green: 0.33, blue: 0.075)
    static let lamp = Color(.sRGB, red: 1, green: 0.43, blue: 0.16)
    static let rim: CGFloat = 16
    static let key: CGFloat = 34
    static let rail: CGFloat = 64
    static let radius: CGFloat = 16
    static let label = Font.system(size: 13, weight: .medium)
    static let title = Font.system(size: 18, weight: .semibold)
    static let data = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let figure = Font.system(size: 31, weight: .regular, design: .monospaced)
    static let finish = LinearGradient(colors: [gray(236), alloy, gray(216), gray(199)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
}

// One stationary tile. No texture, tint or material overlays ever cross the proof.
struct AlloyFace: View {
    static let texture: CGImage? = {
        let side = 256
        var state: UInt32 = 17
        let data = Data((0..<side * side).map { _ -> UInt8 in
            state = 1664525 &* state &+ 1013904223
            return UInt8(state >> 24)
        })
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }()
    var body: some View {
        Field.finish.overlay {
            if let texture = Self.texture {
                Image(decorative: texture, scale: 2).resizable(resizingMode: .tile)
                    .interpolation(.none).opacity(0.047)
            }
        }.overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.65)).frame(height: 1)
        }
    }
}

struct Engraving: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced))
            .tracking(1.2).lineLimit(1)
    }
}

struct Recess: View {
    var radius = Field.radius
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Field.glass)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.black.opacity(0.85), lineWidth: 1.5)
            }
            .shadow(color: .white.opacity(0.9), radius: 0.4, y: 1)
            .shadow(color: .black.opacity(0.4), radius: 0.8, y: -1)
    }
}

struct Seam: View {
    var body: some View {
        Rectangle().fill(.black.opacity(0.18)).frame(width: 1)
            .shadow(color: .white.opacity(0.94), radius: 0, x: 1)
    }
}

struct Pilot: View {
    var on = true
    var body: some View {
        Circle().fill(on ? Field.lamp : Field.gray(94))
            .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.75))
            .shadow(color: on ? Field.orange.opacity(0.55) : .clear, radius: 3)
            .frame(width: 7, height: 7).accessibilityHidden(true)
    }
}

struct KeyStyle: ButtonStyle {
    var hot = false
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let top = hot ? Color(red: 1, green: 0.42, blue: 0.16) : Field.gray(243)
        let bottom = hot ? Field.orange : Field.gray(207)
        return configuration.label.font(Field.label).foregroundStyle(Field.ink)
            .frame(minWidth: Field.key, minHeight: Field.key)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.42), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.42), radius: 0.6, y: pressed ? 0 : 1)
                    .shadow(color: .black.opacity(pressed ? 0 : 0.18), radius: 1.8, y: 2)
            }
            .contentShape(Rectangle()).brightness(pressed ? -0.07 : 0).offset(y: pressed ? 1 : 0)
    }
}

struct Stock: Identifiable, Equatable {
    let id: String
    let name: String
    let index: String
    let shell: Color
    let stripe: Color
    var underReview: Bool = false
    var material: String {
        switch id {
        case "negative": return "negative"
        case "fp100c": return "instant"
        case "original", "neutral", "natural": return id
        default:
            return negativeStocks.contains(where: { $0.0 == id }) ? "negative" : "reversal"
        }
    }
    var process: String {
        switch material {
        case "negative": return "Color negative"
        case "instant": return "Instant"
        case "original": return "Positive"
        case "neutral": return "sRGB"
        case "natural": return "Natural 2D"
        default: return "Reversal"
        }
    }
    static let all = [
        Stock(id: "negative", name: "Portra 400", index: "400", shell: .init(red: 1, green: 0.75, blue: 0.21), stripe: .init(red: 0.76, green: 0.21, blue: 0.11)),
        Stock(id: "cinestill800t", name: "CineStill 800T", index: "800T", shell: .init(red: 0.26, green: 0.52, blue: 0.68), stripe: .init(red: 0.88, green: 0.22, blue: 0.14)),
        Stock(id: "pro400h", name: "Pro 400H", index: "400H", shell: .init(red: 0.76, green: 0.89, blue: 0.82), stripe: .init(red: 0.12, green: 0.52, blue: 0.34)),
        Stock(id: "ektar100", name: "Ektar 100", index: "100", shell: .init(red: 0.98, green: 0.72, blue: 0.14), stripe: .init(red: 0.82, green: 0.11, blue: 0.12)),
        Stock(id: "vision3_250d", name: "Vision3 250D", index: "250D", shell: .init(red: 0.92, green: 0.76, blue: 0.32), stripe: .init(red: 0.14, green: 0.24, blue: 0.34)),
        Stock(id: "aerocolor125", name: "Aerocolor 125", index: "125", shell: .init(red: 0.88, green: 0.84, blue: 0.66), stripe: .init(red: 0.78, green: 0.34, blue: 0.12)),
        Stock(id: "ektachrome100", name: "Ektachrome 100", index: "100", shell: .init(red: 0.64, green: 0.82, blue: 0.97), stripe: .blue),
        Stock(id: "provia100f", name: "Provia 100F", index: "100F", shell: .init(red: 0.48, green: 0.84, blue: 0.69), stripe: .indigo),
        Stock(id: "velvia100", name: "Velvia 100", index: "100", shell: .init(red: 0.94, green: 0.54, blue: 0.62), stripe: .purple),
        Stock(id: "kodachrome64", name: "Kodachrome 64", index: "64", shell: .init(red: 1, green: 0.52, blue: 0.26), stripe: .yellow),
        Stock(id: "fp100c", name: "FP-100C", index: "100C", shell: .init(red: 0.93, green: 0.92, blue: 0.88), stripe: .init(red: 0.12, green: 0.48, blue: 0.28)),
        Stock(id: "original", name: "Original 01", index: "01", shell: Field.gray(239), stripe: Field.orange),
        Stock(id: "natural", name: "Natural", index: "2D", shell: Field.silver, stripe: Field.orange),
        // Under Review
        Stock(id: "gold200", name: "Gold 200", index: "200", shell: .init(red: 1, green: 0.82, blue: 0.16), stripe: .init(red: 0.84, green: 0.18, blue: 0.12), underReview: true),
        Stock(id: "portra160", name: "Portra 160", index: "160", shell: .init(red: 0.98, green: 0.86, blue: 0.56), stripe: .init(red: 0.78, green: 0.42, blue: 0.18), underReview: true),
        Stock(id: "portra800", name: "Portra 800", index: "800", shell: .init(red: 0.94, green: 0.66, blue: 0.18), stripe: .init(red: 0.58, green: 0.18, blue: 0.12), underReview: true),
        Stock(id: "ultramax400", name: "Ultramax 400", index: "400", shell: .init(red: 1, green: 0.78, blue: 0.14), stripe: .init(red: 0.12, green: 0.34, blue: 0.78), underReview: true),
        Stock(id: "superia400", name: "Superia X-Tra 400", index: "400", shell: .init(red: 0.24, green: 0.72, blue: 0.44), stripe: .init(red: 0.88, green: 0.18, blue: 0.22), underReview: true),
        Stock(id: "fujic200", name: "Fujifilm C200", index: "200", shell: .init(red: 0.38, green: 0.78, blue: 0.52), stripe: .init(red: 0.08, green: 0.44, blue: 0.24), underReview: true),
        Stock(id: "vision3_50d", name: "Vision3 50D", index: "50D", shell: .init(red: 0.96, green: 0.86, blue: 0.48), stripe: .init(red: 0.18, green: 0.30, blue: 0.42), underReview: true),
        Stock(id: "vision3_200t", name: "Vision3 200T", index: "200T", shell: .init(red: 0.46, green: 0.66, blue: 0.82), stripe: .init(red: 0.82, green: 0.52, blue: 0.16), underReview: true),
        Stock(id: "vision3_500t", name: "Vision3 500T", index: "500T", shell: .init(red: 0.30, green: 0.48, blue: 0.70), stripe: .init(red: 0.78, green: 0.20, blue: 0.18), underReview: true),
        Stock(id: "velvia50", name: "Velvia 50", index: "50", shell: .init(red: 0.96, green: 0.44, blue: 0.56), stripe: .init(red: 0.44, green: 0.16, blue: 0.62), underReview: true),
        Stock(id: "natura1600", name: "Natura 1600", index: "1600", shell: .init(red: 0.95, green: 0.78, blue: 0.68), stripe: .init(red: 0.18, green: 0.48, blue: 0.36), underReview: true),
        Stock(id: "reala100", name: "Superia Reala", index: "100", shell: .init(red: 0.52, green: 0.82, blue: 0.72), stripe: .init(red: 0.08, green: 0.38, blue: 0.44), underReview: true),
        Stock(id: "pro160s", name: "Pro 160S", index: "160S", shell: .init(red: 0.82, green: 0.91, blue: 0.85), stripe: .init(red: 0.16, green: 0.54, blue: 0.38), underReview: true),
        Stock(id: "pro160c", name: "Pro 160C", index: "160C", shell: .init(red: 0.76, green: 0.88, blue: 0.94), stripe: .init(red: 0.14, green: 0.38, blue: 0.66), underReview: true),
        Stock(id: "eterna500", name: "Eterna 500T", index: "500T", shell: .init(red: 0.44, green: 0.64, blue: 0.64), stripe: .init(red: 0.84, green: 0.66, blue: 0.24), underReview: true),
        Stock(id: "eterna_vivid500", name: "Eterna Vivid 500", index: "500V", shell: .init(red: 0.42, green: 0.58, blue: 0.80), stripe: .init(red: 0.82, green: 0.26, blue: 0.48), underReview: true),
        Stock(id: "agfa_vista100", name: "Agfa Vista 100", index: "100", shell: .init(red: 0.94, green: 0.34, blue: 0.24), stripe: .init(red: 0.96, green: 0.88, blue: 0.74), underReview: true),
        Stock(id: "vericolor3", name: "Vericolor III", index: "160", shell: .init(red: 0.94, green: 0.88, blue: 0.72), stripe: .init(red: 0.74, green: 0.48, blue: 0.14), underReview: true),
        Stock(id: "exr_100t", name: "EXR 100T 5248", index: "100T", shell: .init(red: 0.80, green: 0.64, blue: 0.42), stripe: .init(red: 0.16, green: 0.42, blue: 0.50), underReview: true),
        Stock(id: "eastman_5247", name: "Eastman 5247 II", index: "100T", shell: .init(red: 0.78, green: 0.70, blue: 0.56), stripe: .init(red: 0.28, green: 0.34, blue: 0.44), underReview: true),
        Stock(id: "astia100f", name: "Astia 100F", index: "100F", shell: .init(red: 0.94, green: 0.78, blue: 0.84), stripe: .init(red: 0.12, green: 0.52, blue: 0.34), underReview: true),
        Stock(id: "provia400x", name: "Provia 400X", index: "400X", shell: .init(red: 0.36, green: 0.76, blue: 0.82), stripe: .init(red: 0.16, green: 0.24, blue: 0.60), underReview: true),
        Stock(id: "t64", name: "Fujichrome T64", index: "64T", shell: .init(red: 0.42, green: 0.58, blue: 0.88), stripe: .init(red: 0.88, green: 0.54, blue: 0.14), underReview: true),
        Stock(id: "e100vs", name: "Ektachrome E100VS", index: "100VS", shell: .init(red: 0.96, green: 0.36, blue: 0.26), stripe: .init(red: 0.98, green: 0.80, blue: 0.14), underReview: true),
        Stock(id: "kodachrome25", name: "Kodachrome 25", index: "25", shell: .init(red: 0.98, green: 0.76, blue: 0.18), stripe: .init(red: 0.86, green: 0.16, blue: 0.14), underReview: true),
        Stock(id: "kodachrome200", name: "Kodachrome 200", index: "200", shell: .init(red: 0.88, green: 0.30, blue: 0.22), stripe: .init(red: 0.98, green: 0.76, blue: 0.18), underReview: true),
    ]
    var reviewCategory: UnderReviewCategory? {
        guard underReview else { return nil }
        let isSlide = slideStocks.contains { $0.0 == id }
        return UnderReviewCategory.category(for: id, isSlide: isSlide)
    }
    static var released: [Stock] { all.filter { !$0.underReview } }
    static var underReviewList: [Stock] { underReviewSubgroups.flatMap(\.1) }
    static var underReviewSubgroups: [(UnderReviewCategory, [Stock])] {
        let items = all.filter { $0.underReview }
        return UnderReviewCategory.allCases.compactMap { category in
            let matches = items.filter { $0.reviewCategory == category }
            return matches.isEmpty ? nil : (category, matches)
        }
    }
    static func active(_ edit: Edit) -> Stock {
        let id = edit.stockID
        return all.first { $0.id == id } ?? all[0]
    }
}

// One vector master for the cartridge in the bay and every option in the drawer.
struct Cartridge: View {
    let stock: Stock
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Field.ink)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text(stock.index).font(.system(size: stock.index.count > 3 ? 17 : 21, weight: .heavy))
                        .tracking(-1.1).foregroundStyle(Field.ink)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 5).frame(height: 32).background(stock.shell)
                Canvas { ctx, size in
                    for i in -1..<5 {
                        let x = Double(i * 15)
                        var stripe = Path()
                        stripe.move(to: .init(x: x, y: size.height))
                        stripe.addLine(to: .init(x: x + 8, y: 0))
                        stripe.addLine(to: .init(x: x + 15, y: 0))
                        stripe.addLine(to: .init(x: x + 7, y: size.height))
                        stripe.closeSubpath()
                        ctx.fill(stripe, with: .color(stock.stripe))
                    }
                }.background(stock.shell)
                HStack(spacing: 2) {
                    ForEach(0..<9) { i in
                        Rectangle().fill(i == 3 || i == 5 ? Field.ink : Field.gray(212)).frame(width: 3, height: 5)
                    }
                }.frame(height: 12)
            }.padding(.vertical, 5)
            LinearGradient(colors: [.black.opacity(0.36), .white.opacity(0.18), .clear, .black.opacity(0.1), .black.opacity(0.48)],
                           startPoint: .leading, endPoint: .trailing)
        }.frame(width: 52, height: 68).clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.7), lineWidth: 1))
            .shadow(color: .black.opacity(0.32), radius: 1.5, y: 2)
            .accessibilityHidden(true)
    }
}
