import CryptoKit
import Foundation

/// Shared Mac + iPad batch export scope, format, naming, collision, repeat-setup,
/// frozen queue items, atomic temp-then-publish helpers, and failure recovery models.

enum BatchExportScope: String, CaseIterable, Identifiable, Codable {
    case current = "Current"
    case namedProof = "Named proof"
    case selection = "Selection"
    case picks = "Picks"
    case roll = "Roll"

    var id: String { rawValue }
}

enum BatchExportFormat: String, CaseIterable, Identifiable, Codable {
    case jpeg = "jpeg"
    case png16 = "png16"
    case tiff16 = "tiff16"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jpeg: return "JPEG (sRGB)"
        case .png16: return "PNG (16-bit sRGB)"
        case .tiff16: return "TIFF (16-bit sRGB)"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png16: return "png"
        case .tiff16: return "tif"
        }
    }
}

enum BatchExportCollisionPolicy: String, CaseIterable, Identifiable, Codable {
    case numberedCopy = "Numbered copy"
    case skip = "Skip existing"

    var id: String { rawValue }
}

/// Reusable export preferences saved for "Repeat last export setup".
/// Strictly excludes source file lists and destination directories so repeating
/// never reuses an old source or overwrites a previous destination.
struct BatchExportSetup: Codable, Equatable {
    var format: BatchExportFormat = .png16
    var accelerated: Bool = true
    var includeRecipes: Bool = true
    var includeUnadjustedPair: Bool = false
    var namingTemplate: String = "{source}-{stock}-{output}"
    var collisionPolicy: BatchExportCollisionPolicy = .numberedCopy
    var outputEdge: Int = 0
    var jpegQuality: Int = 96
    var preserveMetadata: Bool = true

    enum CodingKeys: String, CodingKey {
        case format, accelerated, includeRecipes, includeUnadjustedPair
        case namingTemplate, collisionPolicy, outputEdge, jpegQuality, preserveMetadata
    }

    init(format: BatchExportFormat = .png16,
         accelerated: Bool = true,
         includeRecipes: Bool = true,
         includeUnadjustedPair: Bool = false,
         namingTemplate: String = "{source}-{stock}-{output}",
         collisionPolicy: BatchExportCollisionPolicy = .numberedCopy,
         outputEdge: Int = 0,
         jpegQuality: Int = 96,
         preserveMetadata: Bool = true) {
        self.format = format
        self.accelerated = accelerated
        self.includeRecipes = includeRecipes
        self.includeUnadjustedPair = includeUnadjustedPair
        self.namingTemplate = namingTemplate
        self.collisionPolicy = collisionPolicy
        self.outputEdge = outputEdge
        self.jpegQuality = jpegQuality
        self.preserveMetadata = preserveMetadata
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(BatchExportFormat.self, forKey: .format) ?? .png16
        accelerated = try c.decodeIfPresent(Bool.self, forKey: .accelerated) ?? true
        includeRecipes = try c.decodeIfPresent(Bool.self, forKey: .includeRecipes) ?? true
        includeUnadjustedPair = try c.decodeIfPresent(Bool.self, forKey: .includeUnadjustedPair) ?? false
        namingTemplate = try c.decodeIfPresent(String.self, forKey: .namingTemplate) ?? "{source}-{stock}-{output}"
        collisionPolicy = try c.decodeIfPresent(BatchExportCollisionPolicy.self, forKey: .collisionPolicy) ?? .numberedCopy
        outputEdge = try c.decodeIfPresent(Int.self, forKey: .outputEdge) ?? 0
        jpegQuality = try c.decodeIfPresent(Int.self, forKey: .jpegQuality) ?? 96
        preserveMetadata = try c.decodeIfPresent(Bool.self, forKey: .preserveMetadata) ?? true
    }

    var exportOptions: ExportOptions {
        ExportOptions(outputEdge: outputEdge, jpegQuality: jpegQuality, preserveMetadata: preserveMetadata)
    }

    static let defaultsKey = "FilmComputer.lastBatchExportSetup.v1"

    static func loadLast(from defaults: UserDefaults = .standard) -> BatchExportSetup? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(BatchExportSetup.self, from: data)
    }

    func saveAsLast(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

enum BatchExportFailureKind: String, Codable, Equatable {
    case missingOriginal = "Missing original"
    case unavailableStockPack = "Unavailable stock pack"
    case sourceIdentityChanged = "Original file changed"
    case diskFull = "Disk full"
    case permissionDenied = "Folder permission lost"
    case renderFailed = "Export failed"
}

enum BatchExportItemStatus: Equatable {
    case pending
    case running
    case completed
    case skipped(reason: String)
    case cancelled
    case failed(kind: BatchExportFailureKind, message: String)

    var label: String {
        switch self {
        case .pending: return "Queued"
        case .running: return "Exporting…"
        case .completed: return "Completed"
        case .skipped(let r): return "Skipped · \(r)"
        case .cancelled: return "Cancelled (retryable)"
        case .failed(let kind, _): return kind.rawValue
        }
    }

    var isFinished: Bool {
        switch self {
        case .completed, .skipped: return true
        default: return false
        }
    }

    var needsRelink: Bool {
        if case .failed(let kind, _) = self {
            return kind == .missingOriginal || kind == .sourceIdentityChanged
        }
        return false
    }
}

/// Immutable queued snapshot for one frame or named proof.
/// Editing a frame after queuing CANNOT alter this item's frozen edit, decision, or expected source SHA-256.
struct FrozenExportItem: Identifiable, Equatable {
    let id: String
    let frameID: String
    let originalURL: URL
    /// Optional relinked URL provided explicitly by the user during failure recovery.
    var relinkedURL: URL? = nil
    /// SHA-256 digest of the original captured at queue time to catch changed source files.
    let expectedSourceSHA256: String?
    /// Frozen JSON-encoded platform `Edit` captured at queue time.
    let frozenEditData: Data
    /// Frozen JSON-encoded Lab Tech decision captured at queue time.
    let frozenDecisionData: Data?
    let stockName: String
    let outputName: String
    let rollName: String?
    let frameNumber: Int?
    let proofName: String?
    let hasScan: Bool
    let isVirtualStock: Bool
    let variantID: String?
    var status: BatchExportItemStatus = .pending
    var statusDetail: String = ""
    var publishedFiles: [URL] = []

    var effectiveSourceURL: URL { relinkedURL ?? originalURL }
}

/// Safe filename generation, component sanitization, and collision resolution.
enum BatchExportNaming {
    static func sha256Hex(of url: URL) -> String? {
        guard let stream = InputStream(url: url) else { return nil }
        stream.open()
        defer { stream.close() }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read < 0 { return nil }
            if read == 0 { break }
            hasher.update(data: Data(bytes: buffer, count: read))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sanitizeComponent(_ value: String?, fallback: String = "") -> String {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = ""
        var prevDash = false
        for scalar in trimmed.unicodeScalars {
            let isAllowed = (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 90) // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
                || scalar == "_" || scalar == "."
            if isAllowed {
                cleaned.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash {
                cleaned.append("-")
                prevDash = true
            }
        }
        let stripSet = CharacterSet(charactersIn: ".-_")
        cleaned = cleaned.trimmingCharacters(in: stripSet)
        if cleaned.count > 64 {
            cleaned = String(cleaned.prefix(64)).trimmingCharacters(in: stripSet)
        }
        return cleaned.isEmpty ? fallback : cleaned
    }

    static func stem(
        sourceName: String,
        rollName: String?,
        frameNumber: Int?,
        stockName: String,
        outputName: String,
        proofName: String? = nil,
        template: String = "{source}-{stock}-{output}",
        suffix: String = ""
    ) -> String {
        let baseStem = URL(fileURLWithPath: sourceName).deletingPathExtension().lastPathComponent
        let frameToken = frameNumber.map { String(format: "%02d", $0) } ?? sanitizeComponent(baseStem, fallback: "01")
        let tokens: [String: String] = [
            "source": sanitizeComponent(baseStem, fallback: "photo"),
            "roll": sanitizeComponent(rollName, fallback: ""),
            "frame": frameToken,
            "stock": sanitizeComponent(stockName, fallback: "film"),
            "output": sanitizeComponent(outputName, fallback: "print"),
            "proof": sanitizeComponent(proofName, fallback: ""),
        ]
        var raw = template
        for (k, v) in tokens {
            raw = raw.replacingOccurrences(of: "{\(k)}", with: v)
        }
        if let p = proofName, !p.isEmpty, !template.contains("{proof}") {
            let cleanProof = tokens["proof"] ?? ""
            if !cleanProof.isEmpty { raw += "-\(cleanProof)" }
        }
        if !suffix.isEmpty {
            raw += "-\(sanitizeComponent(suffix))"
        }
        return sanitizeComponent(raw, fallback: "export")
    }

    /// Resolve unique, collision-free image + optional sidecar destinations while NEVER overwriting originals.
    static func resolveDestination(
        in directory: URL,
        stem: String,
        fileExtension: String,
        includeRecipe: Bool,
        collisionPolicy: BatchExportCollisionPolicy,
        reserved: inout Set<String>,
        protectedOriginalPaths: Set<String>
    ) -> (imageURL: URL, sidecarURL: URL?)? {
        let fm = FileManager.default
        let dir = directory.standardizedFileURL

        func candidate(_ index: Int) -> (URL, URL?) {
            let name = index == 1 ? "\(stem).\(fileExtension)" : "\(stem)-\(index).\(fileExtension)"
            let img = dir.appendingPathComponent(name).standardizedFileURL
            let side = includeRecipe ? dir.appendingPathComponent(name + ".film.json").standardizedFileURL : nil
            return (img, side)
        }

        func collides(_ img: URL, _ side: URL?) -> Bool {
            if protectedOriginalPaths.contains(img.path) || reserved.contains(img.path) || fm.fileExists(atPath: img.path) {
                return true
            }
            if let s = side,
               protectedOriginalPaths.contains(s.path) || reserved.contains(s.path) || fm.fileExists(atPath: s.path) {
                return true
            }
            return false
        }

        let first = candidate(1)
        if !collides(first.0, first.1) {
            reserved.insert(first.0.path)
            if let s = first.1 { reserved.insert(s.path) }
            return first
        }
        if collisionPolicy == .skip { return nil }

        var n = 2
        while true {
            let next = candidate(n)
            if !collides(next.0, next.1) {
                reserved.insert(next.0.path)
                if let s = next.1 { reserved.insert(s.path) }
                return next
            }
            n += 1
        }
    }

    /// Preview all resolved filenames for a batch before queuing/starting.
    static func previewNames(
        for items: [FrozenExportItem],
        in directory: URL,
        setup: BatchExportSetup
    ) -> [String: [String]] {
        var reserved = Set<String>()
        let originals = Set(items.map { $0.effectiveSourceURL.standardizedFileURL.path })
        var map: [String: [String]] = [:]
        for item in items {
            let suffixes: [String] = (setup.includeUnadjustedPair && item.hasScan) ? ["unadjusted", "finished"] : [""]
            var names: [String] = []
            for suf in suffixes {
                let s = stem(
                    sourceName: item.effectiveSourceURL.lastPathComponent,
                    rollName: item.rollName,
                    frameNumber: item.frameNumber,
                    stockName: item.stockName,
                    outputName: item.outputName,
                    proofName: item.proofName,
                    template: setup.namingTemplate,
                    suffix: suf
                )
                if let resolved = resolveDestination(
                    in: directory, stem: s, fileExtension: setup.format.fileExtension,
                    includeRecipe: setup.includeRecipes, collisionPolicy: setup.collisionPolicy,
                    reserved: &reserved, protectedOriginalPaths: originals
                ) {
                    names.append(resolved.imageURL.lastPathComponent)
                } else {
                    names.append("(Skip existing: \(s).\(setup.format.fileExtension))")
                }
            }
            map[item.id] = names
        }
        return map
    }

    static func classifyError(_ error: Error) -> (BatchExportFailureKind, String) {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
                return (.missingOriginal, error.localizedDescription)
            case NSFileWriteOutOfSpaceError:
                return (.diskFull, "Destination volume is out of disk space.")
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return (.permissionDenied, "Folder access permission was denied or lost.")
            default: break
            }
        }
        if ns.domain == NSPOSIXErrorDomain {
            if ns.code == Int(ENOSPC) { return (.diskFull, "Destination volume is out of disk space.") }
            if ns.code == Int(EACCES) || ns.code == Int(EPERM) || ns.code == Int(EROFS) {
                return (.permissionDenied, "Folder access permission was denied or lost.")
            }
            if ns.code == Int(ENOENT) { return (.missingOriginal, error.localizedDescription) }
        }
        let msg = error.localizedDescription
        if msg.contains("SOURCE_IDENTITY_CHANGED") {
            return (.sourceIdentityChanged, msg.replacingOccurrences(of: "SOURCE_IDENTITY_CHANGED:", with: "").trimmingCharacters(in: .whitespaces))
        }
        if msg.contains("UNAVAILABLE_STOCK_PACK") || msg.localizedCaseInsensitiveContains("variant pack") {
            return (.unavailableStockPack, msg.replacingOccurrences(of: "UNAVAILABLE_STOCK_PACK:", with: "").trimmingCharacters(in: .whitespaces))
        }
        return (.renderFailed, msg)
    }
}

/// Atomic temp-file write + validation + publish helper shared across Mac & iPad.
enum BatchExportAtomicPublisher {
    static func tempURL(for finalURL: URL, token: String = String(UUID().uuidString.prefix(8))) -> URL {
        finalURL.deletingLastPathComponent()
            .appendingPathComponent(".fc-tmp-\(token)-\(finalURL.lastPathComponent)")
    }

    /// Validate temporary image (+ optional sidecar) and publish them atomically, cleaning temps on any error.
    static func validateAndPublish(
        tempImage: URL,
        finalImage: URL,
        tempSidecar: URL?,
        finalSidecar: URL?,
        includeRecipe: Bool
    ) throws {
        let fm = FileManager.default
        defer {
            if fm.fileExists(atPath: tempImage.path) { try? fm.removeItem(at: tempImage) }
            if let ts = tempSidecar, fm.fileExists(atPath: ts.path) { try? fm.removeItem(at: ts) }
        }
        guard fm.fileExists(atPath: tempImage.path),
              let attrs = try? fm.attributesOfItem(atPath: tempImage.path),
              let size = attrs[.size] as? NSNumber, size.intValue > 0 else {
            throw NSError(domain: "FilmComputer.BatchExport", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Rendered image temp file is missing or empty."])
        }
        if includeRecipe {
            guard let ts = tempSidecar, let _ = finalSidecar,
                  fm.fileExists(atPath: ts.path),
                  let data = try? Data(contentsOf: ts), !data.isEmpty,
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                throw NSError(domain: "FilmComputer.BatchExport", code: 2,
                              userInfo: [NSLocalizedDescriptionKey: "Requested recipe sidecar temp file is missing or invalid."])
            }
        }
        try fm.moveItem(at: tempImage, to: finalImage)
        if includeRecipe, let ts = tempSidecar, let fs = finalSidecar {
            do {
                try fm.moveItem(at: ts, to: fs)
            } catch {
                // Roll back image move if sidecar publish failed so pairs never ship half-written
                try? fm.removeItem(at: finalImage)
                throw error
            }
        }
    }
}
