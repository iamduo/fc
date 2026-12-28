import SwiftUI

#if os(macOS)
typealias LabHost = Studio
typealias LabImage = NSImage
#endif

struct StockAxis: Codable {
    let label, unit: String
    let lo, hi, origin, step, gap: Double
    func text(_ value: Double, delta: Bool = false, units: Bool = true) -> String {
        let x = delta ? value : origin + value
        let sign = (delta || unit == "EV") && x > 0 ? "+" : ""
        let suffix = units && !unit.isEmpty ? (unit == "%" ? unit : " " + unit) : ""
        return sign + String(format: step < 1 ? "%.2f" : "%.0f", x) + suffix
    }
    func shortText(_ value: Double, units: Bool = false) -> String {
        let x = origin + value
        let sign = unit == "EV" && x > 0 ? "+" : ""
        let raw = step < 1
            ? String(format: "%.2f", x).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
            : String(format: "%.0f", x)
        let suffix = units && !unit.isEmpty ? (unit == "%" ? unit : " " + unit) : ""
        return sign + (raw == "-0" ? "0" : raw) + suffix
    }
    func limit(_ x: Double) -> Double {
        let rounded = ((x / step).rounded() * step * 1000).rounded() / 1000
        return min(hi, max(lo, rounded))
    }
}

struct LabRequest: Equatable {
    let key: String
    var changes: [String: Double]
    var slideView: String?
}

struct LabProof {
    struct DataSet: Decodable {
        let axes: [String: StockAxis]
        let profiles: [StockProfile]
        let baseline: StockProfile
        let values: [Double]
    }
    let request: LabRequest
    let data: DataSet
    let source: LabImage
    let frames: [LabImage]
    let frozen: Object
    let selected: Int

    #if os(iOS)
    init(job: LabRequest, data: DataSet, source: LabImage, frames: [LabImage], edit: Edit) throws {
        guard let i = data.values.firstIndex(of: job.changes[job.key, default: 0]) else {
            throw Failure("Missing selected variation.")
        }
        self.request = job
        self.data = data
        self.source = source
        self.frames = frames
        selected = i
        frozen = ["edit": edit]
    }
    #else
    init(request: LabRequest, reply: Object, frames: [LabImage], source: LabImage?) throws {
        let data = try JSONDecoder().decode(DataSet.self, from: JSONSerialization.data(withJSONObject: reply))
        guard let original = source ?? (frames.count == 6 ? frames.last : nil),
              let snapshot = reply["frozen"] as? Object, data.values.count == 5, frames.count >= 5,
              let position = data.values.firstIndex(of: request.changes[request.key, default: 0]),
              data.profiles.count == 5, data.axes[request.key] != nil else { throw Problem("Incomplete stock preview.") }
        self.request = request
        self.data = data
        self.source = original
        self.frames = Array(frames.prefix(5))
        self.frozen = snapshot
        self.selected = position
    }
    #endif
}

// Draft history belongs to this workspace. Only Apply creates a photo history entry.
@MainActor final class LabSession: ObservableObject {
    static let keys = [["peak", "width"], ["shift", "contrast", "maximum"], ["dye", "spread", "strength"], ["interaction"]]
    static let sections = ["Spectral sensitivity", "Characteristic curve", "Dye contribution", "Interlayer interaction"]
    @Published var record = 1
    @Published var tab = 0
    @Published var parameter = 0
    @Published var view = 0
    @Published var wavelength = 545.0
    @Published var gray = 0.0
    @Published var yaw = 0.48
    @Published var tilt = 0.34
    @Published var expanded = true
    @Published var hover: Int?
    @Published var proof: LabProof?
    @Published var error = ""
    @Published var changes: [String: Double]
    @Published var slideView: String?
    @Published var past = [LabRequest]()
    @Published var future = [LabRequest]()
    @Published var drag: LabRequest?
    @Published var dyeStudy = ExperimentalDyeControls()
    @Published var showDyeStudy = false
    private var dyeStudyBase: [String: Double]? = nil
    let initial: [String: Double]
    init(_ changes: [String: Double]) {
        initial = changes
        self.changes = changes
    }

    func applyDyeStudy(_ next: ExperimentalDyeControls, axes: [String: StockAxis]) {
        if dyeStudyBase == nil { dyeStudyBase = changes }
        let base = dyeStudyBase ?? initial
        let limits = Dictionary(uniqueKeysWithValues: axes.map { ($0.key, ($0.value.lo, $0.value.hi, $0.value.step)) })
        let deltas = next.resolvedDeltas(limits: limits)
        var merged = base
        for (k, d) in deltas {
            let lim = limits[k] ?? (-40, 40, 1)
            let raw = (base[k] ?? 0) + d
            let snapped = ((raw / lim.2).rounded() * lim.2 * 10000).rounded() / 10000
            let clamped = max(lim.0, min(lim.1, snapped))
            if abs(clamped) < 1e-9 { merged.removeValue(forKey: k) } else { merged[k] = clamped }
        }
        recordStep(request)
        dyeStudy = next
        changes = merged
    }

    func resetDyeStudy() {
        guard let base = dyeStudyBase, !dyeStudy.isZero else {
            dyeStudy = ExperimentalDyeControls()
            return
        }
        recordStep(request)
        dyeStudy = ExperimentalDyeControls()
        changes = base
        dyeStudyBase = nil
    }
    var band: Int { Int((wavelength - 380) / 5) }
    var key: String {
        let group = Self.keys[tab]
        let suffix = group[min(parameter, group.count - 1)]
        return tab == 3 ? suffix : ["r.", "g.", "b."][record] + suffix
    }
    var request: LabRequest { LabRequest(key: key, changes: changes, slideView: slideView) }
    var modified: Bool { initial != changes || slideView != nil }
    func chooseView(_ override: String?) {
        guard override != slideView else { return }
        recordStep(request)
        hover = nil
        slideView = override
    }
    var axis: StockAxis? { proof?.data.axes[key] }
    var current: Double { changes[key, default: 0] }
    var ready: Bool { proof?.request == request && drag == nil && error.isEmpty }
    var preview: Int? { ready ? hover : nil }
    func profile(_ proof: LabProof) -> StockProfile {
        proof.data.profiles[preview ?? proof.selected]
    }
    func tune(_ fraction: Double) {
        guard let a = axis else { return }
        if drag == nil { drag = request }
        let x = drag?.changes[key] ?? 0
        set(x + fraction * (a.hi - a.lo))
    }
    func set(_ value: Double) {
        guard let axis else { return }
        let x = axis.limit(value)
        guard x != current else { return }
        if drag == nil { recordStep(request) }
        hover = nil
        changes[key] = x == 0 ? nil : x
    }
    private func recordStep(_ before: LabRequest) {
        past.append(before)
        if past.count > 100 { past.removeFirst() }
        future.removeAll()
    }
    func endDrag() {
        if let drag, drag.changes != changes { recordStep(drag) }
        drag = nil
    }
    func undo(_ redo: Bool = false) {
        guard drag == nil, let item = redo ? future.popLast() : past.popLast() else { return }
        if redo { past.append(request) } else { future.append(request) }
        let parts = item.key.components(separatedBy: ".")
        if let i = ["r", "g", "b"].firstIndex(of: parts[0]) { record = i }
        if let suffix = parts.last, let group = Self.keys.firstIndex(where: { $0.contains(suffix) }) {
            tab = group
            parameter = Self.keys[group].firstIndex(of: suffix) ?? 0
        }
        changes = item.changes
        slideView = item.slideView
        hover = nil
    }
    func refresh(_ m: LabHost, _ job: LabRequest) async {
        hover = nil
        error = ""
        guard request == job, proof?.request != job else { return }
        do {
            if proof != nil { try await Task.sleep(for: .milliseconds(145)) }
            try Task.checkCancellation()
            guard job == request else { return }
            let previous = proof?.request.slideView == job.slideView ? proof : nil
            #if os(iOS)
            let next = try await m.stockLabFrames(job, previous: previous)
            guard !Task.isCancelled, request == job, m.inStockLab else { return }
            proof = next
            #else
            let (reply, frames) = try await m.stockLabFrames(axis: job.key, changes: job.changes,
                                                            slideView: job.slideView, includeSource: previous == nil)
            guard !Task.isCancelled, request == job, m.inStockLab else { return }
            proof = try LabProof(request: job, reply: reply, frames: frames, source: previous?.source)
            #endif
        } catch {
            if !Task.isCancelled && request == job { self.error = error.localizedDescription }
        }
    }

    var hint: String {
        switch Self.keys[tab][min(parameter, Self.keys[tab].count - 1)] {
        case "peak": return "Shift which wavelengths the \(recordNames[record].lowercased()) record responds to most."
        case "width": return "Widen the band to include more neighboring colors."
        case "shift": return "Shift the exposure response of this record in stops."
        case "contrast": return "Change the slope of the curve around middle gray."
        case "maximum": return "Change the densest parts of this record most."
        case "dye": return "Move the absorption peak of the \(dyeNames[record].lowercased()) dye."
        case "spread": return "Adjust the range of wavelengths this dye absorbs."
        case "strength": return "Scale this dye’s contribution to the total optical density."
        default: return "The selected record starts one stop higher. The model adjusts all three before development."
        }
    }
}

struct StockLab: View {
    @ObservedObject var m: LabHost
    let titleInset: CGFloat
    @StateObject var lab: LabSession
    @ViewState private var split = 0.5
    @ViewState private var space = false
    @ViewState private var showName = false
    @ViewState private var name = ""
    @ViewState private var saveProblem = ""
    @ViewState private var info = false
    @ViewState private var retry = 0
    @ViewState private var scrollState = LabScrollState()
    @FocusState private var focused: Bool

    private final class LabScrollState {
        var remainder = 0.0
    }

    init(m: LabHost, titleInset: CGFloat, session: LabSession? = nil) {
        self.m = m
        self.titleInset = titleInset
        _lab = StateObject(wrappedValue: session ?? LabSession(m.edit.virtual?.changes ?? [:]))
    }

    private func apply(_ save: Bool) {
        guard lab.ready, let proof = lab.proof else { return }
        if !save, lab.changes == lab.initial, let view = lab.slideView {
            m.applySlideView(view)
            return
        }
        do {
            let label = save ? name : (m.edit.stockName.hasSuffix(" · Draft") ? m.edit.stockName : String(m.edit.stockName.prefix(34)) + " · Draft")
            try m.applyVariation(proof.frozen, name: label, save: save)
        } catch { saveProblem = error.localizedDescription }
    }

    private func viewTabs(compact: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                Button { lab.view = i; focused = true } label: {
                    Text(["Layers", "Photo", "Data sheet", "Compare"][i])
                        .fontWeight(lab.view == i ? .semibold : .regular)
                        .padding(.horizontal, compact ? 7 : 12)
                        .filmKey(lab.view == i)
                        .frame(height: 44).contentShape(Rectangle())
                }.accessibilityAddTraits(lab.view == i ? .isSelected : [])
            }
        }
    }

    private func header(narrow: Bool) -> some View {
        #if os(iOS)
        let iconSide: CGFloat = 44
        #else
        let iconSide: CGFloat = 28
        #endif
        return VStack(spacing: 0) {
            HStack(spacing: narrow ? 8 : 14) {
                Button { m.inStockLab = false } label: {
                    Label("Cancel", systemImage: "chevron.left")
                        .frame(minHeight: iconSide).contentShape(Rectangle())
                }.keyboardShortcut(.cancelAction)
                if !narrow {
                    MatrixText("Stock Lab", height: 14)
                }
                Spacer(minLength: 4)
                if !narrow {
                    viewTabs(compact: false)
                    Spacer(minLength: 4)
                }
                Button { lab.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .frame(width: iconSide, height: iconSide).contentShape(Rectangle())
                }
                .disabled(lab.past.isEmpty).opacity(lab.past.isEmpty ? 0.35 : 1)
                .keyboardShortcut("z").help("Undo stock adjustment").accessibilityLabel("Undo")
                Button { lab.undo(true) } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .frame(width: iconSide, height: iconSide).contentShape(Rectangle())
                }
                .disabled(lab.future.isEmpty).opacity(lab.future.isEmpty ? 0.35 : 1)
                .keyboardShortcut("z", modifiers: [.shift, .command]).help("Redo stock adjustment").accessibilityLabel("Redo")
                Hairline(vertical: true).frame(height: 20)
                Button {
                    name = "Study \(m.myStocks.count + 1)"
                    saveProblem = ""
                    showName = true
                } label: {
                    Text(narrow ? "Save…" : "Save as new stock…")
                        .frame(minHeight: iconSide).contentShape(Rectangle())
                }.disabled(!lab.ready).opacity(lab.ready ? 1 : 0.45)
                Button { apply(false) } label: {
                    Text("Apply").fontWeight(.semibold).foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(accent, in: Capsule())
                }
                .opacity(lab.ready && lab.modified ? 1 : 0.45)
                .disabled(!lab.ready || !lab.modified)
            }
            .padding(.leading, narrow ? 14 : titleInset).padding(.trailing, narrow ? 14 : 24)
            .frame(height: 54)
            if narrow {
                viewTabs(compact: true).frame(maxWidth: .infinity).padding(.horizontal, 12)
            }
        }
        .font(.system(size: 14)).buttonStyle(.plain)
    }

    private var saveSheet: some View {
        let canSave = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                StockRule(diverged: false).frame(height: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Save as new stock").font(.title3.weight(.semibold))
                    Text("Add a virtual copy to My Stocks on this device and apply it to the open photograph.")
                        .font(.subheadline).foregroundStyle(silver).fixedSize(horizontal: false, vertical: true)
                }
            }
            TextField("Stock name", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 40)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hairline, lineWidth: 0.75))
                .onSubmit { if canSave { apply(true) } }
            if !saveProblem.isEmpty { Text(saveProblem).font(.caption).foregroundStyle(accent) }
            HStack(spacing: 10) {
                Spacer()
                Button { showName = false } label: {
                    Text("Cancel").foregroundStyle(silver)
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                }.keyboardShortcut(.cancelAction)
                Button { apply(true) } label: {
                    Text("Save and apply").fontWeight(.semibold)
                        .foregroundStyle(canSave ? .black : silver.opacity(0.55))
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(canSave ? accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }.disabled(!canSave).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 400)
        .background(FilmIdentity.panel)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(accent)
        .preferredColorScheme(.dark)
    }

    private func explanation(_ p: LabProof) -> some View {
        let profile = lab.profile(p)
        return VStack(alignment: .leading, spacing: 11) {
            Text("Inside \(m.edit.stockName)").font(.headline)
            Text(m.edit.material == "original" ? "Original 01 is an authored Film Computer profile." :
                    "The parent uses adapted Spektrafilm 0.3.3 data. Sensitivity is relative to each record’s peak. Density includes the fitted dye and base spectra.")
            Text("The schematic groups the film into three color records. Spacing, coating count and tints are illustrative. Interlayer interaction is modeled. Physical accuracy is unverified.")
            Hairline()
            Text("Density at \(Int(lab.wavelength)) nm · \(lab.gray, specifier: "%+.1f") EV gray").font(.headline)
            ForEach(0..<3, id: \.self) { i in
                HStack {
                    Circle().fill(dyeColors[i]).frame(width: 7, height: 7)
                    Text(dyeNames[i])
                    Spacer()
                    Text(profile.readout(2, i, lab.band, lab.gray)).monospaced()
                }
            }
            HStack {
                Text("Film base")
                Spacer()
                Text("\(profile.base[lab.band], specifier: "%+.3f") D").monospaced()
            }
            Text("Negative terms reduce the total density. Only the combined film and base have a transmission reading.")
            Hairline()
            Text("Wavelength and gray exposure inspect the profile. Only stock adjustments change the photo. Lab Tech holds the parent’s recommendation during comparison.")
        }.padding(19).frame(width: 355).fixedSize(horizontal: false, vertical: true)
            .background(FilmIdentity.panel).foregroundStyle(.white).preferredColorScheme(.dark)
    }

    private func inspector(_ p: LabProof, compact: Bool = false) -> some View {
        let profile = lab.profile(p)
        let r = lab.record
        let gap = 1 + profile.adjustment(true) - profile.adjustment(false)
        #if os(iOS)
        let rowHeight: CGFloat = 44
        #else
        let rowHeight: CGFloat = 42
        #endif
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "square.3.layers.3d").font(.system(size: compact ? 26 : 33)).foregroundStyle(dyeColors[r])
                VStack(alignment: .leading, spacing: 4) {
                    Text(lab.tab == 3 ? "Interlayer interaction" : recordNames[r] + "-sensitive record")
                        .font(.system(size: compact ? 17 : 19, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    if lab.tab == 3 { Text("Modeled · All three records").foregroundStyle(silver) }
                    else {
                        HStack(spacing: 7) {
                            Circle().fill(recordColors[r]).frame(width: 8, height: 8)
                            Text(recordNames[r] + " light")
                            Image(systemName: "arrow.right")
                            Circle().fill(dyeColors[r]).frame(width: 8, height: 8)
                            Text(dyeNames[r] + " dye")
                        }.foregroundStyle(silver).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer()
                Button { info.toggle() } label: {
                    Image(systemName: "info.circle").font(.title3)
                        #if os(iOS)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain).popover(isPresented: $info) { explanation(p) }
            }
            HStack {
                Text(["Relative sensitivity (%)", "Dye amount (profile units)", "Density contribution (D)", "Exposure gap"][lab.tab])
                Spacer()
                if lab.tab == 1 { Text("Gray \(lab.gray, specifier: "%+.1f") EV") }
                else if lab.tab == 3 { Text("1.00 → \(gap, specifier: "%.2f") EV") }
                else { Text("\(Int(lab.wavelength)) nm") }
            }.foregroundStyle(silver).padding(.top, compact ? 12 : 21).padding(.bottom, 6).monospacedDigit()
            StockPlot(profile: profile, baseline: p.data.baseline, index: r, tab: lab.tab, band: lab.band, ev: lab.gray)
                .frame(minHeight: compact ? 130 : 160)
                .contentShape(Rectangle()).gesture(tuneGesture)
                .help("Drag horizontally to edit the selected parameter. Double-click to restore its starting value.")
                .onTapGesture(count: 2) { lab.set(lab.initial[lab.key, default: 0]) }
                .padding(.bottom, 10)
            ForEach(0..<4, id: \.self) { i in
                Hairline()
                Button {
                    lab.parameter = 0
                    lab.tab = i
                    focused = true
                } label: {
                    HStack(spacing: 10) {
                        Capsule().fill(lab.tab == i ? accent : .clear).frame(width: 3, height: 17)
                        Text("0\(i + 1)").font(.caption.monospaced()).foregroundStyle(silver)
                        Text(LabSession.sections[i]).fontWeight(lab.tab == i ? .semibold : .regular)
                        if i == 3 { Text("Modeled").font(.caption).foregroundStyle(silver) }
                        Spacer(minLength: 3)
                        Text(profile.readout(i, r, lab.band, lab.gray)).monospaced().foregroundStyle(lab.tab == i ? accent : .white)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(silver)
                    }.frame(height: rowHeight).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Hairline()
            DisclosureGroup(isExpanded: $lab.showDyeStudy) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Experimental · Changes simulated film dye material on a virtual copy.")
                        .font(.caption).foregroundStyle(silver)
                    dyeStudySlider("Dye saturation", value: Binding(
                        get: { lab.dyeStudy.dyeSaturation },
                        set: { var n = lab.dyeStudy; n.dyeSaturation = $0; lab.applyDyeStudy(n, axes: p.data.axes) }
                    ))
                    dyeStudySlider("Purity", value: Binding(
                        get: { lab.dyeStudy.purity },
                        set: { var n = lab.dyeStudy; n.purity = $0; lab.applyDyeStudy(n, axes: p.data.axes) }
                    ))
                    dyeStudySlider("Overlap", value: Binding(
                        get: { lab.dyeStudy.overlap },
                        set: { var n = lab.dyeStudy; n.overlap = $0; lab.applyDyeStudy(n, axes: p.data.axes) }
                    ))
                    let deltas = lab.dyeStudy.resolvedDeltas(limits: Dictionary(
                        uniqueKeysWithValues: p.data.axes.map { ($0.key, ($0.value.lo, $0.value.hi, $0.value.step)) }
                    ))
                    if !deltas.isEmpty {
                        Text("Resolved layer deltas: " + deltas.keys.sorted().prefix(4).map {
                            "\($0) \(String(format: "%+.2g", deltas[$0]!))"
                        }.joined(separator: ", ") + (deltas.count > 4 ? " (+\(deltas.count - 4))" : ""))
                            .font(.caption2).monospacedDigit().foregroundStyle(silver)
                    }
                    if !lab.dyeStudy.isZero {
                        Button("Reset dye study") { lab.resetDyeStudy() }
                            .font(.caption).foregroundStyle(accent).buttonStyle(.plain)
                    }
                }.padding(.top, 6)
            } label: {
                HStack {
                    Text("Dye study").font(.subheadline.weight(.medium))
                    Text("Experimental").font(.caption2).foregroundStyle(accent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                }
            }.padding(.top, 6)
        }.padding(.horizontal, compact ? 16 : 21).padding(.vertical, compact ? 12 : 17)
    }

    private func dyeStudySlider(_ title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).frame(width: 90, alignment: .leading)
            Slider(value: value, in: -100...100, step: 5)
            Text(String(format: "%+.0f", value.wrappedValue))
                .font(.caption).monospacedDigit().foregroundStyle(value.wrappedValue == 0 ? silver : accent)
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var tuneGesture: some Gesture {
        DragGesture(minimumDistance: 2).onChanged { v in
            lab.tune(v.translation.width / 260)
        }.onEnded { _ in lab.endDrag() }
    }

    private func probe(_ p: LabProof) -> some View {
        let transmission = lab.profile(p).transmission(lab.band, lab.gray)
        #if os(iOS)
        let trackHeight: CGFloat = 34
        let stepSize: CGFloat = 44
        #else
        let trackHeight: CGFloat = 24
        let stepSize: CGFloat = 28
        #endif
        return VStack(spacing: 9) {
            HStack(spacing: 14) {
                Text("Film + base")
                GeometryReader { g in
                    Capsule().fill(hairline)
                    Capsule().fill(Color(red: 1, green: 0.8, blue: 0.56))
                        .frame(width: max(0, min(1, transmission / 100)) * g.size.width)
                }.frame(height: 3)
                Text(transmission < 0.005 ? "<0.005% transmitted" : String(format: "%.2f%% transmitted", transmission)).monospacedDigit()
            }.foregroundStyle(silver)
            Hairline()
            HStack(spacing: 15) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Wavelength")
                        Spacer()
                        Text("\(Int(lab.wavelength)) nm · \(waveName(lab.wavelength))").monospacedDigit()
                    }
                    CalibratedScale(
                        value: lab.wavelength,
                        range: 380...780,
                        defaultValue: 545,
                        step: 5,
                        majorCount: 4,
                        minorPerMajor: 5,
                        gradient: wavelengthGradient,
                        height: trackHeight,
                        onPreview: { lab.wavelength = $0 },
                        onCommit: {}
                    )
                    .accessibilityLabel("Wavelength in nanometers")
                    HStack {
                        Text("380"); Spacer(); Text("480"); Spacer(); Text("580"); Spacer(); Text("680"); Spacer(); Text("780")
                    }.font(.caption.monospaced()).foregroundStyle(silver)
                }
                Hairline(vertical: true).frame(height: 43)
                VStack(spacing: 4) {
                    Text("Gray exposure")
                    HStack(spacing: 4) {
                        Button { lab.gray -= 0.5 } label: {
                            Image(systemName: "minus").frame(width: stepSize, height: stepSize).contentShape(Rectangle())
                        }.disabled(lab.gray <= -6).opacity(lab.gray <= -6 ? 0.35 : 1)
                        Text("\(lab.gray, specifier: "%+.1f") EV").monospacedDigit().frame(minWidth: 64)
                        Button { lab.gray += 0.5 } label: {
                            Image(systemName: "plus").frame(width: stepSize, height: stepSize).contentShape(Rectangle())
                        }.disabled(lab.gray >= 6).opacity(lab.gray >= 6 ? 0.35 : 1)
                    }.buttonStyle(.plain).tint(.white)
                }
            }
        }.padding(.horizontal, 20).padding(.bottom, 12).font(.callout)
    }

    private func photo(_ p: LabProof, _ layout: DeckLayout, compare: Bool) -> some View {
        let image = p.frames[lab.preview ?? p.selected]
        return GeometryReader { g in
            let factor = min(g.size.width / image.size.width, g.size.height / image.size.height)
            let w = image.size.width * factor, h = image.size.height * factor
            ZStack {
                Image(nsImage: image).resizable()
                if compare {
                    Image(nsImage: p.source).resizable().mask(alignment: .leading) {
                        Rectangle().frame(width: w * split)
                    }
                    HStack {
                        Text("Source")
                        Spacer()
                        Text(lab.preview == nil ? "Draft" : "Preview")
                    }.font(.callout.bold()).shadow(radius: 3).padding(14).frame(maxHeight: .infinity, alignment: .top)
                    Rectangle().fill(.white).frame(width: 1.5).position(x: split * w, y: h / 2)
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 42, height: 42)
                        .background(.black.opacity(0.76), in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 1.25))
                        .position(x: split * w, y: h / 2)
                } else if let point = m.scalePoint {
                    LinkedTarget(point: point, image: image.size, aspect: layout.aspect)
                }
            }.frame(width: w, height: h).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if compare { split = max(0, min(1, value.location.x / w)) }
                    else { m.placeScale(CGPoint(x: value.location.x / w, y: value.location.y / h)) }
                })
                .accessibilityElement(children: compare ? .ignore : .contain)
                .accessibilityLabel(compare ? "Comparison divider" : m.name)
                .accessibilityValue(compare ? "\(Int(split * 100)) percent" : "")
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }.padding(17)
    }

    private func sheet(_ p: LabProof) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text(m.edit.stockName + " · Model data").font(.title3.bold())
                Spacer()
                ForEach([2, 1, 0], id: \.self) { i in
                    Button { lab.record = i } label: {
                        HStack(spacing: 6) {
                            Circle().fill(dyeColors[i]).frame(width: 8, height: 8)
                            Text(recordNames[i] + " / " + dyeNames[i])
                                .foregroundStyle(lab.record == i ? .white : silver)
                        }
                        #if os(iOS)
                        .frame(minHeight: 40)
                        #else
                        .frame(minHeight: 28)
                        #endif
                        .overlay(alignment: .bottom) {
                            if lab.record == i { Rectangle().fill(accent).frame(height: 2) }
                        }
                    }.buttonStyle(.plain)
                }
            }
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 24) {
                    ForEach(0..<2, id: \.self) { col in
                        let i = row * 2 + col
                        let t = i == 3 ? 4 : i
                        VStack(alignment: .leading, spacing: 6) {
                            Hairline()
                            Text(["Relative sensitivity (%) · nm", "Dye amount (profile units) · EV", "Density contribution (D) · nm", "Film + base transmission (%) · nm"][i]).fontWeight(.medium)
                            GeometryReader { box in
                                StockPlot(profile: lab.profile(p), baseline: p.data.baseline, index: lab.record, tab: t, band: lab.band, ev: lab.gray)
                                    .contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                                        let u = min(1, max(0, (event.location.x - 43) / max(1, box.size.width - 60)))
                                        if t == 1 { lab.gray = (24 * u).rounded() / 2 - 6 }
                                        else { lab.wavelength = 380 + 5 * (80 * u).rounded() }
                                        if t < 3 && lab.tab != t { lab.parameter = 0; lab.tab = t }
                                    })
                            }
                        }
                    }
                }
            }
            HStack {
                Text("\(Int(lab.wavelength)) nm  ·  \(lab.gray, specifier: "%+.1f") EV gray  ·  Modeled interaction \(lab.profile(p).interaction, specifier: "%.2f")")
                Spacer()
                Text("Dashed curves show the source where changed")
            }.foregroundStyle(silver)
        }.padding(22)
    }

    private func strip(_ p: LabProof, axis: StockAxis, layout: DeckLayout) -> some View {
        let group = LabSession.keys[lab.tab]
        let vals = p.data.values
        let shown = lab.preview.map { vals[$0] } ?? lab.current
        let gap = max(axis.step, axis.gap)
        let domain = axis.lo...axis.hi
        let windowRange = (vals.first ?? axis.lo)...(vals.last ?? axis.hi)

        return VStack(spacing: 4) {
            HStack(spacing: 5) {
                ForEach(group.indices, id: \.self) { j in
                    let key = lab.tab == 3 ? group[j] : ["r.", "g.", "b."][lab.record] + group[j]
                    if j > 0 { Spacer(minLength: 2) }
                    if let a = p.data.axes[key] {
                        Button {
                            lab.parameter = j
                            focused = true
                        } label: {
                            HStack(spacing: 5) {
                                Text(a.label)
                                Text(a.text(key == lab.key ? shown : lab.changes[key, default: 0]))
                                    .foregroundStyle(key == lab.key ? accent : silver).monospacedDigit()
                            }
                            .lineLimit(1).minimumScaleFactor(0.75)
                            #if os(iOS)
                            .frame(minHeight: 36).contentShape(Rectangle())
                            #endif
                        }.buttonStyle(.plain).fontWeight(key == lab.key ? .semibold : .regular)
                    }
                }
                if lab.tab == 3 { Spacer(); Text("All records").foregroundStyle(silver) }
            }.font(.system(size: layout.font))
            choices(p, axis: axis, layout: layout)
            VernierTape(
                value: shown,
                domain: domain,
                step: gap,
                subdivisions: 10,
                precision: axis.step,
                compact: layout.width < 680,
                height: 38,
                canDecrement: shown > axis.lo + 1e-8,
                canIncrement: shown < axis.hi - 1e-8,
                decrementLabel: "Decrease " + axis.label,
                incrementLabel: "Increase " + axis.label,
                accessibilityLabel: axis.label,
                accessibilityValue: axis.text(shown),
                label: { axis.shortText($0) },
                onBegin: {
                    if lab.drag == nil { lab.drag = lab.request }
                },
                onChange: { next in
                    guard p.request.key == lab.key else { return }
                    lab.set(next)
                },
                onCommit: { _ in
                    lab.endDrag()
                },
                onStep: { dir in
                    lab.set(lab.current + Double(dir) * gap)
                },
                onAdjust: { dir in
                    lab.set(lab.current + Double(dir) * axis.step)
                }
            )
            VernierRangeBar(
                value: shown,
                domain: domain,
                window: windowRange,
                leftLabel: axis.shortText(axis.lo, units: false),
                rightLabel: axis.shortText(axis.hi, units: true),
                compact: layout.width < 680
            )
        }
        #if os(macOS)
        .background(
            ScrollWheelCatcher(
                onBegin: {
                    scrollState.remainder = 0
                    if lab.drag == nil { lab.drag = lab.request }
                },
                onDelta: { px, fine in
                    let tapeW = max(120, layout.middle - 60)
                    let stepPx = max(48, min(92, tapeW / 5.2))
                    let delta = Double(px / stepPx) * gap * (fine ? 0.25 : 1.0)
                    let raw = lab.current + scrollState.remainder + delta
                    let limited = axis.limit(raw)
                    scrollState.remainder = min(axis.hi, max(axis.lo, raw)) - limited
                    lab.set(limited)
                },
                onEnd: {
                    scrollState.remainder = 0
                    lab.endDrag()
                }
            )
        )
        #endif
    }

    private func choices(_ p: LabProof, axis: StockAxis, layout: DeckLayout) -> some View {
        let base = HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                tile(i, p, axis, layout)
            }
        }
        #if os(iOS)
        return base
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8).onChanged { v in
                guard lab.ready else { return }
                if v.location.y >= -8 && v.location.y <= layout.strip + 8 && v.location.x >= 0 && v.location.x <= layout.middle {
                    lab.hover = min(4, max(0, Int(v.location.x * 5 / max(1, layout.middle))))
                } else {
                    lab.hover = nil
                }
            }.onEnded { _ in
                if let idx = lab.hover, p.data.values.indices.contains(idx) {
                    lab.set(p.data.values[idx])
                }
                lab.hover = nil
            })
        #else
        return base
        #endif
    }

    private func tile(_ i: Int, _ p: LabProof, _ axis: StockAxis, _ layout: DeckLayout) -> some View {
        let value = p.data.values[i]
        let selected = (lab.preview ?? p.selected) == i
        let point = m.scalePoint ?? CGPoint(x: 0.5, y: 0.5)
        let crop = LinkedCrop(image: p.frames[i], point: point)
            .frame(width: (layout.middle - 8) / 5, height: layout.strip)
        return Button { lab.set(value) } label: {
            crop.overlay { if selected { ProofOutline() } }.contentShape(Rectangle())
        }.accessibilityIdentifier("lab-choice-\(i)").accessibilityLabel(Text(axis.text(value))).buttonStyle(.plain).disabled(!lab.ready)
            .accessibilityAddTraits(p.selected == i ? .isSelected : [])
            .onHover { over in
                if over && lab.ready { lab.hover = i }
                else if lab.hover == i { lab.hover = nil }
            }
    }

    private func deck(_ layout: DeckLayout, proof p: LabProof, axis: StockAxis) -> some View {
        let x = lab.preview.map { p.data.values[$0] } ?? lab.current
        let start = lab.initial[lab.key, default: 0]
        let isStacked = layout.width < 920

        let stockColumn = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                StockDial(name: m.edit.stockName, diameter: isStacked ? 38 : min(56, layout.stock * 0.24))
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.edit.stockName).font(.system(size: isStacked ? 16 : layout.font * 1.3, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text("Virtual draft").font(.caption.monospaced()).foregroundStyle(.black.opacity(0.7))
                }
            }
            .foregroundStyle(.black).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(FilmIdentity.paper, in: RoundedRectangle(cornerRadius: 18))
            if !isStacked {
                #if os(iOS)
                Button { lab.view = lab.view == 1 ? 0 : 1 } label: {
                    Label(lab.view == 1 ? "Layers" : "Photo", systemImage: "photo")
                        .frame(minHeight: 38).contentShape(Rectangle())
                }.font(.callout).foregroundStyle(silver)
                    .frame(maxWidth: .infinity, minHeight: 44)
                #else
                Label("Hold Space for photo", systemImage: "photo").font(.callout).foregroundStyle(silver)
                    .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 40)
                #endif
            }
        }

        let labColumn = VStack(alignment: .leading, spacing: isStacked ? 4 : 8) {
            if !isStacked {
                HStack {
                    MatrixText("Lab Tech", height: 13)
                    Spacer()
                    Text(m.edit.assist ? "Held" : "Off").font(.callout).foregroundStyle(silver)
                }
                Text(lab.hint).foregroundStyle(silver).font(.system(size: min(14, layout.font))).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                ForEach(0..<3, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 4) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(["Source", "Change", "Draft"][i]).font(.caption).foregroundStyle(silver)
                        Text(axis.text([start, x - start, x][i], delta: i == 1, units: false))
                            .monospaced().foregroundStyle(i == 2 ? accent : .white)
                    }
                }
            }.font(.system(size: isStacked ? 12.5 : min(14, layout.font)))
        }

        return Group {
            if isStacked {
                VStack(spacing: 6) {
                    strip(p, axis: axis, layout: layout).frame(width: layout.middle)
                    Hairline()
                    HStack(spacing: 12) {
                        stockColumn.frame(maxWidth: .infinity, alignment: .leading)
                        Hairline(vertical: true).frame(height: 44)
                        labColumn.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 54)
                }
                .padding(.horizontal, layout.gap).padding(.vertical, 6)
            } else {
                let inset = (layout.width - layout.stock - layout.middle - layout.lab - 16) / 4
                HStack(spacing: 8) {
                    stockColumn.frame(width: layout.stock, alignment: .leading)
                        .background(FilmIdentity.panel, in: RoundedRectangle(cornerRadius: 18))
                    strip(p, axis: axis, layout: layout)
                        .frame(width: layout.middle, height: layout.deck)
                        .padding(.horizontal, inset)
                        .background(FilmIdentity.panel, in: RoundedRectangle(cornerRadius: 18))
                    labColumn.padding(.horizontal, 12).frame(width: layout.lab, height: layout.deck)
                        .background(FilmIdentity.panel, in: RoundedRectangle(cornerRadius: 18))
                }
                .frame(width: layout.width, height: layout.deck).padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private func workspace(_ p: LabProof, _ layout: DeckLayout) -> some View {
        let isStacked = layout.width < 920
        if space || lab.view == 3 || (lab.view == 2 && lab.preview != nil) {
            photo(p, layout, compare: lab.view == 3 && !space)
        } else if lab.view == 2 {
            sheet(p)
        } else if isStacked {
            VStack(spacing: 0) {
                if lab.view == 0 && lab.preview == nil {
                    VStack(spacing: 0) {
                        FilmStack(index: $lab.record, wavelength: lab.wavelength, negative: m.edit.material == "negative",
                                  yaw: $lab.yaw, tilt: $lab.tilt, expanded: $lab.expanded,
                                  tune: lab.tune, finish: lab.endDrag)
                        probe(p)
                    }
                    .frame(maxHeight: .infinity)
                    .background(RadialGradient(colors: [Color(white: 0.13), Color(white: 0.05)],
                                               center: .center, startRadius: 30, endRadius: 420))
                } else {
                    photo(p, layout, compare: false)
                }
                Hairline()
                ScrollView {
                    inspector(p, compact: true)
                }
                .frame(maxHeight: max(220, layout.height * 0.36))
            }
        } else {
            HStack(spacing: 0) {
                if lab.view == 0 && lab.preview == nil {
                    VStack(spacing: 0) {
                        FilmStack(index: $lab.record, wavelength: lab.wavelength, negative: m.edit.material == "negative",
                                  yaw: $lab.yaw, tilt: $lab.tilt, expanded: $lab.expanded,
                                  tune: lab.tune, finish: lab.endDrag)
                        probe(p)
                    }.background(RadialGradient(colors: [Color(white: 0.13), Color(white: 0.05)],
                                                center: .center, startRadius: 30, endRadius: 480))
                } else {
                    photo(p, layout, compare: false)
                }
                Hairline(vertical: true)
                // The optional dye controls can be taller than a compact window.
                ViewThatFits(in: .vertical) {
                    inspector(p)
                    ScrollView { inspector(p, compact: true) }
                }
                .frame(width: min(490, max(376, layout.width * 0.36)))
            }
        }
    }

    private var isSlide: Bool {
        #if os(iOS)
        m.edit.parentStock.slide
        #else
        m.edit.material == "reversal"
        #endif
    }

    private var slideSelection: Binding<String> {
        Binding(get: { lab.slideView ?? m.edit.effectiveSlideView },
                set: { lab.chooseView($0 == m.edit.effectiveSlideView ? nil : $0) })
    }

    var body: some View {
        let request = lab.request
        let content = AnyView(
            GeometryReader { box in
                let layout = DeckLayout(width: box.size.width, height: box.size.height)
                let narrow = box.size.width < 920
                VStack(spacing: 0) {
                    AnyView(header(narrow: narrow))
                    Hairline()
                    if let p = lab.proof, let axis = lab.axis {
                        AnyView(workspace(p, layout)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        AnyView(
                            HStack {
                                Text(m.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if isSlide {
                                    Text("Slide view")
                                    SlideViewPicker(selection: slideSelection).frame(width: 184)
                                }
                                if !saveProblem.isEmpty && !showName {
                                    Text(saveProblem).foregroundStyle(accent)
                                    Button("Dismiss") { saveProblem = "" }
                                } else if !lab.error.isEmpty {
                                    Text(lab.error).foregroundStyle(accent)
                                    Button("Retry") { retry += 1 }
                                } else if !lab.ready {
                                    Text("Updating preview…")
                                } else {
                                    Text(isSlide ? "Working preview" : "Working preview · " + m.edit.stockLabCaption)
                                }
                            }.font(.caption).foregroundStyle(silver).padding(.horizontal, narrow ? 14 : 22).frame(height: isSlide ? 44 : 22)
                        )
                        Hairline()
                        AnyView(deck(layout, proof: p, axis: axis))
                    } else {
                        Spacer()
                        if lab.error.isEmpty {
                            ProgressView("Preparing Stock Lab…")
                        } else {
                            Text(lab.error).padding()
                            Button("Retry") { retry += 1 }
                        }
                        Spacer()
                    }
                }
            }
        )
        let styled = AnyView(
            content
            #if os(macOS)
            .frame(minWidth: 1000, minHeight: 680)
            #endif
            .background(graphite).foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
            .ignoresSafeArea()
            .focusable().focusEffectDisabled().focused($focused)
        )
        return styled
        .onAppear { focused = true }
        .onKeyPress(.space, phases: [.down, .up]) { event in
            space = event.phase == .down
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { event in
            guard let axis = lab.axis else { return .ignored }
            lab.set(lab.current + (event.key == .rightArrow ? axis.step : -axis.step))
            return .handled
        }
        .onChange(of: focused) { _, value in if !value { space = false } }
        .task(id: request) { await lab.refresh(m, request) }
        .onChange(of: retry) { _, _ in Task { await lab.refresh(m, lab.request) } }
        .sheet(isPresented: $showName, onDismiss: { saveProblem = "" }) { AnyView(saveSheet) }
    }
}
