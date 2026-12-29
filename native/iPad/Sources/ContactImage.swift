import SwiftUI

// One replaceable proof per original. Neither cache entries nor their absence
// are part of the user's library. Regenerate after a film or recipe change.
actor ContactCache {
    static let shared = ContactCache()
    private let room = Darkroom(gallery: true)
    private let folder = Session.testing ? Frame.root.appendingPathComponent("Proofs")
        : URL.cachesDirectory.appendingPathComponent("ContactSheet-v1")
    private let memory: NSCache<NSString, MemoryEntry> = {
        let c = NSCache<NSString, MemoryEntry>()
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()
    private let ephemeralMemory: NSCache<NSString, MemoryEntry> = {
        let c = NSCache<NSString, MemoryEntry>()
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()

    private final class MemoryEntry {
        let edit: Edit
        let revision: String
        let image: CGImage
        init(edit: Edit, revision: String, image: CGImage) {
            self.edit = edit
            self.revision = revision
            self.image = image
        }
    }

    private struct Proof: Codable {
        let edit: Edit
        let revision: String
        let jpeg: Data
    }

    func remove(_ frame: Frame) {
        memory.removeObject(forKey: frame.id as NSString)
        ephemeralMemory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(frame.id))
    }

    func discard() async {
        memory.removeAllObjects()
        ephemeralMemory.removeAllObjects()
        await room.discard()
    }

    /// Renders a transient contact thumbnail (used by Hold Bypass and Batch Preview before/after tiles)
    /// without overwriting the persisted single-proof slot on disk.
    func ephemeralImage(_ frame: Frame, edit: Edit) async throws -> CGImage {
        try Task.checkCancellation()
        let key = PrintKey(frame, edit, .proof).edit
        let scanSuffix = key.activeScan != nil ? "|" + Catalog.shared.scanImplementation : ""
        let revision = key.revision(frame.stocks[key.index]) + Catalog.shared.inputVersion + scanSuffix
        let cacheKey = "\(frame.id)|\(key.hashValue)|\(revision)" as NSString
        if let cached = ephemeralMemory.object(forKey: cacheKey),
           cached.edit == key, cached.revision == revision {
            return cached.image
        }
        let proof = try await room.contactPrint(frame, key)
        try Task.checkCancellation()
        ephemeralMemory.setObject(MemoryEntry(edit: key, revision: revision, image: proof),
                                  forKey: cacheKey, cost: proof.bytesPerRow * proof.height)
        return proof
    }

    func image(_ frame: Frame, edit: Edit) async throws -> CGImage {
        try Task.checkCancellation()
        let url = folder.appendingPathComponent(frame.id)
        let key = PrintKey(frame, edit, .proof).edit
        let scanSuffix = key.activeScan != nil ? "|" + Catalog.shared.scanImplementation : ""
        let revision = key.revision(frame.stocks[key.index]) + Catalog.shared.inputVersion + scanSuffix
        if let cached = memory.object(forKey: frame.id as NSString),
           cached.edit == key, cached.revision == revision {
            return cached.image
        }
        if let proof: CGImage = autoreleasepool(invoking: {
            guard let data = try? Data(contentsOf: url),
                  let saved = try? PropertyListDecoder().decode(Proof.self, from: data),
                  saved.edit == key, saved.revision == revision else { return nil }
            return UIImage(data: saved.jpeg)?.cgImage
        }) {
            memory.setObject(MemoryEntry(edit: key, revision: revision, image: proof),
                             forKey: frame.id as NSString, cost: proof.bytesPerRow * proof.height)
            return proof
        }
        let proof: CGImage
        if let warm = try await Darkroom.shared.warmContactPrint(frame, key) {
            proof = warm
        } else {
            proof = try await room.contactPrint(frame, key)
        }
        try Task.checkCancellation()
        memory.setObject(MemoryEntry(edit: key, revision: revision, image: proof),
                         forKey: frame.id as NSString, cost: proof.bytesPerRow * proof.height)
        autoreleasepool {
            if let bytes = UIImage(cgImage: proof).jpegData(compressionQuality: 0.9) {
                let item = Proof(edit: key, revision: revision, jpeg: bytes)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? PropertyListEncoder().encode(item).write(to: url, options: .atomic)
            }
        }
        return proof
    }
}

struct ContactImage: View {
    let session: Session
    var fill = false
    var bypassScan = false
    var editOverride: Edit? = nil
    @State private var image: CGImage?
    @State private var failed = false

    private var effectiveEdit: Edit {
        if let editOverride { return editOverride }
        if bypassScan { return session.edit.withScanBypassed }
        return session.edit
    }

    private var useEphemeral: Bool {
        editOverride != nil || (bypassScan && session.edit.activeScan != nil)
    }

    var body: some View {
        let edit = effectiveEdit
        GeometryReader { geo in
            ZStack {
                Color(white: 0.095)
                if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Color.white.opacity(0.6))
                } else { ProgressView().controlSize(.small) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: PrintKey(session.frame, edit, .proof), priority: .utility) {
            failed = false
            do {
                let proof: CGImage
                if useEphemeral {
                    proof = try await ContactCache.shared.ephemeralImage(session.frame, edit: edit)
                } else {
                    proof = try await ContactCache.shared.image(session.frame, edit: edit)
                }
                try Task.checkCancellation()
                image = proof
            } catch is CancellationError {
            } catch { failed = true; image = nil }
        }
        .onDisappear { image = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
