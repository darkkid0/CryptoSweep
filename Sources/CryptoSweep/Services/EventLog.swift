import Foundation

/// Append-only event log with an in-memory ring buffer for the UI.
/// Thread-safe (all formatter and ring access serialized on `queue`) and multi-process safe (`flock`).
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
    /// Accessed EXCLUSIVELY on `queue` (`DateFormatter` is not thread-safe).
    private let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    init(url: URL = AppConfig.eventsLogURL, persistToFile: Bool = true) {
        self.url = url
        self.persistToFile = persistToFile
        if persistToFile {
            loadInitialTail()
        }
    }

    private static func sanitizeField(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    func log(_ level: String, _ message: String) {
        let cleanLevel = Self.sanitizeField(level)
        let cleanMessage = Self.sanitizeField(message)
        let event = Event(time: Date(), level: cleanLevel, message: cleanMessage)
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

    /// Blocks until all previously enqueued log writes have completed.
    func flush() {
        queue.sync {}
    }

    func snapshot() -> [Event] {
        queue.sync { ring }
    }

    private var rotatedURL: URL {
        url.deletingPathExtension().appendingPathExtension("log.old")
    }

    private var lockURL: URL {
        url.appendingPathExtension("lock")
    }

    /// Serializes cross-process log appends, rotations, and clears using a dedicated sibling lockfile
    /// so inode replacement during rotation or clear can never split locks across processes.
    @discardableResult
    private func withFileLock<T>(_ body: () -> T) -> T? {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockFD = open(lockURL.path, O_RDWR | O_CREAT, 0o600)
        guard lockFD >= 0 else { return nil }
        fchmod(lockFD, 0o600)
        while flock(lockFD, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            close(lockFD)
            return nil
        }
        defer {
            _ = flock(lockFD, LOCK_UN)
            close(lockFD)
        }
        return body()
    }

    func clear() {
        queue.sync {
            ring.removeAll()
            if persistToFile {
                withFileLock {
                    try? FileManager.default.removeItem(at: rotatedURL)
                    try? SecureFile.writeAtomic(Data(), to: url)
                }
            }
        }
    }

    func exportText() -> String {
        queue.sync {
            let items = ring.reversed()
            return items.map { event in
                "[\(timestampFormatter.string(from: event.time))] [\(event.level)] \(event.message)"
            }.joined(separator: "\n") + (items.isEmpty ? "" : "\n")
        }
    }

    private func loadInitialTail() {
        queue.sync {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let data: Data? = withFileLock {
                try? Data(contentsOf: url)
            } ?? (try? Data(contentsOf: url))
            guard let data,
                  let content = String(data: data, encoding: .utf8),
                  !content.isEmpty else { return }
            let lines = content.split(separator: "\n", omittingEmptySubsequences: true)
            let tail = lines.suffix(maxMemory)
            var loaded: [Event] = []
            loaded.reserveCapacity(tail.count)
            for rawLine in tail.reversed() {
                let line = String(rawLine)
                // Expected format: [yyyy-MM-dd HH:mm:ss] [level] message
                if line.hasPrefix("["),
                   let closeTime = line.firstIndex(of: "]") {
                    let timeStr = String(line[line.index(after: line.startIndex)..<closeTime])
                    let restAfterTime = line[line.index(after: closeTime)...].drop(while: { $0 == " " })
                    if restAfterTime.hasPrefix("["),
                       let closeLevel = restAfterTime.firstIndex(of: "]") {
                        let level = String(restAfterTime[restAfterTime.index(after: restAfterTime.startIndex)..<closeLevel])
                        let msg = String(restAfterTime[restAfterTime.index(after: closeLevel)...].drop(while: { $0 == " " }))
                        let date = timestampFormatter.date(from: timeStr) ?? Date()
                        loaded.append(Event(time: date, level: level, message: msg))
                        continue
                    }
                }
                loaded.append(Event(time: Date(), level: "info", message: line))
            }
            ring = loaded
        }
    }

    private func appendToFile(_ event: Event) {
        let line = "[\(timestampFormatter.string(from: event.time))] [\(event.level)] \(event.message)\n"
        guard let lineData = line.data(using: .utf8) else { return }

        withFileLock {
            var activeFD = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            guard activeFD >= 0 else { return }
            fchmod(activeFD, 0o600)
            defer { close(activeFD) }

            // Rotate under the dedicated sibling lock when the file exceeds `maxFileBytes`.
            var st = stat()
            if fstat(activeFD, &st) == 0 && Int(st.st_size) > maxFileBytes {
                let oldURL = rotatedURL
                try? FileManager.default.removeItem(at: oldURL)
                if rename(url.path, oldURL.path) == 0 {
                    let newFD = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
                    if newFD >= 0 {
                        fchmod(newFD, 0o600)
                        close(activeFD)
                        activeFD = newFD
                    }
                }
            }

            lineData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var written = 0
                while written < rawBuf.count {
                    let n = Darwin.write(activeFD, base.advanced(by: written), rawBuf.count - written)
                    if n < 0 {
                        if errno == EINTR { continue }
                        break
                    }
                    written += n
                }
            }
        }
    }
}