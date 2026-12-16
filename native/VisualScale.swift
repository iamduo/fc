import SwiftUI

enum Adjustment: String, CaseIterable {
    case film = "film_ev", paper = "print_ev", warmth, tint

    var title: String {
        switch self {
        case .film: return "Exposure"
        case .paper: return "Paper"
        case .warmth: return "Warmth"
        case .tint: return "Tint"
        }
    }
    var bound: Double {
        switch self {
        case .film: return 3
        case .paper: return 2
        case .warmth: return 0.6
        case .tint: return 0.45
        }
    }
    var unit: String { self == .film || self == .paper ? " EV" : "" }
    func available(_ edit: Edit) -> Bool { self != .paper || edit.material == "negative" }
    func read(_ edit: Edit) -> Double { edit.manual[rawValue] ?? 0 }
    func number(_ value: Double, units: Bool = false) -> String {
        let n = abs(value) < 0.005 ? 0.0 : value
        return String(format: n > 0 ? "%+.2f" : "%.2f", n) + (units ? unit : "")
    }
    @MainActor func set(_ value: Double, on m: Studio, exact: Bool = false) {
        guard !m.exporting, available(m.edit), value.isFinite else { return }
        let old = read(m.edit)
        // Pins can extend beyond normal travel. Allow movement back into range.
        let input = exact ? value : (value * 100).rounded() / 100
        let next = min(max(bound, old), max(min(-bound, old), input))
        guard abs(next - old) > 1e-10 else { return }
        m.edit.manual[rawValue] = next
        m.changed(slow: true)
    }
}

// A strip is valid for one edit. The inspection point is deliberately absent:
// the five small working frames are cropped in the view, with no worker round trip.
struct ScaleRequest: Equatable {
    let session: Int
    let edit: Edit
    let axis: Adjustment
    let stops: [Double]
}

@MainActor final class VisualScale: ObservableObject {
    @Published var selected: Adjustment = .film
    @Published private(set) var items: [ProofItem] = []
    @Published private(set) var rendered: ScaleRequest?
    @Published private(set) var problem = ""
    @Published var hover: Int?

    @Published private var anchors: [Adjustment: Double] = [:]
    var fine: Bool { anchors[selected] != nil }
    func setFine(_ on: Bool, _ m: Studio) {
        anchors[selected] = on ? selected.read(m.edit) : nil
        hover = nil
    }
    func key(_ m: Studio) -> ScaleRequest {
        let axis = selected.available(m.edit) ? selected : .film
        let value = axis.read(m.edit), limit = axis.bound
        let step = axis == .tint ? 0.05 : axis == .warmth ? 0.1 : 0.5
        let half = (limit * 50).rounded() / 100
        var stops = [min(-limit,value), -half, 0, half, max(limit,value)]
        if let anchor = anchors[axis] {
            let reach = limit - 2 * step
            let start = min(reach, max(-reach, (anchor / step).rounded() * step))
            let shift = max(0, ceil(abs(value - start) / step - 1e-8) - 2) * step
            let center = abs(value) > limit ? value - (value < 0 ? -2 : 2) * step :
                start + (value < start ? -shift : shift)
            stops = (-2...2).map { i in
                let x = center + Double(i) * step
                return abs(x - value) < 1e-8 ? value : (x * 100).rounded() / 100
            }
        }
        return ScaleRequest(session: m.session, edit: m.edit, axis: axis, stops: stops)
    }
    func audition(_ m: Studio) -> ProofItem? {
        guard let hover, rendered == key(m), m.mode == "current", !m.picking, !m.exporting,
              items.indices.contains(hover), items[hover].metadata["delta"] != 0 else { return nil }
        return items[hover]
    }
    func clear() {
        items = []
        rendered = nil
        hover = nil
        problem = ""
    }
    func refresh(_ m: Studio, request: ScaleRequest) async {
        guard !Task.isCancelled, request == key(m) else { return }
        hover = nil
        problem = ""
        if rendered == request && items.count == 5 { return }
        if rendered?.session != request.session || rendered?.axis != request.axis { clear() }
        do {
            // Give the main image priority while editing or rapidly moving through the controls.
            try await Task.sleep(for: .milliseconds(120))
            guard request == key(m), m.hasImage else { return }
            let response = try await m.scaleFrames(axis: request.axis.rawValue, stops: request.stops)
            guard !Task.isCancelled, request == key(m) else { return }
            if fine { anchors[request.axis] = request.stops[2] }
            items = response
            rendered = request
        } catch {
            if !Task.isCancelled && request == key(m) {
                clear()
                problem = error.localizedDescription
            }
        }
    }
    func adopt(_ index: Int, on m: Studio) {
        hover = nil
        guard rendered == key(m), items.indices.contains(index),
              let value = items[index].metadata["value"] else { return }
        key(m).axis.set(value, on: m, exact: true)
    }
}


struct LinkedCrop: View {
    let image: NSImage
    let point: CGPoint
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let region = linkedRegion(at: point, image: image.size, aspect: max(0.1, size.width / max(1, size.height)))
            let w = size.width / region.width, h = size.height / region.height
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: w, height: h)
                .offset(x: -region.minX * w, y: -region.minY * h)
        }.clipped().allowsHitTesting(false)
    }
}

struct VisualStrip: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    @ViewState private var drag: [Double]?
    @ViewState private var retry = 0
    let height: CGFloat

    var request: ScaleRequest { scale.key(m) }
    var axis: Adjustment { request.axis }
    var values: [Double] { drag ?? scale.items.compactMap { $0.metadata["value"] } }
    var ready: Bool { scale.rendered == request && scale.items.count == 5 }

    func tickLabel(_ value: Double, end: Bool) -> String {
        if abs(value) < 0.00001 { return "0" }
        let number = String(format: "%+.2f", value)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return number + (end ? axis.unit : "")
    }

    func images(width: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(scale.items) { item in
                Button { scale.adopt(item.id, on: m) } label: {
                    LinkedCrop(image: item.image, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                        .frame(width: (width - 8) / 5, height: height)
                        .overlay {
                            if scale.hover == item.id || (scale.hover == nil && item.metadata["delta"] == 0) { Rectangle().strokeBorder(accent, lineWidth: 1.5) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .onHover { inside in
                        if inside && ready { scale.hover = item.id }
                        else if scale.hover == item.id { scale.hover = nil }
                    }
                    .accessibilityLabel(axis.title + " " + axis.number(item.metadata["value"] ?? 0, units: true))
                    .accessibilityAddTraits(item.metadata["delta"] == 0 ? .isSelected : [])
            }
        }
        .frame(width: width, height: height)
        .background(Color.white.opacity(0.045))
        .opacity(ready || drag != nil ? 1 : 0.58)
        .disabled(!ready)
        .overlay {
            if !scale.problem.isEmpty {
                Button("Retry previews") { retry += 1 }.help(scale.problem)
            } else if scale.items.isEmpty && m.hasImage {
                ProgressView().controlSize(.small)
            }
        }
    }

    func ruler(width: CGFloat) -> some View {
        let steps = values
        let current = axis.read(m.edit)
        let left = min(20, width * 0.05)
        let travel = width - 2 * left
        return Canvas { ctx, size in
            guard steps.count == 5 else { return }
            for i in 0...32 {
                let x = left + travel * CGFloat(i) / 32
                let h = i % 8 == 0 ? 13.0 : (i % 4 == 0 ? 10.0 : 6.0)
                ctx.fill(Path(CGRect(x: x, y: 8, width: 1, height: h)),
                         with: .color(.white.opacity(i % 8 == 0 ? 0.9 : 0.55)))
                if i % 8 == 0 {
                    let text = tickLabel(steps[i / 8], end: i == 32)
                    let label = Text(text).font(.system(size: width < 600 ? 11 : 13).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.86))
                    ctx.draw(label, at: CGPoint(x: min(width - 26, max(22, x)), y: 33))
                }
            }
            let t = min(1, max(0, (current - steps[0]) / (steps[4] - steps[0])))
            let x = left + t * travel
            var indicator = Path()
            indicator.move(to: .init(x: x, y: 0))
            indicator.addLine(to: .init(x: x + 5, y: 10))
            indicator.addLine(to: .init(x: x, y: 17))
            indicator.addLine(to: .init(x: x - 5, y: 10))
            indicator.closeSubpath()
            ctx.fill(indicator, with: .color(accent))
        }
        .frame(width: width, height: 43)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { event in
            guard steps.count == 5, ready || drag != nil else { return }
            if drag == nil {
                drag = steps
                scale.hover = nil
                m.groupDrag(true)
            }
            let fraction = min(1, max(0, (event.location.x - left) / travel))
            axis.set(steps[0] + fraction * (steps[4] - steps[0]), on: m)
        }.onEnded { _ in
            drag = nil
            m.groupDrag(false)
        })
        .help("Drag to adjust \(axis.title.lowercased()). Hover over a crop to preview, click to apply.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(axis.title)
        .accessibilityValue(axis.number(current, units: true))
        .accessibilityAdjustableAction { direction in
            axis.set(current + (direction == .increment ? 0.01 : -0.01), on: m)
        }
    }
    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                images(width: geo.size.width)
                ruler(width: geo.size.width)
            }
        }
        .frame(height: height + 43)
        .task(id: m.hasImage && drag == nil ? request : nil) {
            guard m.hasImage else { scale.clear(); return }
            guard drag == nil else { return }
            await scale.refresh(m, request: request)
        }
        .id(retry)
        .onChange(of: m.mode) { _, _ in scale.hover = nil }
        .onDisappear { scale.hover = nil; m.groupDrag(false) }
    }
}
