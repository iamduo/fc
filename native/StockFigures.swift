import SwiftUI

let recordNames = ["Red", "Green", "Blue"]
let dyeNames = ["Cyan", "Magenta", "Yellow"]
let recordColors = [Color(red: 1, green: 0.39, blue: 0.37), Color(red: 0.33, green: 0.85, blue: 0.56), Color(red: 0.34, green: 0.63, blue: 1)]
let dyeColors = [Color(red: 0.23, green: 0.82, blue: 0.97), Color(red: 1, green: 0.37, blue: 0.65), Color(red: 1, green: 0.81, blue: 0.27)]
// Illustrative screen colors with the same wavelength positions in both scales.
let wavelengthGradient = Gradient(stops: [
    .init(color: .purple, location: 0), .init(color: .indigo, location: 0.12),
    .init(color: .blue, location: 0.21), .init(color: .cyan, location: 0.30),
    .init(color: .green, location: 0.40), .init(color: .yellow, location: 0.49),
    .init(color: .orange, location: 0.56), .init(color: .red, location: 0.66),
    .init(color: .red.opacity(0.4), location: 1)
])

func waveName(_ nm: Double) -> String {
    switch nm {
    case ..<450: return "Violet"
    case ..<490: return "Blue"
    case ..<510: return "Cyan"
    case ..<565: return "Green"
    case ..<590: return "Yellow"
    case ..<625: return "Orange"
    default: return "Red"
    }
}

// A neutral exposure and a wavelength sample are independent of the photograph.
struct StockProfile: Codable {
    let sensitivity, dyes, curves: [[Double]]
    let base: [Double]
    let interaction: Double

    func amount(_ i: Int, _ ev: Double) -> Double { curves[i][Int((48 + ev * 8).rounded())] }
    func density(_ i: Int, _ band: Int, _ ev: Double) -> Double { amount(i, ev) * dyes[i][band] }
    func transmission(_ band: Int, _ ev: Double) -> Double {
        let total = (0..<3).reduce(base[band]) { $0 + density($1, band, ev) }
        return 100 * pow(10, -total)
    }
    // One record starts a stop above two identical peers, before the curves.
    func adjustment(_ selected: Bool) -> Double {
        let delta = (selected ? 2.0 : -1.0) / 3
        return interaction * 0.7 / log10(2.0) * tanh(delta * log10(2.0) / 0.7)
    }
    func readout(_ tab: Int, _ index: Int, _ band: Int, _ ev: Double) -> String {
        switch tab {
        case 0: return String(format: "%.1f%%", sensitivity[index][band] * 100)
        case 1: return String(format: "%.3f", amount(index, ev))
        case 2: return String(format: "%+.3f D", density(index, band, ev))
        default: return String(format: "%.2f", interaction)
        }
    }
}

private extension GraphicsContext {
    func strokeLine(_ from: CGPoint, _ to: CGPoint, _ color: Color, width: CGFloat = 1) {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        stroke(path, with: .color(color), lineWidth: width)
    }
    func mark(_ point: CGPoint, _ radius: CGFloat, _ color: Color) {
        fill(Path(ellipseIn: CGRect(x: point.x-radius, y: point.y-radius, width: 2*radius, height: 2*radius)), with: .color(color))
    }
}

struct StockPlot: View {
    let profile, baseline: StockProfile
    let index, tab, band: Int
    let ev: Double

    func rows(_ p: StockProfile) -> [[Double]] {
        switch tab {
        case 0: return p.sensitivity.map { row in row.map { $0 * 100 } }
        case 1: return p.curves
        case 2: return (0..<3).map { i in p.dyes[i].map { $0 * p.amount(i, ev) } }
        default: return [p.base.indices.map { p.transmission($0, ev) }]
        }
    }

    func interaction(_ c: GraphicsContext, _ size: CGSize) {
        let left: CGFloat = 56, right = size.width - 66
        func x(_ value: Double) -> CGFloat { left + (right-left) * (value+0.32)/1.9 }
        for tick in [0.0, 0.5, 1.0, 1.5] {
            c.strokeLine(CGPoint(x: x(tick), y: 12), CGPoint(x: x(tick), y: size.height-26), hairline)
            c.draw(Text(String(format: "%.1f", tick)).font(.caption.monospaced()).foregroundColor(silver),
                   at: CGPoint(x: x(tick), y: size.height-12))
        }
        for i in 0..<3 {
            let y = (size.height-36) * (2.5-Double(i))/3 + 10
            let initial = i == index ? 1.0 : 0.0
            let final = initial + profile.adjustment(i == index)
            let a = CGPoint(x: x(initial), y: y), b = CGPoint(x: x(final), y: y)
            let color = recordColors[i]
            c.draw(Text(recordNames[i]).font(.callout).foregroundColor(color), at: CGPoint(x: 0, y: y), anchor: .leading)
            c.strokeLine(CGPoint(x: left, y: y), CGPoint(x: right, y: y), .white.opacity(0.12))
            c.strokeLine(a, b, color, width: 3)
            c.mark(a, 5, silver)
            c.mark(a, 3.5, graphite)
            c.mark(b, 4, color)
            c.draw(Text(String(format: "%+.2f EV", final)).font(.caption.monospaced()).foregroundColor(color),
                   at: CGPoint(x: size.width, y: y), anchor: .trailing)
        }
    }

    var body: some View {
        Canvas { c, size in
            if tab == 3 { interaction(c, size); return }
            let data = rows(profile), old = rows(baseline)
            let hi = max(1, ceil(((data+old).compactMap { $0.max() }.max() ?? 1)*2)/2)
            let lo = min(0, ((data+old).compactMap { $0.min() }.min() ?? 0)*1.3)
            let w = size.width-60, h = size.height-40
            guard w > 20, h > 20 else { return }
            func x(_ i: Int) -> CGFloat { 43 + w * CGFloat(i)/CGFloat(data[0].count-1) }
            func y(_ v: Double) -> CGFloat { 12 + h * (hi-v)/(hi-lo) }
            let ink = Color.white.opacity(0.12)
            let font = Font.system(size: 11, design: .monospaced)
            for j in 0...4 {
                let v = hi * Double(j)/4
                c.strokeLine(CGPoint(x: 43, y: y(v)), CGPoint(x: 43+w, y: y(v)), j == 0 ? hairline : ink)
                let label = String(format: hi == 100 ? "%.0f" : "%.2f", v)
                c.draw(Text(label).font(font).foregroundColor(silver), at: CGPoint(x: 38, y: y(v)), anchor: .trailing)
            }
            let ticks = tab == 1 ? [-6,-4,-2,0,2,4,6] : [400,450,500,550,600,650,700,750]
            for tick in ticks {
                let px = x(tab == 1 ? 48 + tick*8 : (tick-380)/5)
                c.strokeLine(CGPoint(x: px, y: 12), CGPoint(x: px, y: 12+h), ink)
                c.draw(Text(String(tick)).font(font).foregroundColor(silver), at: CGPoint(x: px, y: size.height-11))
            }
            if tab != 1 {
                c.fill(Path(CGRect(x: 43, y: h+13, width: w, height: 2)),
                       with: .linearGradient(wavelengthGradient, startPoint: CGPoint(x: 43, y: 0), endPoint: CGPoint(x: w+43, y: 0)))
            }
            let sample = tab == 1 ? Int(48+ev*8) : band
            c.strokeLine(CGPoint(x: x(sample), y: 10), CGPoint(x: x(sample), y: h+12), Color.white.opacity(0.65))
            func trace(_ values: [Double]) -> Path {
                var p = Path()
                for (i,v) in values.enumerated() {
                    let pt = CGPoint(x: x(i), y: y(v))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                return p
            }
            let order = tab == 4 ? [0] : [0,1,2].filter { $0 != index } + [index]
            for i in order {
                let selected = i == index || tab == 4
                let color = tab == 4 ? Color(red: 1, green: 0.79, blue: 0.54) : (tab == 2 ? dyeColors[i] : recordColors[i])
                let path = trace(data[i])
                if selected {
                    var area = path
                    area.addLine(to: CGPoint(x: 43+w, y: y(0)))
                    area.addLine(to: CGPoint(x: 43, y: y(0)))
                    area.closeSubpath()
                    c.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.32),color.opacity(0.02)]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
                }
                if data[i] != old[i] {
                    c.stroke(trace(old[i]), with: .color(silver.opacity(0.75)), style: StrokeStyle(lineWidth: 1, dash: [4,4]))
                }
                c.stroke(path, with: .color(color.opacity(selected ? 1 : 0.66)), lineWidth: selected ? 2.5 : 1.5)
                let pt = CGPoint(x: x(sample), y: y(data[i][sample]))
                c.mark(pt, selected ? 5 : 3.5, graphite)
                c.mark(pt, selected ? 3.7 : 2.5, color)
            }
        }
        .accessibilityLabel(tab == 4 ? "Total film transmission" : profile.readout(tab,index,band,ev))
    }
}

// Project the same perforated frame five times. Spacing, thickness and tints
// illustrate the grouping only. Optical transmission is computed separately.
struct FilmStack: View {
    @Binding var index: Int
    let wavelength: Double
    let negative: Bool
    @Binding var yaw: Double
    @Binding var tilt: Double
    @ViewState private var start: CGPoint?
    @Binding var expanded: Bool
    var tune: ((Double) -> Void)?
    var finish: (() -> Void)?
    var guideStockID: String?
    var response: [Double]?
    var returning = false

    private var beam: Color {
        switch waveName(wavelength) {
        case "Violet": return .purple
        case "Blue": return .blue
        case "Cyan": return .cyan
        case "Green": return .green
        case "Yellow": return .yellow
        case "Orange": return .orange
        default: return .red
        }
    }

    private func plate(_ context: GraphicsContext, layer: Int, center: CGPoint, width: CGFloat) {
        var c = context
        let picked = layer == index
        let color: Color = layer == -1 ? (negative ? Color(red: 0.78, green: 0.36, blue: 0.15) : .gray)
            : layer == 3 ? Color(white: 0.85) : dyeColors[layer]
        let alpha = layer == 3 ? 0.25 : picked ? 0.99 : 0.83
        c.translateBy(x: center.x, y: center.y)
        c.scaleBy(x: width/600, y: width/600 * sin(tilt))
        c.rotate(by: .radians(yaw))
        let rect = CGRect(x: -300, y: -199, width: 600, height: 398)
        var frame = Path(roundedRect: rect, cornerRadius: 8)
        for n in 0..<10 {
            for y in [-185, 163] {
                let hole = CGRect(x: -281+n*59, y: y, width: 31, height: 22)
                frame.addRoundedRect(in: hole, cornerSize: CGSize(width: 4, height: 4))
            }
        }
        let gradient = Gradient(colors: [.black.opacity(0.79),color, .white.opacity(0.7), color, color.opacity(0.67)])
        var side = c
        side.translateBy(x: sin(yaw)*11, y: cos(yaw)*11)
        side.fill(frame, with: .color(color.opacity(alpha * 0.56)), style: FillStyle(eoFill: true))
        c.opacity = alpha
        c.fill(frame, with: .color(color), style: FillStyle(eoFill: true))
        c.fill(frame, with: .linearGradient(gradient, startPoint: CGPoint(x: -340, y: 110), endPoint: CGPoint(x: 360,y: -190)), style: FillStyle(eoFill: true))
        c.stroke(frame, with: .color(.white.opacity(picked ? 0.98 : 0.51)), lineWidth: picked ? 3 : 1.5)
        if layer < 3 {
            let inset = rect.insetBy(dx: 15, dy: 51)
            c.stroke(Path(inset), with: .color(.black.opacity(0.25)), lineWidth: 3)
            c.fill(Path(inset), with: .color(.black.opacity(0.11)))
            let text = Text("18    ▸   F I L M   C O M P U T E R     18A                        ▎▊ ▏▎▊ ▏▎ ▌   19  ▸").font(.system(size: 10, weight: .bold, design: .monospaced))
            c.draw(text.foregroundColor(.black.opacity(0.65)), at: CGPoint(x: 0, y: 152))
        }
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width-155, h = g.size.height-55
            let a = abs(cos(yaw))+0.67*abs(sin(yaw))
            let b = sin(tilt)*(abs(sin(yaw))+0.67*abs(cos(yaw)))
            let width = min((w-48)/a, h*(expanded ? 0.46 : 0.87)/b, w)
            let gap = expanded ? (h-b*width)/4.1 : 6
            let cx = w/2, cy = h/2+42
            Canvas { c, size in
                for i in -1...3 {
                    let dy = cy+CGFloat(1-i)*gap
                    let dx = cx - (i == index && expanded ? 7 : 0)
                    let center = CGPoint(x: dx, y: dy)
                    plate(c, layer: i, center: center, width: width)
                    if let response, response.indices.contains(i) {
                        let power = pow(response[i], 0.25)
                        let hit = CGPoint(x: returning ? cx + CGFloat(i+1)*width*0.084 : cx, y: dy)
                        c.mark(hit, 6 + 22 * power, beam.opacity(0.8 * power))
                        c.mark(hit, 2 + 10 * power, .white.opacity(power))
                    } else {
                        c.mark(center, 9, beam.opacity(0.65))
                    }
                    c.mark(center, 2, .white)
                    let point = CGPoint(x: dx+a*width/2, y: dy + width*sin(tilt)*(sin(yaw)-0.67*cos(yaw))/2)
                    let target = CGPoint(x: w+8, y: cy+CGFloat(1-i)*h/5)
                    let color: Color = i == index ? accent : .white.opacity(0.48)
                    c.strokeLine(point, target, color, width: i == index ? 1.8 : 1)
                    c.mark(point, i == index ? 5 : 2.5, color)
                }
                let top = CGPoint(x: cx, y: 8), bottom = CGPoint(x: cx, y: cy+2*gap)
                c.strokeLine(top,bottom,beam.opacity(0.12),width: 15)
                c.strokeLine(top,bottom,beam.opacity(0.48),width: 4)
                c.strokeLine(top,bottom,.white.opacity(0.84),width: 1)
                if returning {
                    let tip = CGPoint(x: cx + width*0.252, y: cy-gap)
                    c.strokeLine(bottom, tip, beam.opacity(0.6), width: 7)
                    c.strokeLine(bottom, tip, .white, width: 1.5)
                    c.strokeLine(tip, CGPoint(x: tip.x-10, y: tip.y+4), .white, width: 2)
                    c.strokeLine(tip, CGPoint(x: tip.x+1, y: tip.y+11), .white, width: 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                if start == nil { start = CGPoint(x: yaw, y: tilt) }
                yaw = min(1.38,max(0.08,(start?.x ?? 0)+value.translation.width/215))
                tilt = min(0.86,max(0.16,(start?.y ?? 0)-value.translation.height/310))
            }.onEnded { _ in start = nil })
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                for i in [2,1,0] {
                    let x = (tap.location.x-cx+(i == index && expanded ? 7 : 0))/width
                    let y = (tap.location.y-cy-CGFloat(1-i)*gap)/width/sin(tilt)
                    if abs(x*cos(yaw)+y*sin(yaw)) < 0.5 && abs(y*cos(yaw)-x*sin(yaw)) < 0.332 {
                        index = i
                        break
                    }
                }
            })
            if let tune, let finish {
                let pinX = cx - (expanded ? 7 : 0) + a*width/2
                let pinY = cy + CGFloat(1-index)*gap + width*sin(tilt)*(sin(yaw)-0.67*cos(yaw))/2
                Circle().strokeBorder(accent,lineWidth: 2).frame(width: 17,height: 17)
                    .background(Circle().fill(graphite))
                    .overlay { Circle().fill(accent).frame(width: 8,height: 8) }
                    .padding(6).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                        tune(-value.translation.height/180)
                    }.onEnded { _ in finish() })
                    .help("Drag up or down to adjust the selected parameter")
                    .position(x: pinX,y: pinY)
            }
            ForEach(-1..<4, id: \.self) { i in
                Group {
                    if (0...2).contains(i) {
                        Button { index = i } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    if let response {
                                        Text(recordNames[i])
                                        Spacer()
                                        Text(String(format: returning ? "%.2f%%" : "%.1f%%", response[i] * 100)).monospacedDigit()
                                            .foregroundStyle(recordColors[i])
                                    } else {
                                        Text(recordNames[i]+" record")
                                    }
                                }.fontWeight(index == i ? .semibold : .regular)
                                HStack(spacing: 6) {
                                    Circle().fill(dyeColors[i]).frame(width: 7, height: 7)
                                    Text(dyeNames[i]+" dye").font(.callout)
                                }.foregroundStyle(index == i ? dyeColors[i] : silver)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    } else {
                        Text(i == 3 ? "Protective coat" : "Film base").foregroundStyle(silver)
                    }
                }.frame(width: 128, alignment: .leading)
                    .position(x: w+82, y: cy+CGFloat(1-i)*h/5)
            }
            HStack {
                Button { expanded.toggle() } label: {
                    Label(expanded ? "Exploded schematic" : "Stacked schematic", systemImage: "square.3.layers.3d")
                }
                Spacer()
                if let guideStockID {
                    InsideFilmButton(stockID: guideStockID, startOnLayers: true)
                }
                if g.size.width > 400 || guideStockID == nil { Text("Drag to rotate") }
                Button { yaw = 0.48; tilt = 0.34 } label: { Image(systemName: "arrow.counterclockwise") }
                    .help("Reset view")
            }.buttonStyle(.plain).font(.callout).foregroundStyle(silver).padding(15)
        }
    }
}
