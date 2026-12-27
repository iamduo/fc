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
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(frame.id))
    }

    func discard() async {
        memory.removeAllObjects()
        await room.discard()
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
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(white: 0.095)
                if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Color.silver)
                } else { ProgressView().controlSize(.small) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: PrintKey(session.frame, session.edit, .proof), priority: .utility) {
            failed = false
            do {
                let proof = try await ContactCache.shared.image(session.frame, edit: session.edit)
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
