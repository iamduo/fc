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
    var step: Double {
        switch self {
        case .film, .paper: return 0.5
        case .warmth: return 0.1
        case .tint: return 0.05
        }
    }
    var maxCenter: Double { round2(bound - 2 * step) }
    var unit: String { self == .film || self == .paper ? " EV" : "" }
    func available(_ edit: Edit) -> Bool { self != .paper || edit.material == "negative" }
    func read(_ edit: Edit) -> Double { edit.manual[rawValue] ?? 0 }
    func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    func domain(at value: Double) -> ClosedRange<Double> { min(-bound, value)...max(bound, value) }
    func center(around value: Double) -> Double {
        if abs(value) > bound + 1e-8 { return value }
        let snapped = round2((value / step).rounded() * step)
        return min(maxCenter, max(-maxCenter, snapped))
    }
    func alignCenter(_ stored: Double?, for value: Double) -> Double {
        if abs(value) > bound + 1e-8 { return value }
        guard let stored, abs(stored) <= bound + 1e-8 else { return center(around: value) }
        let c = min(maxCenter, max(-maxCenter, stored))
        let low = c - 2 * step, high = c + 2 * step
        if value > low + 1e-8 && value < high - 1e-8 { return c }
        if value >= high - 1e-8 {
            let count = max(1, ceil((value - step - c) / step - 1e-8))
            return min(maxCenter, round2(c + count * step))
        }
        let count = max(1, ceil((c - (value + step)) / step - 1e-8))
        return max(-maxCenter, round2(c - count * step))
    }
    func stops(centeredAt center: Double, value: Double) -> [Double] {
        if abs(value) > bound + 1e-8 {
            if value > bound {
                return (-4...0).map { i in i == 0 ? value : round2(value + Double(i) * step) }
            }
            return (0...4).map { i in i == 0 ? value : round2(value + Double(i) * step) }
        }
        let c = min(maxCenter, max(-maxCenter, center))
        return (-2...2).map { i in
            let x = round2(c + Double(i) * step)
            return abs(x - value) < 1e-8 ? value : x
        }
    }
    func number(_ value: Double, units: Bool = false) -> String {
        let n = abs(value) < 0.005 ? 0.0 : value
        return String(format: n > 0 ? "%+.2f" : "%.2f", n) + (units ? unit : "")
    }
    @MainActor func set(_ value: Double, on m: Studio, exact: Bool = false) {
        guard !m.exporting, available(m.edit), value.isFinite else { return }
        let old = read(m.edit)
        // Pins can extend beyond normal travel. Allow movement back into range.
        let input = exact ? value : round2(value)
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

    @Published private var centers: [Adjustment: Double] = [:]
    private var centersDocument: Int?

    func recenter(_ axis: Adjustment, around value: Double, document: Int) {
        if centersDocument != document {
            centers = [:]
            centersDocument = document
        }
        centers[axis] = axis.center(around: value)
        hover = nil
    }
    func key(_ m: Studio) -> ScaleRequest {
        let axis = selected.available(m.edit) ? selected : .film
        let value = axis.read(m.edit)
        let stored = centersDocument == m.document ? centers[axis] : nil
        let center = axis.alignCenter(stored, for: value)
        let stops = axis.stops(centeredAt: center, value: value)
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
    func refresh(_ m: Studio, request: ScaleRequest, liveWindow: Bool = false) async {
        func matches() -> Bool {
            let current = key(m)
            if !liveWindow { return request == current }
            return request.session == current.session && request.axis == current.axis && request.stops == current.stops
        }
        guard !Task.isCancelled, matches() else { return }
        hover = nil
        problem = ""
        if rendered == request && items.count == 5 { return }
        if liveWindow, rendered?.session == request.session, rendered?.axis == request.axis,
           rendered?.stops == request.stops, items.count == 5 { return }
        if rendered?.session != request.session || rendered?.axis != request.axis { clear() }
        do {
            // Give the main image priority while editing or rapidly moving through the controls.
            try await Task.sleep(for: .milliseconds(45))
            guard matches(), m.hasImage else { return }
            let response = try await m.scaleFrames(axis: request.axis.rawValue, stops: request.stops)
            guard !Task.isCancelled, matches() else { return }
            if centersDocument != m.document {
                centers = [:]
                centersDocument = m.document
            }
            let value = request.axis.read(request.edit)
            centers[request.axis] = abs(value) > request.axis.bound + 1e-8 ? value : request.stops[2]
            items = response
            rendered = request
        } catch {
            if !Task.isCancelled && matches() {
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
    @ViewState private var fullDrag = false
    @ViewState private var fullHover = false
    @ViewState private var retry = 0
    let height: CGFloat

    var request: ScaleRequest { scale.key(m) }
    var axis: Adjustment { request.axis }
    var values: [Double] {
        if let drag { return drag }
        if fullDrag { return request.stops }
        let rendered = scale.items.compactMap { $0.metadata["value"] }
        return rendered.count == 5 ? rendered : request.stops
    }
    var ready: Bool { scale.rendered == request && scale.items.count == 5 }
    var stopsAligned: Bool {
        scale.rendered?.session == request.session && scale.rendered?.axis == request.axis
            && scale.rendered?.stops == request.stops && scale.items.count == 5
    }
    var dragging: Bool { drag != nil || fullDrag }
    var activeValue: Double { scale.audition(m)?.metadata["value"] ?? axis.read(m.edit) }
    private var refreshTaskID: ScaleRequest? {
        guard m.hasImage, drag == nil else { return nil }
        if !fullDrag { return request }
        var edit = request.edit
        edit.manual[request.axis.rawValue] = 0
        return ScaleRequest(session: request.session, edit: edit, axis: request.axis, stops: request.stops)
    }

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
                            let isSelected = fullDrag
                                ? (item.metadata["value"].map { abs($0 - activeValue) < 0.005 } ?? false)
                                : (scale.hover == nil && item.metadata["delta"] == 0)
                            if scale.hover == item.id || isSelected { Rectangle().strokeBorder(accent, lineWidth: 1.5) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .onHover { inside in
                        if inside && ready && !dragging { scale.hover = item.id }
                        else if scale.hover == item.id { scale.hover = nil }
                    }
                    .accessibilityLabel(axis.title + " " + axis.number(item.metadata["value"] ?? 0, units: true))
                    .accessibilityAddTraits(item.metadata["delta"] == 0 ? .isSelected : [])
            }
        }
        .frame(width: width, height: height)
        .background(Color.white.opacity(0.045))
        .opacity(ready || drag != nil || (fullDrag && stopsAligned) ? 1 : 0.58)
        .disabled(!ready || fullDrag)
        .overlay {
            if !scale.problem.isEmpty {
                Button("Retry previews") { retry += 1 }.help(scale.problem)
            } else if scale.items.isEmpty && m.hasImage {
                ProgressView().controlSize(.small)
            }
        }
    }

    func stepButton(_ direction: Double, width: CGFloat) -> some View {
        let current = axis.read(m.edit)
        let limit = axis.domain(at: current)
        let target = min(limit.upperBound, max(limit.lowerBound, axis.round2(current + direction * axis.step)))
        let enabled = abs(target - current) > 1e-8 && !m.exporting
        return Button {
            axis.set(target, on: m)
        } label: {
            Image(systemName: direction > 0 ? "chevron.right" : "chevron.left")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(enabled ? silver : silver.opacity(0.28))
                .frame(width: max(22, min(36, width)), height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel((direction > 0 ? "Increase " : "Decrease ") + axis.title)
        .help("\(direction > 0 ? "Increase" : "Decrease") \(axis.title.lowercased()) by \(tickLabel(axis.step, end: true).replacingOccurrences(of: "+", with: ""))")
    }

    func ruler(width: CGFloat) -> some View {
        let steps = values
        let current = activeValue
        let domain = axis.domain(at: current)
        let tile = (width - 8) / 5
        let left = tile / 2
        let travel = width - 2 * left
        let hasMoreLeft = steps.count == 5 && steps[0] > domain.lowerBound + 1e-8
        let hasMoreRight = steps.count == 5 && steps[4] < domain.upperBound - 1e-8
        return Canvas { ctx, _ in
            guard steps.count == 5 else { return }
            let minor = travel / 32
            if hasMoreLeft {
                for j in 1...2 {
                    let x = left - CGFloat(j) * minor
                    if x > 22 {
                        ctx.fill(Path(CGRect(x: x, y: 8, width: 1, height: 6)),
                                 with: .color(.white.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            if hasMoreRight {
                for j in 1...2 {
                    let x = left + travel + CGFloat(j) * minor
                    if x < width - 22 {
                        ctx.fill(Path(CGRect(x: x, y: 8, width: 1, height: 6)),
                                 with: .color(.white.opacity(j == 1 ? 0.34 : 0.16)))
                    }
                }
            }
            for i in 0...32 {
                let x = left + travel * CGFloat(i) / 32
                let major = i % 8 == 0
                let endStop = (i == 0 && !hasMoreLeft) || (i == 32 && !hasMoreRight)
                let h = major ? 12.0 : (i % 4 == 0 ? 9.0 : 5.5)
                ctx.fill(Path(CGRect(x: endStop ? x - 0.5 : x, y: 7, width: endStop ? 2 : 1, height: h)),
                         with: .color(.white.opacity(major ? 0.92 : 0.48)))
                if major {
                    let stopValue = steps[i / 8]
                    let active = abs(stopValue - current) < 0.005
                    let text = tickLabel(stopValue, end: i == 32)
                    let label = Text(text).font(.system(size: width < 600 ? 11 : 12.5, weight: active ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(active ? accent : .white.opacity(0.84))
                    ctx.draw(label, at: CGPoint(x: x, y: 30))
                }
            }
            let span = steps[4] - steps[0]
            if span > 1e-8 {
                let t = min(1, max(0, (current - steps[0]) / span))
                let x = left + t * travel
                var indicator = Path()
                indicator.move(to: .init(x: x, y: 0))
                indicator.addLine(to: .init(x: x + 4.5, y: 9))
                indicator.addLine(to: .init(x: x, y: 16))
                indicator.addLine(to: .init(x: x - 4.5, y: 9))
                indicator.closeSubpath()
                ctx.fill(indicator, with: .color(accent))
            }
        }
        .frame(width: width, height: 40)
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
        .overlay(alignment: .leading) { stepButton(-1, width: left - 12) }
        .overlay(alignment: .trailing) { stepButton(1, width: left - 12) }
        .help("Fine window. Drag to adjust \(axis.title.lowercased()), hover a crop to preview, click to apply.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(axis.title)
        .accessibilityValue(axis.number(axis.read(m.edit), units: true))
        .accessibilityAdjustableAction { direction in
            axis.set(axis.read(m.edit) + (direction == .increment ? 0.01 : -0.01), on: m)
        }
    }

    func rangeTrack(width: CGFloat) -> some View {
        let steps = values
        let current = activeValue
        let domain = axis.domain(at: current)
        let span = max(1e-8, domain.upperBound - domain.lowerBound)
        let leftLabel = tickLabel(domain.lowerBound, end: false)
        let rightLabel = tickLabel(domain.upperBound, end: true)
        let inset = min(56, max(38, width * 0.072))
        let railWidth = max(40, width - 2 * inset)
        let pos: (Double) -> CGFloat = { value in
            inset + CGFloat(min(1, max(0, (value - domain.lowerBound) / span))) * railWidth
        }
        return Canvas { ctx, size in
            let midY = size.height * 0.5
            let endColor = Color.white.opacity(fullHover || fullDrag ? 0.82 : 0.52)
            let labelFont = Font.system(size: width < 600 ? 10 : 10.5).monospacedDigit()
            ctx.draw(Text(leftLabel).font(labelFont).foregroundStyle(endColor),
                     at: CGPoint(x: inset - 8, y: midY), anchor: .trailing)
            ctx.draw(Text(rightLabel).font(labelFont).foregroundStyle(endColor),
                     at: CGPoint(x: width - inset + 8, y: midY), anchor: .leading)

            // Full-range baseline rail.
            ctx.fill(Path(CGRect(x: inset, y: midY - 0.5, width: railWidth, height: 1)),
                     with: .color(.white.opacity(fullHover || fullDrag ? 0.28 : 0.18)))

            // Subtle fine-step ticks along the full range and a taller center zero mark.
            let count = Int((axis.bound / axis.step).rounded())
            for i in -count...count {
                let v = axis.round2(Double(i) * axis.step)
                let x = pos(v)
                let zero = i == 0
                let tickH: CGFloat = zero ? 8 : 4
                ctx.fill(Path(CGRect(x: x - 0.5, y: midY - tickH / 2, width: 1, height: tickH)),
                         with: .color(.white.opacity(zero ? 0.48 : 0.22)))
            }

            // Aperture frame showing where the visible fine strip sits inside the full range.
            if steps.count == 5 {
                let x0 = pos(steps[0]), x1 = pos(steps[4])
                let rect = CGRect(x: x0, y: midY - 5.5, width: max(6, x1 - x0), height: 11)
                ctx.fill(Path(rect), with: .color(.white.opacity(fullHover || fullDrag ? 0.18 : 0.11)))
                ctx.stroke(Path(rect), with: .color(.white.opacity(fullHover || fullDrag ? 0.78 : 0.50)), lineWidth: 1)
            }

            // Current value marker on the full range.
            let mx = pos(current)
            ctx.fill(Path(CGRect(x: mx - 1.25, y: midY - 6.5, width: 2.5, height: 13)),
                     with: .color(accent))
        }
        .frame(width: width, height: 24)
        .contentShape(Rectangle())
        .onHover { fullHover = $0 }
        .gesture(DragGesture(minimumDistance: 0).onChanged { event in
            guard m.hasImage, !m.exporting else { return }
            if !fullDrag {
                fullDrag = true
                scale.hover = nil
                m.groupDrag(true)
            }
            let fraction = min(1, max(0, (event.location.x - inset) / railWidth))
            let target = domain.lowerBound + fraction * span
            axis.set(target, on: m)
            scale.recenter(axis, around: axis.read(m.edit), document: m.document)
        }.onEnded { _ in
            fullDrag = false
            m.groupDrag(false)
        })
        .help("Full range (\(leftLabel) to \(rightLabel)). Click or drag to jump anywhere in range.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(axis.title) full range")
        .accessibilityValue(axis.number(axis.read(m.edit), units: true))
        .accessibilityAdjustableAction { direction in
            let next = axis.read(m.edit) + (direction == .increment ? axis.step : -axis.step)
            axis.set(next, on: m)
            scale.recenter(axis, around: axis.read(m.edit), document: m.document)
        }
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                images(width: geo.size.width)
                ruler(width: geo.size.width)
                rangeTrack(width: geo.size.width)
            }
        }
        .frame(height: height + 64)
        .task(id: refreshTaskID) {
            guard m.hasImage else { scale.clear(); return }
            guard drag == nil else { return }
            await scale.refresh(m, request: request, liveWindow: fullDrag)
        }
        .id(retry)
        .onChange(of: m.mode) { _, _ in scale.hover = nil }
        .onDisappear { scale.hover = nil; drag = nil; fullDrag = false; m.groupDrag(false) }
    }
}
