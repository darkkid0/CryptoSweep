import Foundation

/// Append-only event log with an in-memory ring buffer for the UI.
final class EventLog {
    struct Event: Identifiable {
        let id = UUID()
        let time: Date
        let level: String // info | warn | error | sweep
        let message: String
    }

    private var ring: [Event] = []
    private let url: URL
    private let persistToFile: Bool
    private let maxMemory = 200
    private let maxFileBytes = 512 * 1024
    private let queue = DispatchQueue(label: "cryptosweep.eventlog")
    private let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    init(url: URL = AppConfig.eventsLogURL, persistToFile: Bool = true) {
        self.url = url
        self.persistToFile = persistToFile
    }

    func log(_ level: String, _ message: String) {
        let event = Event(time: Date(), level: level, message: message)
        queue.async { [weak self] in
            guard let self else { return }
            self.ring.insert(event, at: 0)
            if self.ring.count > self.maxMemory {
                self.ring.removeLast(self.ring.count - self.maxMemory)
            }
            if self.persistToFile {
                self.appendToFile(event)
            }
        }
    }

    func snapshot() -> [Event] {
        queue.sync { ring }
    }

    func clear() {
        queue.sync {
            ring.removeAll()
            if persistToFile {
                try? SecureFile.writeAtomic(Data(), to: url)
            }
        }
    }

    func exportText() -> String {
        let items = snapshot().reversed()
        return items.map { event in
            "[\(timestampFormatter.string(from: event.time))] [\(event.level)] \(event.message)"
        }.joined(separator: "\n") + (items.isEmpty ? "" : "\n")
    }

    private func appendToFile(_ event: Event) {
        // Rotate when the file grows too large (keep one generation).
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int, size > maxFileBytes {
            let oldURL = url.deletingPathExtension().appendingPathExtension("log.old")
            try? FileManager.default.removeItem(at: oldURL)
            try? FileManager.default.moveItem(at: url, to: oldURL)
        }
        let line = "[\(timestampFormatter.string(from: event.time))] [\(event.level)] \(event.message)\n"
        guard let lineData = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: lineData)
        } else {
            try? SecureFile.writeAtomic(lineData, to: url)
        }
    }
}