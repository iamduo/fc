import Foundation

/// Field groups that can be selectively included in a reusable Finish Preset.
enum ScanFieldGroup: String, CaseIterable, Identifiable, Codable {
    case tone = "tone"
    case advancedTone = "advanced_tone"
    case color = "color"
    case tonalColor = "tonal_color"
    case detail = "detail"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tone: return "Tone"
        case .advancedTone: return "Advanced Tone"
        case .color: return "Color Balance"
        case .tonalColor: return "Color by Tone"
        case .detail: return "Detail"
        }
    }

    var fields: [String] {
        switch self {
        case .tone:
            return ["exposure", "midtones", "contrast", "shadows", "highlights"]
        case .advancedTone:
            return ["black_clip", "white_clip", "blacks", "whites", "shadow_rolloff", "highlight_rolloff"]
        case .color:
            return ["warmth", "tint", "saturation"]
        case .tonalColor:
            return [
                "shadows_warmth", "shadows_tint",
                "midtones_warmth", "midtones_tint",
                "highlights_warmth", "highlights_tint",
                "shadow_end", "highlight_start", "feather",
            ]
        case .detail:
            return ["sharpen_amount", "sharpen_radius", "sharpen_threshold", "grain_smooth", "chroma_smooth"]
        }
    }

    static let allFields: [String] = allCases.flatMap(\.fields)
    static let allFieldSet: Set<String> = Set(allFields)

    static let validOutputs: [String] = [
        "lab_scan", "endura", "crystal_archive", "kodak_2383", "lab_scan_m", "drum_scan", "bw",
    ]

    static let forbiddenSourceKeys: Set<String> = [
        "source", "sources", "file", "path", "filepath", "original", "sha256",
        "anchor", "exposure_anchor", "decision", "evidence", "scene",
        "subject", "subjects", "locks", "crop", "seed", "film_ev", "print_ev",
        "manual", "finish", "virtual", "stock", "material", "recipe",
    ]

    static func bounds(for field: String) -> ClosedRange<Double>? {
        switch field {
        case "exposure": return -3.0...3.0
        case "midtones", "contrast", "shadows", "highlights": return -100.0...100.0
        case "black_clip", "blacks": return 0.0...20.0
        case "white_clip": return 80.0...200.0
        case "whites": return 80.0...100.0
        case "shadow_rolloff", "highlight_rolloff": return 0.0...100.0
        case "warmth", "shadows_warmth", "midtones_warmth", "highlights_warmth": return -0.60...0.60
        case "tint", "shadows_tint", "midtones_tint", "highlights_tint": return -0.45...0.45
        case "saturation": return 0.0...200.0
        case "shadow_end": return 0.10...0.55
        case "highlight_start": return 0.45...0.90
        case "feather": return 0.04...0.35
        case "sharpen_amount", "grain_smooth", "chroma_smooth": return 0.0...100.0
        case "sharpen_radius": return 0.4...3.0
        case "sharpen_threshold": return 0.0...0.15
        default: return nil
        }
    }

    static func label(for field: String) -> String {
        switch field {
        case "exposure": return "Digital EV"
        case "midtones": return "Midtones"
        case "contrast": return "Contrast"
        case "shadows": return "Shadows"
        case "highlights": return "Highlights"
        case "black_clip": return "Black clip"
        case "white_clip": return "White clip"
        case "blacks": return "Blacks"
        case "whites": return "Whites"
        case "shadow_rolloff": return "Shadow roll-off"
        case "highlight_rolloff": return "Highlight roll-off"
        case "warmth": return "Warmth"
        case "tint": return "Tint"
        case "saturation": return "Saturation"
        case "shadows_warmth": return "Shadows warmth"
        case "shadows_tint": return "Shadows tint"
        case "midtones_warmth": return "Midtones warmth"
        case "midtones_tint": return "Midtones tint"
        case "highlights_warmth": return "Highlights warmth"
        case "highlights_tint": return "Highlights tint"
        case "shadow_end": return "Shadow range"
        case "highlight_start": return "Highlight range"
        case "feather": return "Tonal feather"
        case "sharpen_amount": return "Sharpen"
        case "sharpen_radius": return "Sharpen radius"
        case "sharpen_threshold": return "Sharpen threshold"
        case "grain_smooth": return "Grain smoothing"
        case "chroma_smooth": return "Chroma smoothing"
        default: return field
        }
    }
}

extension ScanFinish {
    func fieldValue(_ field: String) -> Double? {
        switch field {
        case "exposure": return exposure
        case "midtones": return midtones
        case "contrast": return contrast
        case "shadows": return shadows
        case "highlights": return highlights
        case "black_clip": return black_clip
        case "white_clip": return white_clip
        case "blacks": return blacks
        case "whites": return whites
        case "shadow_rolloff": return shadow_rolloff
        case "highlight_rolloff": return highlight_rolloff
        case "warmth": return warmth
        case "tint": return tint
        case "saturation": return saturation
        case "shadows_warmth": return shadows_warmth
        case "shadows_tint": return shadows_tint
        case "midtones_warmth": return midtones_warmth
        case "midtones_tint": return midtones_tint
        case "highlights_warmth": return highlights_warmth
        case "highlights_tint": return highlights_tint
        case "shadow_end": return shadow_end
        case "highlight_start": return highlight_start
        case "feather": return feather
        case "sharpen_amount": return sharpen_amount
        case "sharpen_radius": return sharpen_radius
        case "sharpen_threshold": return sharpen_threshold
        case "grain_smooth": return grain_smooth
        case "chroma_smooth": return chroma_smooth
        default: return nil
        }
    }

    mutating func setFieldValue(_ value: Double, for field: String) {
        guard value.isFinite, let bounds = ScanFieldGroup.bounds(for: field) else { return }
        let v = min(bounds.upperBound, max(bounds.lowerBound, value))
        switch field {
        case "exposure": exposure = v
        case "midtones": midtones = v
        case "contrast": contrast = v
        case "shadows": shadows = v
        case "highlights": highlights = v
        case "black_clip": black_clip = v
        case "white_clip": white_clip = v
        case "blacks": blacks = v
        case "whites": whites = v
        case "shadow_rolloff": shadow_rolloff = v
        case "highlight_rolloff": highlight_rolloff = v
        case "warmth": warmth = v
        case "tint": tint = v
        case "saturation": saturation = v
        case "shadows_warmth": shadows_warmth = v
        case "shadows_tint": shadows_tint = v
        case "midtones_warmth": midtones_warmth = v
        case "midtones_tint": midtones_tint = v
        case "highlights_warmth": highlights_warmth = v
        case "highlights_tint": highlights_tint = v
        case "shadow_end": shadow_end = v
        case "highlight_start": highlight_start = v
        case "feather": feather = v
        case "sharpen_amount": sharpen_amount = v
        case "sharpen_radius": sharpen_radius = v
        case "sharpen_threshold": sharpen_threshold = v
        case "grain_smooth": grain_smooth = v
        case "chroma_smooth": chroma_smooth = v
        default: break
        }
    }
}

enum FinishPresetError: LocalizedError, Equatable {
    case invalidJSON
    case unsupportedSchema(String)
    case unsupportedScanVersion(Int)
    case forbiddenSourceData([String])
    case missingOrInvalidName
    case emptyFields
    case unknownField(String)
    case missingFieldValue(String)
    case outOfBounds(String, Double)
    case invertedBounds(String)
    case invalidOutput(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "Finish preset file is not valid JSON."
        case .unsupportedSchema(let s):
            return "Unsupported finish preset version ‘\(s)’. Your working edit was left unchanged."
        case .unsupportedScanVersion(let v):
            return "Unsupported Finish version \(v). Your working edit was left unchanged."
        case .forbiddenSourceData(let keys):
            return "Preset contains source-bound fields (\(keys.joined(separator: ", "))) and cannot be imported."
        case .missingOrInvalidName:
            return "Finish preset requires a non-empty name."
        case .emptyFields:
            return "Choose at least one adjustment for the Finish preset."
        case .unknownField(let f):
            return "Finish preset contains unknown field ‘\(f)’."
        case .missingFieldValue(let f):
            return "Finish preset is missing a numeric value for ‘\(f)’."
        case .outOfBounds(let f, let v):
            return "Finish preset value \(f)=\(v) is outside the valid range."
        case .invertedBounds(let msg):
            return "Finish preset has inverted range boundaries: \(msg)."
        case .invalidOutput(let o):
            return "Finish preset references unknown output ‘\(o)’."
        }
    }
}

/// Reusable, portable Finish Preset (`filmcomputer.preset.1`).
/// Distinct from My Stock (material), Named Proof (one frame snapshot), and Export Recipe.
struct FinishPreset: Codable, Identifiable, Equatable {
    static let currentSchema = "filmcomputer.preset.1"
    static let fileExtension = "fcpreset.json"

    var schema: String = Self.currentSchema
    var id: String
    var name: String
    var group: String
    var fields: [String]
    var values: [String: Double]
    var compatible_outputs: [String]
    var preferred_output: String?
    var scan_version: Int = ScanFinish.scanVersion
    var created: String?
    var modified: String?

    var includedFieldSet: Set<String> { Set(fields) }

    var includedGroupsSummary: [String] {
        var labels: [String] = []
        let set = includedFieldSet
        for grp in ScanFieldGroup.allCases {
            let hit = grp.fields.filter { set.contains($0) }
            if hit.count == grp.fields.count {
                labels.append(grp.title)
            } else if !hit.isEmpty {
                labels.append("\(grp.title) (\(hit.count)/\(grp.fields.count))")
            }
        }
        return labels
    }

    var untouchedGroupsSummary: [String] {
        var labels: [String] = []
        let set = includedFieldSet
        for grp in ScanFieldGroup.allCases {
            let hit = grp.fields.filter { set.contains($0) }
            if hit.isEmpty {
                labels.append(grp.title)
            } else if hit.count < grp.fields.count {
                labels.append("\(grp.title) (\(grp.fields.count - hit.count) untouched)")
            }
        }
        return labels
    }

    func supportsOutput(_ outputID: String) -> Bool {
        compatible_outputs.contains(outputID)
    }

    /// Create a preset capturing ONLY the chosen fields from `finish`.
    static func create(
        name: String,
        group: String = "General",
        from finish: ScanFinish,
        groups: Set<ScanFieldGroup>,
        extraFields: Set<String> = [],
        compatibleOutputs: [String] = ScanFieldGroup.validOutputs,
        preferredOutput: String? = nil,
        id: String = UUID().uuidString
    ) throws -> FinishPreset {
        let chosen = Set(groups.flatMap(\.fields)).union(extraFields)
        let ordered = ScanFieldGroup.allFields.filter { chosen.contains($0) }
        return try create(
            name: name,
            group: group,
            from: finish,
            fields: ordered,
            compatibleOutputs: compatibleOutputs,
            preferredOutput: preferredOutput,
            id: id
        )
    }

    static func create(
        name: String,
        group: String = "General",
        from finish: ScanFinish,
        fields: [String],
        compatibleOutputs: [String] = ScanFieldGroup.validOutputs,
        preferredOutput: String? = nil,
        id: String = UUID().uuidString
    ) throws -> FinishPreset {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw FinishPresetError.missingOrInvalidName }
        let ordered = ScanFieldGroup.allFields.filter { fields.contains($0) }
        guard !ordered.isEmpty else { throw FinishPresetError.emptyFields }
        var vals: [String: Double] = [:]
        for f in ordered {
            guard let v = finish.fieldValue(f), v.isFinite else {
                throw FinishPresetError.missingFieldValue(f)
            }
            vals[f] = v
        }
        let now = ISO8601DateFormatter().string(from: Date())
        let preset = FinishPreset(
            schema: currentSchema,
            id: id,
            name: cleanName,
            group: group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "General" : group.trimmingCharacters(in: .whitespacesAndNewlines),
            fields: ordered,
            values: vals,
            compatible_outputs: compatibleOutputs.isEmpty ? ScanFieldGroup.validOutputs : compatibleOutputs,
            preferred_output: preferredOutput,
            scan_version: ScanFinish.scanVersion,
            created: now,
            modified: now
        )
        try preset.validate()
        return preset
    }

    /// Non-cumulatively blend ONLY `fields` relative to `entry` at `strength` in 0...1.
    /// Every field not listed in `fields` stays bit-identical to `entry`.
    func apply(to entry: ScanFinish, strength: Double) -> ScanFinish {
        let t = min(1.0, max(0.0, strength.isFinite ? strength : 1.0))
        var out = entry
        for f in fields {
            guard let base = entry.fieldValue(f), let target = values[f], target.isFinite else { continue }
            out.setFieldValue(base + (target - base) * t, for: f)
        }
        if out.black_clip >= out.white_clip - 1.0 {
            out.black_clip = max(0.0, min(out.black_clip, out.white_clip - 1.0))
        }
        if out.blacks >= out.whites - 1.0 {
            out.blacks = max(0.0, min(out.blacks, out.whites - 1.0))
        }
        if out.shadow_end >= out.highlight_start - 0.05 {
            let mid = 0.5 * (out.shadow_end + out.highlight_start)
            out.shadow_end = max(0.10, min(0.55, mid - 0.025))
            out.highlight_start = max(0.45, min(0.90, mid + 0.025))
        }
        return out
    }

    /// True when `finish` still matches every field included in this preset at the given strength.
    func isModified(in finish: ScanFinish, relativeTo entry: ScanFinish, strength: Double) -> Bool {
        let expected = apply(to: entry, strength: strength)
        for f in fields {
            guard let a = finish.fieldValue(f), let b = expected.fieldValue(f) else { continue }
            if abs(a - b) > 1e-4 { return true }
        }
        return false
    }

    /// Update this preset's values from `finish` (only updating its included fields).
    func updated(from finish: ScanFinish) -> FinishPreset {
        var copy = self
        for f in fields {
            if let v = finish.fieldValue(f), v.isFinite {
                copy.values[f] = v
            }
        }
        copy.modified = ISO8601DateFormatter().string(from: Date())
        return copy
    }

    func validate() throws {
        guard schema == Self.currentSchema else { throw FinishPresetError.unsupportedSchema(schema) }
        guard scan_version == ScanFinish.scanVersion else {
            throw FinishPresetError.unsupportedScanVersion(scan_version)
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FinishPresetError.missingOrInvalidName
        }
        guard !fields.isEmpty else { throw FinishPresetError.emptyFields }
        let allowedOutputs = Set(ScanFieldGroup.validOutputs)
        guard !compatible_outputs.isEmpty else { throw FinishPresetError.invalidOutput("") }
        for o in compatible_outputs {
            if !allowedOutputs.contains(o) { throw FinishPresetError.invalidOutput(o) }
        }
        if let pref = preferred_output {
            if !allowedOutputs.contains(pref) || !compatible_outputs.contains(pref) {
                throw FinishPresetError.invalidOutput(pref)
            }
        }
        var seen = Set<String>()
        for f in fields {
            guard let bounds = ScanFieldGroup.bounds(for: f) else { throw FinishPresetError.unknownField(f) }
            seen.insert(f)
            guard let v = values[f], v.isFinite else { throw FinishPresetError.missingFieldValue(f) }
            if v < bounds.lowerBound - 1e-6 || v > bounds.upperBound + 1e-6 {
                throw FinishPresetError.outOfBounds(f, v)
            }
        }
        for k in values.keys where !seen.contains(k) {
            throw FinishPresetError.unknownField(k)
        }
        var merged = ScanFinish.identity
        for f in fields {
            if let v = values[f] { merged.setFieldValue(v, for: f) }
        }
        if merged.black_clip >= merged.white_clip - 1e-3 {
            throw FinishPresetError.invertedBounds("black_clip >= white_clip")
        }
        if merged.blacks >= merged.whites - 1e-3 {
            throw FinishPresetError.invertedBounds("blacks >= whites")
        }
        if merged.shadow_end >= merged.highlight_start - 1e-3 {
            throw FinishPresetError.invertedBounds("shadow_end >= highlight_start")
        }
    }

    /// Strict portable JSON decoder rejecting source-bound keys, unsupported versions, and invalid ranges.
    static func decodeAndValidate(_ data: Data) throws -> FinishPreset {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FinishPresetError.invalidJSON
        }
        let forbidden = raw.keys.filter { ScanFieldGroup.forbiddenSourceKeys.contains($0) }.sorted()
        if !forbidden.isEmpty {
            throw FinishPresetError.forbiddenSourceData(forbidden)
        }
        guard let schema = raw["schema"] as? String else {
            throw FinishPresetError.unsupportedSchema("(missing)")
        }
        guard schema == currentSchema else {
            throw FinishPresetError.unsupportedSchema(schema)
        }
        guard let scanVer = raw["scan_version"] as? Int else {
            throw FinishPresetError.unsupportedScanVersion(-1)
        }
        guard scanVer == ScanFinish.scanVersion else {
            throw FinishPresetError.unsupportedScanVersion(scanVer)
        }
        guard let rawValues = raw["values"] as? [String: Any] else {
            throw FinishPresetError.invalidJSON
        }
        for (k, v) in rawValues {
            guard let num = v as? NSNumber,
                  CFGetTypeID(num) != CFBooleanGetTypeID() else {
                throw FinishPresetError.missingFieldValue(k)
            }
            let d = num.doubleValue
            if !d.isFinite { throw FinishPresetError.outOfBounds(k, d) }
        }
        let decoded: FinishPreset
        do {
            decoded = try JSONDecoder().decode(FinishPreset.self, from: data)
        } catch {
            throw FinishPresetError.invalidJSON
        }
        try decoded.validate()
        return decoded
    }

    /// Deterministic, clean portable JSON without any source/frame/recipe metadata.
    func exportJSON() throws -> Data {
        try validate()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }
}

/// Persistent local store of Finish Presets and optional opt-in personal default.
/// Updating or deleting presets never rewrites earlier frame edits or recipes.
struct ScanPresetLibrary: Codable, Equatable {
    var schema: Int = 1
    var presets: [FinishPreset] = []
    /// Optional, visible, reversible personal default preset ID applied ONLY to future fresh scans.
    var personalDefaultID: String? = nil

    var groups: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for p in presets where seen.insert(p.group).inserted {
            out.append(p.group)
        }
        return out.isEmpty ? ["General"] : out
    }

    var personalDefault: FinishPreset? {
        guard let id = personalDefaultID else { return nil }
        return presets.first { $0.id == id }
    }

    func uniqueName(for proposed: String, excludingID: String? = nil) -> (name: String, renamed: Bool) {
        let clean = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(presets.filter { $0.id != excludingID }.map { $0.name.lowercased() })
        if !taken.contains(clean.lowercased()) { return (clean, false) }
        var n = 2
        while true {
            let candidate = "\(clean) (\(n))"
            if !taken.contains(candidate.lowercased()) { return (candidate, true) }
            n += 1
        }
    }

    mutating func add(_ preset: FinishPreset, renameOnConflict: Bool = true) -> (preset: FinishPreset, renamed: Bool) {
        var copy = preset
        let resolved: (name: String, renamed: Bool) = renameOnConflict ? uniqueName(for: copy.name) : (copy.name, false)
        copy.name = resolved.name
        if presets.contains(where: { $0.id == copy.id }) {
            copy.id = UUID().uuidString
        }
        presets.insert(copy, at: 0)
        return (copy, resolved.renamed)
    }

    mutating func update(_ preset: FinishPreset) {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[i] = preset
    }

    mutating func rename(id: String, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = presets.firstIndex(where: { $0.id == id }) else { return }
        let resolved = uniqueName(for: clean, excludingID: id)
        presets[i].name = resolved.name
        presets[i].modified = ISO8601DateFormatter().string(from: Date())
    }

    mutating func delete(id: String) {
        presets.removeAll { $0.id == id }
        if personalDefaultID == id { personalDefaultID = nil }
    }

    mutating func importData(_ data: Data) throws -> (preset: FinishPreset, renamed: Bool) {
        let decoded = try FinishPreset.decodeAndValidate(data)
        return add(decoded, renameOnConflict: true)
    }

    static func defaultURL(appFolder: String) -> URL {
        URL.applicationSupportDirectory
            .appendingPathComponent(appFolder, isDirectory: true)
            .appendingPathComponent("scan-presets-v1.json")
    }

    static func load(from url: URL) -> ScanPresetLibrary {
        guard let data = try? Data(contentsOf: url),
              let lib = try? JSONDecoder().decode(ScanPresetLibrary.self, from: data) else {
            return ScanPresetLibrary()
        }
        return lib
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}
