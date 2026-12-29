import Foundation

/// Build one frame's full grid of native exports. File components are the zero-based
/// indices of stock, film exposure, print output and digital exposure, in that order.
@main struct Generate {
    static let stocks = ["portra400", "ektar100", "cinestill800t"]
    static let stops: [Double] = [-1, -0.5, 0, 0.5, 1]
    static let papers = ["endura", "crystal_archive", "kodak_2383", "lab_scan_m"]
    static let finishes: [Double] = [-0.5, 0, 0.5]

    static func request(_ source: URL, _ target: URL) -> Object {
        ["mode": "export", "source": source.path, "target": target.path,
         "output_edge": 1200, "jpeg_quality": 88, "preserve_metadata": false,
         "accelerated": true, "sidecar": true]
    }

    static func generate(_ source: URL, in folder: URL) throws {
        let engine = NativeMacEngine()
        for (s, stock) in stocks.enumerated() {
            for (v, ev) in stops.enumerated() {
                for (o, paper) in papers.enumerated() {
                    for (f, finish) in finishes.enumerated() {
                        try autoreleasepool {
                            var edit = Edit(assist: false, negative_stock: stock)
                            edit.paper = paper
                            edit.manual["film_ev"] = ev
                            if finish != 0 { edit.storeScan(ScanFinish(exposure: finish)) }

                            let target = folder.appendingPathComponent("\(s)-\(v)-\(o)-\(f).jpg")
                            var payload = request(source, target)
                            payload["settings"] = edit.json
                            let (meta, _) = try engine.call(payload)
                            guard (meta["resolved"] as? Object)?["film_ev"] as? Double == ev,
                                  meta["scan_active"] as? Bool == (finish != 0),
                                  meta["scan_output"] as? String == paper else {
                                throw Problem("Unexpected settings for \(target.lastPathComponent)")
                            }
                        }
                    }
                }
            }
        }
    }

    /// Replay a non-default film, print output and Finish using a fresh engine.
    static func checkReplay(_ source: URL, in folder: URL) throws {
        let original = folder.appendingPathComponent("2-3-2-0.jpg")
        let sidecar = original.appendingPathExtension("film.json")
        let engine = NativeMacEngine()
        let (loaded, _) = try engine.call([
            "mode": "load", "source": source.path, "recipe": sidecar.path
        ])
        guard let settings = loaded["settings"] as? Object,
              let frozen = loaded["frozen"] as? Object else {
            throw Problem("Could not load \(sidecar.lastPathComponent)")
        }
        let temporary = folder.appendingPathComponent(".replay-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: temporary) }
        var payload = request(source, temporary)
        payload["settings"] = settings
        payload["frozen"] = frozen
        payload["sidecar"] = false
        _ = try engine.call(payload)
        guard try Data(contentsOf: temporary) == Data(contentsOf: original) else {
            throw Problem("Recipe replay changed \(original.lastPathComponent)")
        }
        print("Verified replay for \(source.lastPathComponent)")
    }

    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 || (args.count == 4 && args[3] == "--check-only") else {
            throw Problem("Usage: Generate input.png output-directory [--check-only]")
        }
        let source = URL(fileURLWithPath: args[1])
        let directory = URL(fileURLWithPath: args[2], isDirectory: true)
        if args.count == 3 { try generate(source, in: directory) }
        try checkReplay(source, in: directory)
    }
}
