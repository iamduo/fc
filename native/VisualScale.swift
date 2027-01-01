import SwiftUI

enum Adjustment: String, CaseIterable {
    case film = "film_ev", paper = "print_ev", warmth, tint

    var title: String {
        switch self {
        case .film: return "Film Exposure"
        case .paper: return "Print Exposure"
        case .warmth: return "Warmth"
        case .tint: return "Tint"
        }
    }
    func title(for edit: Edit) -> String {
        if self == .paper { return EditingStage.outputExposureTitle(edit.scanOutputID) }
        if self == .film && edit.isDigital { return "Exposure" }
        return title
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
    func available(_ edit: Edit) -> Bool { self != .paper || edit.material == "negative" || edit.material == "bw" }
    func read(_ edit: Edit) -> Double { edit.manual[rawValue] ?? 0 }
    func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    func domain(at value: Double) -> ClosedRange<Double> { min(-bound, value)...max(bound, value) }
    func fullStops(at value: Double) -> [Double] {
        let half = round2(bound / 2)
        return [min(-bound, value), -half, 0, half, max(bound, value)]
    }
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
    func shortNumber(_ value: Double, units: Bool = false) -> String {
        if abs(value) < 0.00001 { return "0" }
        let number = String(format: "%+.2f", value)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return number + (units ? unit : "")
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

extension Studio {
    var stageControls: [Adjustment] {
        if editingStage == .output {
            if edit.material == "bw" { return [.paper] }
            return edit.material == "negative" ? [.paper, .warmth, .tint] : []
        }
        if edit.material == "reversal" {
            return filmCalibrationOpen ? [.warmth, .tint] : [.film]
        }
        return (edit.material == "negative" || edit.material == "bw") ? [.film] : [.film, .warmth, .tint]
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
    @Published private(set) var selected: Adjustment = .film
    private var outputSelection: (document: Int, axis: Adjustment)?

    func select(_ control: Adjustment, on m: Studio) {
        hover = nil
        if m.stageControls.contains(.paper), control != .film {
            outputSelection = (m.document, control)
        }
        selected = control
    }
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
        let controls = m.stageControls
        let remembered = outputSelection?.document == m.document ? outputSelection?.axis : nil
        let fallback = remembered.flatMap { controls.contains(.paper) && controls.contains($0) ? $0 : nil } ?? controls.first ?? .film
        let axis = controls.contains(selected) ? selected : fallback
        let value = axis.read(m.edit)
        let stored = centersDocument == m.document ? centers[axis] : nil
        let center = axis.alignCenter(stored, for: value)
        let stops = axis.stops(centeredAt: center, value: value)
        var canonicalEdit = m.edit
        canonicalEdit.manual[axis.rawValue] = 0
        return ScaleRequest(session: m.session, edit: canonicalEdit, axis: axis, stops: stops)
    }
    func audition(_ m: Studio) -> ProofItem? {
        guard !m.stageControls.isEmpty, let hover, rendered == key(m), m.mode == "current", !m.picking, !m.exporting,
              items.indices.contains(hover),
              let value = items[hover].metadata["value"],
              abs(value - key(m).axis.read(m.edit)) > 1e-8 else { return nil }
        return items[hover]
    }
    func clear() {
        items = []
        rendered = nil
        hover = nil
        problem = ""
    }
    func refresh(_ m: Studio, request: ScaleRequest) async {
        func matches() -> Bool { request == key(m) }
        guard !Task.isCancelled, matches() else { return }
        hover = nil
        problem = ""
        if rendered == request && items.count == 5 { return }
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
            let value = request.axis.read(m.edit)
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
    @ViewState private var scrubbing = false
    @ViewState private var retry = 0
    @ViewState private var scrollState = ScrollAccumulator()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let height: CGFloat

    private final class ScrollAccumulator {
        var remainder = 0.0
        var lastCrossedStop: Int?
    }

    var request: ScaleRequest { scale.key(m) }
    var axis: Adjustment { request.axis }
    var values: [Double] {
        let rendered = scale.items.compactMap { $0.metadata["value"] }
        return rendered.count == 5 ? rendered : request.stops
    }
    var ready: Bool { scale.rendered == request && scale.items.count == 5 }
    var activeValue: Double { scale.audition(m)?.metadata["value"] ?? axis.read(m.edit) }
    private var refreshTaskID: ScaleRequest? {
        guard m.hasImage, !scrubbing else { return nil }
        return request
    }

    private func recenterIfNeeded(for value: Double) {
        let stops = values
        guard stops.count == 5 else { return }
        if value < stops[0] - 1e-8 || value > stops[4] + 1e-8 {
            scale.recenter(axis, around: value, document: m.document)
        }
    }

    func images(width: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(scale.items) { item in
                Button { scale.adopt(item.id, on: m) } label: {
                    LinkedCrop(image: item.image, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                        .frame(width: (width - 8) / 5, height: height)
                        .overlay {
                            let stopVal = item.metadata["value"]
                            let isSelected = scale.hover == nil && (stopVal.map { abs($0 - activeValue) < 0.005 } ?? false)
                            if scale.hover == item.id || isSelected { ProofOutline(preview: !isSelected) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .onHover { inside in
                        if inside && ready && !scrubbing { scale.hover = item.id }
                        else if scale.hover == item.id { scale.hover = nil }
                    }
                    .accessibilityLabel(axis.title(for: m.edit) + " " + axis.number(item.metadata["value"] ?? 0, units: true))
                    .accessibilityAddTraits((item.metadata["value"].map { abs($0 - activeValue) < 0.005 } ?? false) ? .isSelected : [])
            }
        }
        .frame(width: width, height: height)
        .background(Color.white.opacity(0.045))
        .overlay {
            if !scale.problem.isEmpty {
                Button("Retry previews") { retry += 1 }.help(scale.problem)
            } else if scale.items.isEmpty && m.hasImage {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func handleScrollDelta(_ pixels: CGFloat, fine: Bool, stripWidth: CGFloat) {
        guard m.hasImage, !m.exporting else { return }
        let current = axis.read(m.edit)
        let domain = axis.domain(at: current)
        let tapeWidth = max(120, stripWidth - 60)
        let stepPx = max(48, min(92, tapeWidth / 5.2))
        let factor = fine ? 0.25 : 1.0
        let raw = current + scrollState.remainder + Double(pixels / stepPx) * axis.step * factor
        let clamped = min(domain.upperBound, max(domain.lowerBound, raw))
        let rounded = axis.round2(clamped)
        scrollState.remainder = clamped - rounded
        guard abs(rounded - current) > 1e-10 else { return }
        let stopIndex = Int((rounded / max(1e-8, axis.step)).rounded())
        let crossedZero = (current < -1e-8 && rounded >= 0) || (current > 1e-8 && rounded <= 0)
        let hitEnd = (rounded <= domain.lowerBound + 1e-8 && current > domain.lowerBound + 1e-8) ||
            (rounded >= domain.upperBound - 1e-8 && current < domain.upperBound - 1e-8)
        let crossedMajor = scrollState.lastCrossedStop != nil && stopIndex != scrollState.lastCrossedStop
            && abs(rounded - Double(stopIndex) * axis.step) < 0.015
        if crossedZero || hitEnd || crossedMajor {
            FilmIdentity.detentHaptic(reduceMotion: reduceMotion)
        }
        scrollState.lastCrossedStop = stopIndex
        axis.set(rounded, on: m)
    }

    var body: some View {
        let current = activeValue
        let domain = axis.domain(at: current)
        let stops = values
        let windowRange = (stops.first ?? domain.lowerBound)...(stops.last ?? domain.upperBound)
        let canDec = current > domain.lowerBound + 1e-8 && !m.exporting
        let canInc = current < domain.upperBound - 1e-8 && !m.exporting
        let stepText = axis.shortNumber(axis.step, units: true).replacingOccurrences(of: "+", with: "")

        GeometryReader { geo in
            VStack(spacing: 0) {
                images(width: geo.size.width)
                VernierTape(
                    value: current,
                    domain: domain,
                    step: axis.step,
                    subdivisions: 10,
                    precision: 0.01,
                    compact: geo.size.width < 560,
                    height: 40,
                    canDecrement: canDec,
                    canIncrement: canInc,
                    decrementLabel: "Decrease " + axis.title(for: m.edit),
                    incrementLabel: "Increase " + axis.title(for: m.edit),
                    decrementHelp: "Decrease \(axis.title(for: m.edit).lowercased()) by \(stepText)",
                    incrementHelp: "Increase \(axis.title(for: m.edit).lowercased()) by \(stepText)",
                    accessibilityLabel: axis.title(for: m.edit),
                    accessibilityValue: axis.number(axis.read(m.edit), units: true),
                    label: { axis.shortNumber($0) },
                    onBegin: {
                        scrubbing = true
                        scale.hover = nil
                        m.groupDrag(true)
                    },
                    onChange: { next in
                        axis.set(next, on: m)
                    },
                    onCommit: { final in
                        recenterIfNeeded(for: final)
                        scrubbing = false
                        m.groupDrag(false)
                    },
                    onStep: { dir in
                        let now = axis.read(m.edit)
                        let limit = axis.domain(at: now)
                        let target = min(limit.upperBound, max(limit.lowerBound, axis.round2(now + Double(dir) * axis.step)))
                        axis.set(target, on: m)
                    },
                    onAdjust: { dir in
                        axis.set(axis.read(m.edit) + Double(dir) * 0.01, on: m)
                    }
                )
                .help("Drag or scroll to adjust \(axis.title(for: m.edit).lowercased()) across the full range. Hold Shift while scrolling for finer steps.")
                VernierRangeBar(
                    value: current,
                    domain: domain,
                    window: windowRange,
                    leftLabel: axis.shortNumber(domain.lowerBound, units: false),
                    rightLabel: axis.shortNumber(domain.upperBound, units: true),
                    compact: geo.size.width < 560
                )
            }
            .background(
                ScrollWheelCatcher(
                    onBegin: {
                        scrubbing = true
                        scale.hover = nil
                        scrollState.remainder = 0
                        scrollState.lastCrossedStop = Int((axis.read(m.edit) / max(1e-8, axis.step)).rounded())
                        m.groupDrag(true)
                    },
                    onDelta: { px, fine in
                        handleScrollDelta(px, fine: fine, stripWidth: geo.size.width)
                    },
                    onEnd: {
                        scrollState.remainder = 0
                        scrollState.lastCrossedStop = nil
                        recenterIfNeeded(for: axis.read(m.edit))
                        scrubbing = false
                        m.groupDrag(false)
                    }
                )
            )
        }
        .frame(height: height + 55)
        .task(id: refreshTaskID) {
            guard m.hasImage, !scrubbing else {
                if !m.hasImage { scale.clear() }
                return
            }
            await scale.refresh(m, request: request)
        }
        .id(retry)
        .onChange(of: m.mode) { _, _ in scale.hover = nil }
        .onDisappear { scale.hover = nil; scrubbing = false; m.groupDrag(false) }
    }
}

/// 5-Frame Linked-Crop Exposure / Balance Strip docked inside the calibrated Darkroom photo well.
struct VisualStripTiles: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    var height: CGFloat = 76

    var request: ScaleRequest { scale.key(m) }
    var axis: Adjustment { request.axis }
    var ready: Bool { scale.rendered == request && scale.items.count == 5 }
    var activeValue: Double { scale.audition(m)?.metadata["value"] ?? axis.read(m.edit) }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(scale.items) { item in
                let stopVal = item.metadata["value"] ?? 0
                let isSelected = scale.hover == nil && abs(stopVal - activeValue) < 0.005
                Button { scale.adopt(item.id, on: m) } label: {
                    ZStack(alignment: .bottomLeading) {
                        LinkedCrop(image: item.image, point: m.scalePoint ?? CGPoint(x: 0.5, y: 0.5))
                            .frame(maxWidth: .infinity)
                            .frame(height: height)
                            .background(Color.black)
                        HStack(spacing: 3) {
                            if isSelected {
                                Circle().fill(FilmIdentity.signal).frame(width: 4.5, height: 4.5)
                            }
                            Text(axis.shortNumber(stopVal))
                                .font(.system(size: 9, weight: isSelected ? .semibold : .medium, design: .monospaced).monospacedDigit())
                                .foregroundStyle(.white.opacity(isSelected ? 0.98 : 0.86))
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.04, green: 0.04, blue: 0.05).opacity(0.78), in: RoundedRectangle(cornerRadius: 3))
                        .padding(4)
                    }
                    .overlay {
                        if scale.hover == item.id || isSelected {
                            ProofOutline(preview: !isSelected)
                        } else {
                            Rectangle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside && ready { scale.hover = item.id }
                    else if scale.hover == item.id { scale.hover = nil }
                }
                .accessibilityLabel(axis.title(for: m.edit) + " " + axis.number(stopVal, units: true))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .frame(maxWidth: 780)
        .frame(height: height)
        .overlay {
            if !scale.problem.isEmpty {
                Button("Retry previews") {
                    let req = request
                    Task { await scale.refresh(m, request: req) }
                }
                    .font(.caption.monospaced())
                    .foregroundStyle(FilmIdentity.signal)
            } else if scale.items.isEmpty && m.hasImage {
                HStack(spacing: 4) {
                    ForEach(0..<5, id: \.self) { _ in
                        Rectangle()
                            .fill(Color.white.opacity(0.05))
                            .overlay(Rectangle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6))
                    }
                }
                .overlay { ProgressView().controlSize(.small) }
            }
        }
        .onChange(of: m.mode) { _, _ in scale.hover = nil }
        .onDisappear { scale.hover = nil }
    }
}

/// Etched 1px Optical Caliper Vernier + Overview Range Bar for the v3 Optical Instrument rail.
struct VisualVernierControl: View {
    @ObservedObject var m: Studio
    @ObservedObject var scale: VisualScale
    @ViewState private var scrubbing = false
    @ViewState private var scrollState = ScrollAccumulator()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private final class ScrollAccumulator {
        var remainder = 0.0
        var lastCrossedStop: Int?
    }

    var request: ScaleRequest { scale.key(m) }
    var axis: Adjustment { request.axis }
    var values: [Double] {
        let rendered = scale.items.compactMap { $0.metadata["value"] }
        return rendered.count == 5 ? rendered : request.stops
    }
    var activeValue: Double { scale.audition(m)?.metadata["value"] ?? axis.read(m.edit) }

    private func recenterIfNeeded(for value: Double) {
        let stops = values
        guard stops.count == 5 else { return }
        if value < stops[0] - 1e-8 || value > stops[4] + 1e-8 {
            scale.recenter(axis, around: value, document: m.document)
        }
    }

    private func handleScrollDelta(_ pixels: CGFloat, fine: Bool, width: CGFloat) {
        guard m.hasImage, !m.exporting else { return }
        let current = axis.read(m.edit)
        let domain = axis.domain(at: current)
        let tapeWidth = max(120, width - 60)
        let stepPx = max(48, min(92, tapeWidth / 5.2))
        let factor = fine ? 0.25 : 1.0
        let raw = current + scrollState.remainder + Double(pixels / stepPx) * axis.step * factor
        let clamped = min(domain.upperBound, max(domain.lowerBound, raw))
        let rounded = axis.round2(clamped)
        scrollState.remainder = clamped - rounded
        guard abs(rounded - current) > 1e-10 else { return }
        let stopIndex = Int((rounded / max(1e-8, axis.step)).rounded())
        let crossedZero = (current < -1e-8 && rounded >= 0) || (current > 1e-8 && rounded <= 0)
        let crossedMajor = scrollState.lastCrossedStop != nil && stopIndex != scrollState.lastCrossedStop
            && abs(rounded - Double(stopIndex) * axis.step) < 0.015
        if crossedZero || crossedMajor { FilmIdentity.detentHaptic(reduceMotion: reduceMotion) }
        scrollState.lastCrossedStop = stopIndex
        axis.set(rounded, on: m)
    }

    var body: some View {
        let current = activeValue
        let domain = axis.domain(at: current)
        let stops = values
        let windowRange = (stops.first ?? domain.lowerBound)...(stops.last ?? domain.upperBound)
        let canDec = current > domain.lowerBound + 1e-8 && !m.exporting
        let canInc = current < domain.upperBound - 1e-8 && !m.exporting
        let stepText = axis.shortNumber(axis.step, units: true).replacingOccurrences(of: "+", with: "")

        GeometryReader { geo in
            VStack(spacing: 2) {
                VernierTape(
                    value: current,
                    domain: domain,
                    step: axis.step,
                    subdivisions: 10,
                    precision: 0.01,
                    compact: true,
                    height: 40,
                    canDecrement: canDec,
                    canIncrement: canInc,
                    decrementLabel: "Decrease " + axis.title(for: m.edit),
                    incrementLabel: "Increase " + axis.title(for: m.edit),
                    decrementHelp: "Decrease \(axis.title(for: m.edit).lowercased()) by \(stepText)",
                    incrementHelp: "Increase \(axis.title(for: m.edit).lowercased()) by \(stepText)",
                    accessibilityLabel: axis.title(for: m.edit),
                    accessibilityValue: axis.number(axis.read(m.edit), units: true),
                    label: { axis.shortNumber($0) },
                    onBegin: {
                        scrubbing = true
                        scale.hover = nil
                        m.groupDrag(true)
                    },
                    onChange: { axis.set($0, on: m) },
                    onCommit: { final in
                        recenterIfNeeded(for: final)
                        scrubbing = false
                        m.groupDrag(false)
                    },
                    onStep: { dir in
                        let now = axis.read(m.edit)
                        let limit = axis.domain(at: now)
                        let target = min(limit.upperBound, max(limit.lowerBound, axis.round2(now + Double(dir) * axis.step)))
                        axis.set(target, on: m)
                    },
                    onAdjust: { dir in
                        axis.set(axis.read(m.edit) + Double(dir) * 0.01, on: m)
                    }
                )
                VernierRangeBar(
                    value: current,
                    domain: domain,
                    window: windowRange,
                    leftLabel: axis.shortNumber(domain.lowerBound, units: false),
                    rightLabel: axis.shortNumber(domain.upperBound, units: true),
                    compact: true
                )
            }
            .background(
                ScrollWheelCatcher(
                    onBegin: {
                        scrubbing = true
                        scale.hover = nil
                        scrollState.remainder = 0
                        scrollState.lastCrossedStop = Int((axis.read(m.edit) / max(1e-8, axis.step)).rounded())
                        m.groupDrag(true)
                    },
                    onDelta: { px, fine in handleScrollDelta(px, fine: fine, width: geo.size.width) },
                    onEnd: {
                        scrollState.remainder = 0
                        scrollState.lastCrossedStop = nil
                        recenterIfNeeded(for: axis.read(m.edit))
                        scrubbing = false
                        m.groupDrag(false)
                    }
                )
            )
        }
        .frame(height: 57)
        .onDisappear { scrubbing = false; m.groupDrag(false) }
    }
}
