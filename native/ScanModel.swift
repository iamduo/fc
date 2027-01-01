import Foundation
import SwiftUI

/// Digital finish parameters shared identically between Mac and iPad.
/// All defaults correspond to exact identity (zero change, legacy rendering path).
struct ScanFinish: Codable, Equatable, Hashable {
    // Tone
    var exposure: Double = 0.0
    var midtones: Double = 0.0
    var contrast: Double = 0.0
    var shadows: Double = 0.0
    var highlights: Double = 0.0
    var black_clip: Double = 0.0
    var white_clip: Double = 100.0
    var blacks: Double = 0.0
    var whites: Double = 100.0
    var shadow_rolloff: Double = 0.0
    var highlight_rolloff: Double = 0.0
    // Color
    var warmth: Double = 0.0
    var tint: Double = 0.0
    var saturation: Double = 100.0
    var shadows_warmth: Double = 0.0
    var shadows_tint: Double = 0.0
    var midtones_warmth: Double = 0.0
    var midtones_tint: Double = 0.0
    var highlights_warmth: Double = 0.0
    var highlights_tint: Double = 0.0
    var shadow_end: Double = 0.30
    var highlight_start: Double = 0.70
    var feather: Double = 0.15
    // Detail
    var sharpen_amount: Double = 0.0
    var sharpen_radius: Double = 1.2
    var sharpen_threshold: Double = 0.02
    var grain_smooth: Double = 0.0
    var chroma_smooth: Double = 0.0

    static let identity = ScanFinish()
    static let schemaV2 = "filmcomputer.photo.2"
    static let scanVersion = 1

    var hasToneCurve: Bool {
        midtones != 0 || contrast != 0 || shadows != 0 || highlights != 0
        || black_clip != 0 || white_clip != 100 || blacks != 0 || whites != 100
        || shadow_rolloff != 0 || highlight_rolloff != 0
    }

    var hasTonalColor: Bool {
        shadows_warmth != 0 || shadows_tint != 0
        || midtones_warmth != 0 || midtones_tint != 0
        || highlights_warmth != 0 || highlights_tint != 0
    }

    var hasDetail: Bool {
        sharpen_amount > 0 || grain_smooth > 0 || chroma_smooth > 0
    }

    var isIdentity: Bool {
        exposure == 0 && !hasToneCurve
        && warmth == 0 && tint == 0 && saturation == 100
        && !hasTonalColor && !hasDetail
    }

    var hasToneChanges: Bool { exposure != 0 || hasToneCurve }
    var hasColorChanges: Bool { warmth != 0 || tint != 0 || saturation != 100 || hasTonalColor }
    var hasDetailChanges: Bool { hasDetail }

    mutating func resetTone() {
        exposure = 0; midtones = 0; contrast = 0; shadows = 0; highlights = 0
        black_clip = 0; white_clip = 100; blacks = 0; whites = 100
        shadow_rolloff = 0; highlight_rolloff = 0
    }

    mutating func resetColor() {
        warmth = 0; tint = 0; saturation = 100
        shadows_warmth = 0; shadows_tint = 0
        midtones_warmth = 0; midtones_tint = 0
        highlights_warmth = 0; highlights_tint = 0
        shadow_end = 0.30; highlight_start = 0.70; feather = 0.15
    }

    mutating func resetDetail() {
        sharpen_amount = 0; sharpen_radius = 1.2; sharpen_threshold = 0.02
        grain_smooth = 0; chroma_smooth = 0
    }

    func value(for control: ScanControl) -> Double {
        switch control {
        case .exposure: return exposure
        case .midtones: return midtones
        case .contrast: return contrast
        case .shadows: return shadows
        case .highlights: return highlights
        case .blackClip: return black_clip
        case .whiteClip: return white_clip
        case .blacks: return blacks
        case .whites: return whites
        case .shadowRolloff: return shadow_rolloff
        case .highlightRolloff: return highlight_rolloff
        case .warmth: return warmth
        case .tint: return tint
        case .saturation: return saturation
        case .shadowsWarmth: return shadows_warmth
        case .shadowsTint: return shadows_tint
        case .midtonesWarmth: return midtones_warmth
        case .midtonesTint: return midtones_tint
        case .highlightsWarmth: return highlights_warmth
        case .highlightsTint: return highlights_tint
        case .shadowEnd: return shadow_end
        case .highlightStart: return highlight_start
        case .feather: return feather
        case .sharpenAmount: return sharpen_amount
        case .sharpenRadius: return sharpen_radius
        case .sharpenThreshold: return sharpen_threshold
        case .grainSmooth: return grain_smooth
        case .chromaSmooth: return chroma_smooth
        }
    }

    mutating func set(_ value: Double, for control: ScanControl) {
        let clamped = control.clamp(value)
        switch control {
        case .exposure: exposure = clamped
        case .midtones: midtones = clamped
        case .contrast: contrast = clamped
        case .shadows: shadows = clamped
        case .highlights: highlights = clamped
        case .blackClip: black_clip = min(clamped, white_clip - 5.0)
        case .whiteClip: white_clip = max(clamped, black_clip + 5.0)
        case .blacks: blacks = min(clamped, whites - 5.0)
        case .whites: whites = max(clamped, blacks + 5.0)
        case .shadowRolloff: shadow_rolloff = clamped
        case .highlightRolloff: highlight_rolloff = clamped
        case .warmth: warmth = clamped
        case .tint: tint = clamped
        case .saturation: saturation = clamped
        case .shadowsWarmth: shadows_warmth = clamped
        case .shadowsTint: shadows_tint = clamped
        case .midtonesWarmth: midtones_warmth = clamped
        case .midtonesTint: midtones_tint = clamped
        case .highlightsWarmth: highlights_warmth = clamped
        case .highlightsTint: highlights_tint = clamped
        case .shadowEnd: shadow_end = min(clamped, highlight_start - 0.05)
        case .highlightStart: highlight_start = max(clamped, shadow_end + 0.05)
        case .feather: feather = clamped
        case .sharpenAmount: sharpen_amount = clamped
        case .sharpenRadius: sharpen_radius = clamped
        case .sharpenThreshold: sharpen_threshold = clamped
        case .grainSmooth: grain_smooth = clamped
        case .chromaSmooth: chroma_smooth = clamped
        }
    }

    func with(_ value: Double, for control: ScanControl) -> ScanFinish {
        var copy = self
        copy.set(value, for: control)
        return copy
    }

    func params28() -> [Float] {
        ScanControl.allCases.map { Float(value(for: $0)) }
    }

    func flatJSON() -> [String: Double] {
        var dict: [String: Double] = [:]
        for c in ScanControl.allCases {
            dict[c.rawValue] = value(for: c)
        }
        return dict
    }

    func recipeBlock(output: String, implementation: String) -> [String: Any] {
        var tone: [String: Double] = [:]
        for c in ScanControl.toneFields { tone[c.rawValue] = value(for: c) }
        var color: [String: Double] = [:]
        for c in ScanControl.colorFields { color[c.rawValue] = value(for: c) }
        var detail: [String: Double] = [:]
        for c in ScanControl.detailFields { detail[c.rawValue] = value(for: c) }
        return [
            "version": Self.scanVersion,
            "output": output,
            "implementation_sha256": implementation,
            "tone": tone,
            "color": color,
            "detail": detail,
        ]
    }

    static func parseRecipeBlock(_ block: [String: Any], expectedOutput: String, expectedImplementation: String) -> ScanFinish? {
        guard (block["version"] as? Int) == scanVersion,
              (block["output"] as? String) == expectedOutput,
              (block["implementation_sha256"] as? String) == expectedImplementation,
              let tone = block["tone"] as? [String: Any],
              let color = block["color"] as? [String: Any],
              let detail = block["detail"] as? [String: Any] else {
            return nil
        }
        guard Set(tone.keys) == Set(ScanControl.toneFields.map(\.rawValue)),
              Set(color.keys) == Set(ScanControl.colorFields.map(\.rawValue)),
              Set(detail.keys) == Set(ScanControl.detailFields.map(\.rawValue)) else {
            return nil
        }
        var out = ScanFinish()
        func num(_ dict: [String: Any], _ key: String) -> Double? {
            if let d = dict[key] as? Double, d.isFinite { return d }
            if let n = dict[key] as? NSNumber {
                let d = n.doubleValue
                if d.isFinite && !(dict[key] is Bool) { return d }
            }
            return nil
        }
        for c in ScanControl.toneFields {
            guard let v = num(tone, c.rawValue), v >= c.low - 1e-9, v <= c.high + 1e-9 else { return nil }
            out.set(v, for: c)
        }
        for c in ScanControl.colorFields {
            guard let v = num(color, c.rawValue), v >= c.low - 1e-9, v <= c.high + 1e-9 else { return nil }
            out.set(v, for: c)
        }
        for c in ScanControl.detailFields {
            guard let v = num(detail, c.rawValue), v >= c.low - 1e-9, v <= c.high + 1e-9 else { return nil }
            out.set(v, for: c)
        }
        guard out.white_clip >= out.black_clip + 5.0 - 1e-9,
              out.whites >= out.blacks + 5.0 - 1e-9,
              out.highlight_start >= out.shadow_end + 0.05 - 1e-9 else {
            return nil
        }
        return out
    }

    func blended(toward target: ScanFinish, strength: Double, controls: [ScanControl] = ScanControl.allCases) -> ScanFinish {
        let t = max(0.0, min(1.0, strength))
        var out = self
        for c in controls {
            let a = value(for: c)
            let b = target.value(for: c)
            out.set(a + (b - a) * t, for: c)
        }
        return out
    }
}

enum ScanTab: String, CaseIterable, Identifiable {
    case tone = "Tone"
    case color = "Color"
    case detail = "Detail"
    case inspect = "Inspect"

    var id: String { rawValue }
}

enum ScanComparisonMode: String, CaseIterable, Identifiable {
    case adjusted = "Adjusted"
    case original = "Original"
    case wipe = "Wipe"
    case lightbox = "Lightbox"

    var id: String { rawValue }
}

enum ScanControl: String, CaseIterable, Identifiable, Codable {
    // Tone (11)
    case exposure = "exposure"
    case midtones = "midtones"
    case contrast = "contrast"
    case shadows = "shadows"
    case highlights = "highlights"
    case blackClip = "black_clip"
    case whiteClip = "white_clip"
    case blacks = "blacks"
    case whites = "whites"
    case shadowRolloff = "shadow_rolloff"
    case highlightRolloff = "highlight_rolloff"
    // Color (12)
    case warmth = "warmth"
    case tint = "tint"
    case saturation = "saturation"
    case shadowsWarmth = "shadows_warmth"
    case shadowsTint = "shadows_tint"
    case midtonesWarmth = "midtones_warmth"
    case midtonesTint = "midtones_tint"
    case highlightsWarmth = "highlights_warmth"
    case highlightsTint = "highlights_tint"
    case shadowEnd = "shadow_end"
    case highlightStart = "highlight_start"
    case feather = "feather"
    // Detail (5)
    case sharpenAmount = "sharpen_amount"
    case sharpenRadius = "sharpen_radius"
    case sharpenThreshold = "sharpen_threshold"
    case grainSmooth = "grain_smooth"
    case chromaSmooth = "chroma_smooth"

    var id: String { rawValue }

    static let toneFields: [ScanControl] = [
        .exposure, .midtones, .contrast, .shadows, .highlights,
        .blackClip, .whiteClip, .blacks, .whites, .shadowRolloff, .highlightRolloff,
    ]
    static let colorFields: [ScanControl] = [
        .warmth, .tint, .saturation,
        .shadowsWarmth, .shadowsTint, .midtonesWarmth, .midtonesTint,
        .highlightsWarmth, .highlightsTint, .shadowEnd, .highlightStart, .feather,
    ]
    static let detailFields: [ScanControl] = [
        .sharpenAmount, .sharpenRadius, .sharpenThreshold, .grainSmooth, .chromaSmooth,
    ]

    /// Milestone 1 primary controls exposed in Scan Tone.
    static let milestone1Controls: [ScanControl] = [.exposure, .midtones]
    /// Milestone 2 primary tone controls exposed first.
    static let tonePrimaryControls: [ScanControl] = [.exposure, .midtones, .contrast, .shadows, .highlights]
    /// Milestone 2 advanced clipping, output level, and roll-off controls.
    static let toneAdvancedControls: [ScanControl] = [.blackClip, .whiteClip, .blacks, .whites, .shadowRolloff, .highlightRolloff]
    /// Milestone 3 global color controls.
    static let colorGlobalControls: [ScanControl] = [.warmth, .tint, .saturation]
    /// Milestone 3 tonal range boundary controls.
    static let colorRangeControls: [ScanControl] = [.shadowEnd, .highlightStart, .feather]
    /// Milestone 5 manual scanner detail controls.
    static let detailControls: [ScanControl] = [.sharpenAmount, .sharpenRadius, .sharpenThreshold, .grainSmooth, .chromaSmooth]

    var axisEndLabels: (String, String)? {
        switch self {
        case .warmth, .shadowsWarmth, .midtonesWarmth, .highlightsWarmth:
            return ("Cool", "Warm")
        case .tint, .shadowsTint, .midtonesTint, .highlightsTint:
            return ("Green", "Magenta")
        case .saturation:
            return ("Grayscale", "Vivid")
        default:
            return nil
        }
    }

    var title: String {
        switch self {
        case .exposure: return "Digital Exposure"
        case .midtones: return "Midtones"
        case .contrast: return "Contrast"
        case .shadows: return "Shadows"
        case .highlights: return "Highlights"
        case .blackClip: return "Black clip"
        case .whiteClip: return "White clip"
        case .blacks: return "Blacks"
        case .whites: return "Whites"
        case .shadowRolloff: return "Shadow roll-off"
        case .highlightRolloff: return "Highlight roll-off"
        case .warmth: return "Digital Warmth"
        case .tint: return "Digital Tint"
        case .saturation: return "Saturation"
        case .shadowsWarmth: return "Shadow warmth"
        case .shadowsTint: return "Shadow tint"
        case .midtonesWarmth: return "Midtone warmth"
        case .midtonesTint: return "Midtone tint"
        case .highlightsWarmth: return "Highlight warmth"
        case .highlightsTint: return "Highlight tint"
        case .shadowEnd: return "Shadow range"
        case .highlightStart: return "Highlight range"
        case .feather: return "Range feather"
        case .sharpenAmount: return "Edge sharpening"
        case .sharpenRadius: return "Sharpen radius"
        case .sharpenThreshold: return "Sharpen threshold"
        case .grainSmooth: return "Grain smoothing"
        case .chromaSmooth: return "Chroma smoothing"
        }
    }

    var shortTitle: String {
        switch self {
        case .exposure: return "Digital EV"
        case .midtones: return "Midtones"
        case .contrast: return "Contrast"
        case .shadows: return "Shadows"
        case .highlights: return "Highlights"
        case .blackClip: return "Black clip"
        case .whiteClip: return "White clip"
        case .blacks: return "Blacks"
        case .whites: return "Whites"
        case .shadowRolloff: return "Sh. roll"
        case .highlightRolloff: return "Hi. roll"
        case .warmth: return "Warmth"
        case .tint: return "Tint"
        case .saturation: return "Saturation"
        case .shadowsWarmth: return "Sh. warmth"
        case .shadowsTint: return "Sh. tint"
        case .midtonesWarmth: return "Mid warmth"
        case .midtonesTint: return "Mid tint"
        case .highlightsWarmth: return "Hi. warmth"
        case .highlightsTint: return "Hi. tint"
        case .shadowEnd: return "Sh. end"
        case .highlightStart: return "Hi. start"
        case .feather: return "Feather"
        case .sharpenAmount: return "Sharpen"
        case .sharpenRadius: return "Radius"
        case .sharpenThreshold: return "Threshold"
        case .grainSmooth: return "Grain"
        case .chromaSmooth: return "Chroma"
        }
    }

    var group: String {
        if Self.toneFields.contains(self) { return "Tone" }
        if Self.colorFields.contains(self) { return "Color" }
        return "Detail"
    }

    var low: Double {
        switch self {
        case .exposure: return -3.0
        case .midtones, .contrast, .shadows, .highlights: return -100.0
        case .blackClip, .blacks, .shadowRolloff, .highlightRolloff: return 0.0
        case .whiteClip, .whites: return 80.0
        case .warmth, .shadowsWarmth, .midtonesWarmth, .highlightsWarmth: return -0.60
        case .tint, .shadowsTint, .midtonesTint, .highlightsTint: return -0.45
        case .saturation: return 0.0
        case .shadowEnd: return 0.05
        case .highlightStart: return 0.40
        case .feather: return 0.02
        case .sharpenAmount, .grainSmooth, .chromaSmooth: return 0.0
        case .sharpenRadius: return 0.4
        case .sharpenThreshold: return 0.0
        }
    }

    var high: Double {
        switch self {
        case .exposure: return 3.0
        case .midtones, .contrast, .shadows, .highlights: return 100.0
        case .blackClip, .blacks: return 20.0
        case .whiteClip: return 200.0
        case .whites: return 100.0
        case .shadowRolloff, .highlightRolloff: return 100.0
        case .warmth, .shadowsWarmth, .midtonesWarmth, .highlightsWarmth: return 0.60
        case .tint, .shadowsTint, .midtonesTint, .highlightsTint: return 0.45
        case .saturation: return 200.0
        case .shadowEnd: return 0.60
        case .highlightStart: return 0.95
        case .feather: return 0.35
        case .sharpenAmount, .grainSmooth, .chromaSmooth: return 100.0
        case .sharpenRadius: return 4.0
        case .sharpenThreshold: return 0.25
        }
    }

    var resetValue: Double {
        switch self {
        case .whiteClip, .whites, .saturation: return 100.0
        case .shadowEnd: return 0.30
        case .highlightStart: return 0.70
        case .feather: return 0.15
        case .sharpenRadius: return 1.2
        case .sharpenThreshold: return 0.02
        default: return 0.0
        }
    }

    var fineStep: Double {
        switch self {
        case .exposure: return 0.01
        case .midtones, .contrast, .shadows, .highlights,
             .shadowRolloff, .highlightRolloff, .saturation,
             .sharpenAmount, .grainSmooth, .chromaSmooth: return 1.0
        case .blackClip, .whiteClip, .blacks, .whites: return 0.5
        case .warmth, .tint, .shadowsWarmth, .shadowsTint,
             .midtonesWarmth, .midtonesTint, .highlightsWarmth, .highlightsTint,
             .shadowEnd, .highlightStart, .feather: return 0.01
        case .sharpenRadius: return 0.1
        case .sharpenThreshold: return 0.005
        }
    }

    /// Five-stop linked crop spacing around the active center.
    var stripStep: Double {
        switch self {
        case .exposure: return 0.50
        case .midtones, .contrast, .shadows, .highlights: return 20.0
        case .blackClip, .blacks: return 2.5
        case .whiteClip: return 10.0
        case .whites: return 2.5
        case .shadowRolloff, .highlightRolloff: return 15.0
        case .warmth, .shadowsWarmth, .midtonesWarmth, .highlightsWarmth: return 0.10
        case .tint, .shadowsTint, .midtonesTint, .highlightsTint: return 0.05
        case .saturation: return 20.0
        case .shadowEnd, .highlightStart: return 0.05
        case .feather: return 0.04
        case .sharpenAmount, .grainSmooth, .chromaSmooth: return 15.0
        case .sharpenRadius: return 0.5
        case .sharpenThreshold: return 0.03
        }
    }

    var unit: String {
        switch self {
        case .exposure: return "EV"
        case .blackClip, .whiteClip, .blacks, .whites, .saturation: return "%"
        case .sharpenRadius: return "px"
        default: return ""
        }
    }

    func clamp(_ v: Double) -> Double {
        let clamped = max(low, min(high, v.isFinite ? v : resetValue))
        let scale = 1.0 / fineStep
        let snapped = (clamped * scale).rounded() / scale
        return abs(snapped) < 1e-9 ? 0.0 : snapped
    }

    func format(_ v: Double, compact: Bool = false) -> String {
        let val = abs(v) < 1e-9 ? 0.0 : v
        switch self {
        case .exposure:
            let s = String(format: "%+.2f", val)
            return compact ? s : "\(s) EV"
        case .warmth, .tint, .shadowsWarmth, .shadowsTint,
             .midtonesWarmth, .midtonesTint, .highlightsWarmth, .highlightsTint:
            return String(format: "%+.2f", val)
        case .midtones, .contrast, .shadows, .highlights:
            return String(format: "%+.0f", val)
        case .blackClip, .whiteClip, .blacks, .whites:
            let s = String(format: "%.1f", val)
            return compact ? s : "\(s)%"
        case .saturation:
            let s = String(format: "%.0f", val)
            return compact ? s : "\(s)%"
        case .shadowRolloff, .highlightRolloff, .sharpenAmount, .grainSmooth, .chromaSmooth:
            return String(format: "%.0f", val)
        case .shadowEnd, .highlightStart, .feather:
            return String(format: "%.2f", val)
        case .sharpenRadius:
            return compact ? String(format: "%.1f", val) : String(format: "%.1f px", val)
        case .sharpenThreshold:
            return String(format: "%.3f", val)
        }
    }

    /// Shift the entire strip to preserve the minimum gap between color zones.
    func stops(around center: Double, in draft: ScanFinish) -> [Double] {
        let half = 2 * stripStep
        switch self {
        case .shadowEnd: return stops(around: min(center, draft.highlight_start - 0.05 - half))
        case .highlightStart: return stops(around: max(center, draft.shadow_end + 0.05 + half))
        default: return stops(around: center)
        }
    }

    func stops(around center: Double) -> [Double] {
        let half = 2.0 * stripStep
        let c = max(low + half, min(high - half, center))
        return (-2...2).map { clamp(c + Double($0) * stripStep) }
    }

    func alignCenter(_ currentCenter: Double, for value: Double) -> Double {
        let half = 2.0 * stripStep
        let lo = low + half
        let hi = high - half
        if lo >= hi { return (low + high) * 0.5 }
        let c = max(lo, min(hi, currentCenter))
        if value < c - stripStep * 1.5 || value > c + stripStep * 1.5 {
            return max(lo, min(hi, value))
        }
        return c
    }

    func accessibilityText(for value: Double) -> String {
        "\(group), \(title), \(format(value))"
    }
}

/// Navigation is independent of the recipe. The existing print_ev and scan
/// fields retain their units, signs and positions in the rendering pipeline.
enum EditingStage: String, CaseIterable {
    case develop = "Develop"
    case output = "Output"
    case finish = "Finish"

    static func outputExposureTitle(_ outputID: String) -> String {
        switch NegativeOutputCode(rawValue: outputID) {
        case .labScanM, .drumScan: return "Scan Balance"
        case .kodak2383: return "Printer Exposure"
        default: return "Print Exposure"
        }
    }

    static func outputExposureHelp(_ outputID: String) -> String {
        switch NegativeOutputCode(rawValue: outputID) {
        case .labScanM, .drumScan: return "Adjust the negative before conversion. Higher values darken the positive."
        case .kodak2383: return "More printer light makes the projection print darker."
        default: return "More light on the paper makes the print darker."
        }
    }
}

enum ScanSupport {
    static func supported(material: String, slideView: String) -> Bool {
        if material == "negative" || material == "bw" { return true }
        if material == "reversal" { return slideView == "lab_scan" }
        return false
    }

    static func canOpenScanWorkspace(material: String) -> Bool {
        material == "reversal" || material == "negative" || material == "bw"
    }

    static func disabledReason(material: String) -> String {
        switch material {
        case "neutral", "natural": return "Choose a negative or slide to use Finish."
        case "original": return "Finish is unavailable on Original 01."
        case "instant": return "Finish is unavailable on instant prints."
        default: return ""
        }
    }

    static func outputKey(stockKey: String, outputID: String) -> String {
        "\(stockKey)::\(outputID)"
    }
}

enum NegativeOutputCode: String, CaseIterable, Identifiable {
    case endura = "endura"
    case crystalArchive = "crystal_archive"
    case kodak2383 = "kodak_2383"
    case labScanM = "lab_scan_m"
    case drumScan = "drum_scan"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .endura: return "Endura"
        case .crystalArchive: return "Crystal Archive"
        case .kodak2383: return "Kodak 2383"
        case .labScanM: return "Lab Scan M"
        case .drumScan: return "4×5 Drum Scan"
        }
    }
}

enum ScanOutputCompareMode: String, CaseIterable, Identifiable {
    case same = "same"
    case saved = "saved"

    var id: String { rawValue }
    var title: String { self == .same ? "Same settings" : "Saved finishes" }
}

/// Experimental Stock Lab linked dye controls mapping strictly onto existing valid Stock Lab layer deltas.
struct ExperimentalDyeControls: Equatable {
    var dyeSaturation: Double = 0.0  // -100..+100
    var purity: Double = 0.0         // -100..+100
    var overlap: Double = 0.0        // -100..+100

    var isZero: Bool { dyeSaturation == 0 && purity == 0 && overlap == 0 }

    func resolvedDeltas(limits: [String: (lo: Double, hi: Double, step: Double)] = [:]) -> [String: Double] {
        let s = max(-100.0, min(100.0, dyeSaturation)) / 100.0
        let p = max(-100.0, min(100.0, purity)) / 100.0
        let o = max(-100.0, min(100.0, overlap)) / 100.0
        if s == 0 && p == 0 && o == 0 { return [:] }
        let raw: [String: Double] = [
            "interaction": 0.22 * s,
            "r.strength": 6.0 * s,
            "g.strength": 6.0 * s,
            "b.strength": 6.0 * s,
            "r.spread": -18.0 * s - 28.0 * p,
            "g.spread": -18.0 * s - 28.0 * p + 18.0 * o,
            "b.spread": -18.0 * s - 28.0 * p + 18.0 * o,
            "r.width": -18.0 * p,
            "g.width": -18.0 * p,
            "b.width": -18.0 * p,
            "r.peak": 8.0 * p,
            "b.peak": -8.0 * p,
            "g.dye": 12.0 * o,
            "b.dye": 14.0 * o,
        ]
        let defaults: [String: (Double, Double, Double)] = [
            "peak": (-40, 40, 1),
            "width": (-40, 60, 1),
            "dye": (-40, 40, 1),
            "spread": (-40, 55, 1),
            "strength": (-45, 45, 1),
            "interaction": (-0.35, 0.45, 0.01),
        ]
        var out: [String: Double] = [:]
        for (k, val) in raw {
            let suffix = String(k.split(separator: ".").last ?? Substring(k))
            let lim = limits[k] ?? defaults[suffix] ?? (-40, 40, 1)
            let snapped = ((val / lim.2).rounded() * lim.2 * 10000).rounded() / 10000
            let clamped = max(lim.0, min(lim.1, snapped))
            if abs(clamped) > 1e-9 { out[k] = clamped }
        }
        return out
    }
}

enum ScanToneProfile: String, CaseIterable, Identifiable, Codable {
    case linear = "linear"
    case soft = "soft"
    case labStandard = "lab_standard"
    case labHard = "lab_hard"
    case cinematicFlat = "cinematic_flat"
    case cinematicRich = "cinematic_rich"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .linear: return "Linear"
        case .soft: return "Soft"
        case .labStandard: return "Lab Standard"
        case .labHard: return "Lab Hard"
        case .cinematicFlat: return "Cinematic Flat"
        case .cinematicRich: return "Cinematic Rich"
        }
    }

    var overrides: [(ScanControl, Double)] {
        switch self {
        case .linear:
            return []
        case .soft:
            return [(.contrast, -18), (.shadows, 16), (.highlights, -18),
                    (.shadowRolloff, 24), (.highlightRolloff, 32)]
        case .labStandard:
            return [(.contrast, 12), (.shadows, 6), (.highlights, -10),
                    (.shadowRolloff, 10), (.highlightRolloff, 22)]
        case .labHard:
            return [(.contrast, 30), (.shadows, -10), (.highlights, 8),
                    (.blackClip, 1.5), (.highlightRolloff, 14)]
        case .cinematicFlat:
            return [(.contrast, -24), (.shadows, 22), (.highlights, -24),
                    (.blacks, 3.5), (.whites, 95),
                    (.shadowRolloff, 38), (.highlightRolloff, 48)]
        case .cinematicRich:
            return [(.midtones, -6), (.contrast, 22), (.shadows, -8), (.highlights, -14),
                    (.blacks, 1.5), (.shadowRolloff, 28), (.highlightRolloff, 42)]
        }
    }

    /// Resolve profile at 0..1 strength relative to entry edit (0% returns entry exactly).
    func apply(to entry: ScanFinish, strength: Double) -> ScanFinish {
        let t = max(0.0, min(1.0, strength))
        if t == 0.0 { return entry }
        var target = entry
        let shapedControls = ScanControl.toneFields.filter { $0 != .exposure }
        for c in shapedControls { target.set(c.resetValue, for: c) }
        for (c, v) in overrides { target.set(v, for: c) }
        return entry.blended(toward: target, strength: t, controls: shapedControls)
    }
}

extension ScanFinish {
    /// Resolve linked Fade / Glow adjustments into explicit underlying tone values.
    static func resolvingFadeGlow(from entry: ScanFinish, fade: Double, glow: Double) -> ScanFinish {
        let f = max(-100.0, min(100.0, fade))
        let g = max(-100.0, min(100.0, glow))
        var out = entry
        if f != 0 {
            if f > 0 {
                out.set(min(20.0, entry.blacks + 0.10 * f), for: .blacks)
                out.set(min(100.0, entry.shadow_rolloff + 0.60 * f), for: .shadowRolloff)
            } else {
                out.set(max(0.0, entry.blacks + 0.10 * f), for: .blacks)
                out.set(max(0.0, entry.shadow_rolloff + 0.60 * f), for: .shadowRolloff)
                out.set(min(20.0, entry.black_clip + 0.04 * (-f)), for: .blackClip)
            }
        }
        if g != 0 {
            if g > 0 {
                out.set(max(80.0, entry.whites - 0.08 * g), for: .whites)
                out.set(min(100.0, entry.highlight_rolloff + 0.65 * g), for: .highlightRolloff)
                out.set(min(100.0, entry.highlights + 0.20 * g), for: .highlights)
            } else {
                out.set(min(100.0, entry.whites - 0.08 * g), for: .whites)
                out.set(max(0.0, entry.highlight_rolloff + 0.65 * g), for: .highlightRolloff)
                out.set(max(-100.0, entry.highlights + 0.20 * g), for: .highlights)
            }
        }
        return out
    }
}

struct ScanClippingStats: Codable, Equatable {
    var input_low_pct: Double = 0
    var input_high_pct: Double = 0
    var output_low_pct: Double = 0
    var output_high_pct: Double = 0
    var r_low_pct: Double = 0
    var g_low_pct: Double = 0
    var b_low_pct: Double = 0
    var r_high_pct: Double = 0
    var g_high_pct: Double = 0
    var b_high_pct: Double = 0

    var hasInputDiscard: Bool { input_low_pct > 0.05 || input_high_pct > 0.05 }
    var hasOutputClipping: Bool { output_low_pct > 0.05 || output_high_pct > 0.05 }

    static func parse(_ dict: [String: Any]?) -> ScanClippingStats {
        guard let d = dict else { return ScanClippingStats() }
        func v(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
        return ScanClippingStats(
            input_low_pct: v("input_low_pct"), input_high_pct: v("input_high_pct"),
            output_low_pct: v("output_low_pct"), output_high_pct: v("output_high_pct"),
            r_low_pct: v("r_low_pct"), g_low_pct: v("g_low_pct"), b_low_pct: v("b_low_pct"),
            r_high_pct: v("r_high_pct"), g_high_pct: v("g_high_pct"), b_high_pct: v("b_high_pct")
        )
    }
}

enum ScanColorZone: String, CaseIterable, Identifiable {
    case shadows = "shadows"
    case midtones = "midtones"
    case highlights = "highlights"

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var warmthControl: ScanControl {
        switch self {
        case .shadows: return .shadowsWarmth
        case .midtones: return .midtonesWarmth
        case .highlights: return .highlightsWarmth
        }
    }

    var tintControl: ScanControl {
        switch self {
        case .shadows: return .shadowsTint
        case .midtones: return .midtonesTint
        case .highlights: return .highlightsTint
        }
    }
}

enum ScanColorTreatment: String, CaseIterable, Identifiable, Codable {
    case original = "original"
    case cleanNeutrals = "clean_neutrals"
    case warmPortrait = "warm_portrait"
    case vividColor = "vivid_color"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Original"
        case .cleanNeutrals: return "Clean Neutrals"
        case .warmPortrait: return "Warm Portrait"
        case .vividColor: return "Vivid Color"
        }
    }

    var overrides: [(ScanControl, Double)] {
        switch self {
        case .original:
            return []
        case .cleanNeutrals:
            return [(.saturation, 96.0), (.shadowsWarmth, 0.04), (.shadowsTint, 0.01), (.highlightsWarmth, -0.02)]
        case .warmPortrait:
            return [(.warmth, 0.06), (.tint, 0.02), (.saturation, 104.0), (.midtonesWarmth, 0.04), (.shadowsWarmth, -0.03)]
        case .vividColor:
            return [(.saturation, 122.0), (.midtonesWarmth, 0.02), (.highlightsWarmth, 0.03)]
        }
    }

    /// Resolve color treatment at 0..1 strength relative to entry edit (independent of Tone strength).
    func apply(to entry: ScanFinish, strength: Double) -> ScanFinish {
        let t = max(0.0, min(1.0, strength))
        if t == 0.0 { return entry }
        var target = entry
        for c in ScanControl.colorFields { target.set(c.resetValue, for: c) }
        for (c, v) in overrides { target.set(v, for: c) }
        return entry.blended(toward: target, strength: t, controls: ScanControl.colorFields)
    }
}

struct ScanNeutralSample: Equatable {
    var ok: Bool = false
    var reason: String = ""
    var limited: Bool = false
    var box: CGRect = .zero
    var fullWarmth: Double = 0
    var fullTint: Double = 0
    var halfWarmth: Double = 0
    var halfTint: Double = 0
    var requestedWarmth: Double = 0
    var requestedTint: Double = 0

    static func parse(_ dict: [String: Any]?) -> ScanNeutralSample {
        guard let d = dict else { return ScanNeutralSample() }
        let b = (d["box"] as? [NSNumber])?.map(\.doubleValue) ?? [0, 0, 0, 0]
        let full = d["full"] as? [String: Any]
        let half = d["half"] as? [String: Any]
        let req = d["requested"] as? [String: Any]
        func v(_ o: [String: Any]?, _ k: String) -> Double { (o?[k] as? NSNumber)?.doubleValue ?? 0 }
        return ScanNeutralSample(
            ok: (d["ok"] as? Bool) ?? false,
            reason: (d["reason"] as? String) ?? "",
            limited: (d["limited"] as? Bool) ?? false,
            box: b.count == 4 ? CGRect(x: b[0], y: b[1], width: b[2], height: b[3]) : .zero,
            fullWarmth: v(full, "warmth"), fullTint: v(full, "tint"),
            halfWarmth: v(half, "warmth"), halfTint: v(half, "tint"),
            requestedWarmth: v(req, "warmth"), requestedTint: v(req, "tint")
        )
    }
}

struct ScanBalanceCandidate: Identifiable, Equatable {
    let id: String
    let title: String
    let warmth: Double
    let tint: Double
    let available: Bool
}

struct ScanBalanceSuggestion: Equatable {
    var withheld: Bool = false
    var reason: String = ""
    var confidence: Double = 0
    var candidates: [ScanBalanceCandidate] = []

    static func parse(_ dict: [String: Any]?) -> ScanBalanceSuggestion {
        guard let d = dict else { return ScanBalanceSuggestion() }
        let raw = d["candidates"] as? [[String: Any]] ?? []
        let cands = raw.map { row in
            ScanBalanceCandidate(
                id: (row["id"] as? String) ?? "",
                title: (row["title"] as? String) ?? "",
                warmth: (row["warmth"] as? NSNumber)?.doubleValue ?? 0,
                tint: (row["tint"] as? NSNumber)?.doubleValue ?? 0,
                available: (row["available"] as? Bool) ?? true
            )
        }
        return ScanBalanceSuggestion(
            withheld: (d["withheld"] as? Bool) ?? false,
            reason: (d["reason"] as? String) ?? "",
            confidence: (d["confidence"] as? NSNumber)?.doubleValue ?? 0,
            candidates: cands
        )
    }
}

extension ScanMath {
    static func linkedColorReadouts(warmth: Double, tint: Double) -> (redCyan: Double, greenMagenta: Double, blueYellow: Double) {
        (
            redCyan: (0.5 * warmth + 0.35 * tint),
            greenMagenta: (0.65 * tint),
            blueYellow: (-0.5 * warmth + 0.35 * tint)
        )
    }

    static func tonalWeights(y: Double, _ p: ScanFinish) -> (shadows: Double, midtones: Double, highlights: Double) {
        func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
            let span = e1 - e0
            let t = span > 1e-6 ? min(1.0, max(0.0, (x - e0) / span)) : (x >= e1 ? 1.0 : 0.0)
            return t * t * (3.0 - 2.0 * t)
        }
        let t = sqrt(min(1.0, max(0.0, y)))
        var wSh = 1.0 - smoothstep(p.shadow_end - p.feather, p.shadow_end + p.feather, t)
        var wHi = smoothstep(p.highlight_start - p.feather, p.highlight_start + p.feather, t)
        let sum = wSh + wHi
        if sum > 1.0 {
            wSh /= sum; wHi /= sum
            return (wSh, 0.0, wHi)
        }
        return (wSh, 1.0 - sum, wHi)
    }
}

enum ScanMath {
    /// Exact Swift mirror of ScanKernel.hpp::eval_tone_curve for live curve plots & previews.
    static func evalToneCurve(_ y0: Double, _ p: ScanFinish) -> Double {
        var u = max(y0, 0.0)
        if p.black_clip > 0 || p.white_clip != 100 {
            let bIn = p.black_clip * 0.01
            let wIn = p.white_clip * 0.01
            u = min(1.0, max(0.0, (u - bIn) / max(wIn - bIn, 0.05)))
        }
        if p.midtones != 0 {
            let gm = pow(2.0, -p.midtones * 0.01)
            u = u <= 0 ? 0 : (u <= 1 ? pow(u, gm) : (1.0 + gm * (u - 1.0)))
        }
        if p.contrast != 0 {
            let pivot = 0.18
            let alpha = pow(2.0, p.contrast * 0.01)
            if u <= 0 { u = 0 }
            else if u <= pivot { u = pivot * pow(u / pivot, alpha) }
            else if u <= 1 { u = 1.0 - (1.0 - pivot) * pow((1.0 - u) / (1.0 - pivot), alpha) }
            else { u = 1.0 + (u - 1.0) * min(1.0, 1.0 / alpha) }
        }
        if p.shadows != 0 || p.highlights != 0 {
            let sn = p.shadows * 0.01
            let hn = p.highlights * 0.01
            if u <= 1.0 {
                var t = sqrt(max(u, 0.0))
                if sn != 0 {
                    let ks = sn >= 0 ? 1.60 * sn : 0.82 * sn
                    let om = 1.0 - t
                    t = min(1.0, max(0.0, t + ks * t * om * om * om * om))
                }
                if hn != 0 {
                    let kh = hn >= 0 ? 0.82 * hn : 1.60 * hn
                    t = min(1.0, max(0.0, t + kh * (1.0 - t) * t * t * t * t))
                }
                u = t * t
            } else if hn < 0 {
                u = 1.0 + (u - 1.0) * (1.0 + 0.5 * hn)
            }
        }
        if p.shadow_rolloff > 0 {
            let as_ = p.shadow_rolloff * 0.01
            let qs = 0.35 * as_
            if u > 0 && u < qs {
                let t = u / qs
                let m0 = 1.0 - 0.65 * as_
                u = qs * t * (m0 + (1.0 - m0) * t * (2.0 - t))
            }
        }
        if p.highlight_rolloff > 0 {
            let ah = p.highlight_rolloff * 0.01
            let qh = 1.0 - 0.45 * ah
            if u > qh {
                let x = (u - qh) / max(1.0 - qh, 1e-6)
                u = qh + (1.0 - qh) * (x / (1.0 + ah * x))
            }
        }
        if p.blacks > 0 || p.whites < 100 {
            let bOut = p.blacks * 0.01
            let wOut = p.whites * 0.01
            return bOut + (wOut - bOut) * min(u, 1.0)
        }
        return u
    }
}
