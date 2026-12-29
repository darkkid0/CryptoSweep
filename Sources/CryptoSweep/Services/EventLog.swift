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
    var isPersistent: Bool { persistToFile }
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

    private static func ensureSecureDirectory(_ dir: URL) -> Bool {
        var st = stat()
        if lstat(dir.path, &st) == 0 {
            // Never follow or write through a symlink directory.
            guard (st.st_mode & S_IFMT) == S_IFDIR else { return false }
            _ = chmod(dir.path, 0o700)
            return true
        }
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            if lstat(dir.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR {
                _ = chmod(dir.path, 0o700)
                return true
            }
            return false
        } catch {
            return false
        }
    }

    private static func openRegularNoFollow(_ path: String, flags: Int32, mode: mode_t = 0o600) -> Int32 {
        let fd = open(path, flags | O_NOFOLLOW, mode)
        guard fd >= 0 else { return -1 }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            return -1
        }
        return fd
    }

    /// Serializes cross-process log appends, rotations, and clears using a dedicated sibling lockfile
    /// so inode replacement during rotation or clear can never split locks across processes.
    @discardableResult
    private func withFileLock<T>(_ body: () -> T) -> T? {
        let dir = url.deletingLastPathComponent()
        guard Self.ensureSecureDirectory(dir) else { return nil }
        let lockFD = Self.openRegularNoFollow(lockURL.path, flags: O_RDWR | O_CREAT, mode: 0o600)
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
                    var rotStat = stat()
                    if lstat(rotatedURL.path, &rotStat) == 0 && (rotStat.st_mode & S_IFMT) == S_IFREG {
                        try? FileManager.default.removeItem(at: rotatedURL)
                    }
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

    private func readBoundedLogData() -> Data? {
        let fd = Self.openRegularNoFollow(url.path, flags: O_RDONLY, mode: 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let maxRead = maxFileBytes * 2
        let fileSize = Int(max(0, st.st_size))
        if fileSize == 0 { return Data() }
        if fileSize > maxRead {
            _ = lseek(fd, off_t(fileSize - maxRead), SEEK_SET)
        }
        let targetLen = min(fileSize, maxRead)
        var out = Data()
        out.reserveCapacity(targetLen)
        var buf = [UInt8](repeating: 0, count: 16_384)
        while out.count < targetLen {
            let want = min(buf.count, targetLen - out.count)
            let n = buf.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress, want)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            out.append(contentsOf: buf[0..<n])
        }
        // When seeking mid-file, discard the leading partial line (which may also start mid-UTF-8
        // multibyte Chinese sequence) so decoding always starts cleanly on a newline boundary.
        if fileSize > maxRead {
            if let nl = out.firstIndex(of: 0x0A) {
                out = out.subdata(in: (nl + 1)..<out.endIndex)
            } else {
                out.removeAll()
            }
        }
        return out
    }

    private func loadInitialTail() {
        queue.sync {
            var st = stat()
            guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return }
            let data: Data? = withFileLock {
                readBoundedLogData()
            } ?? readBoundedLogData()
            guard let data, !data.isEmpty else { return }
            let content = String(decoding: data, as: UTF8.self)
            guard !content.isEmpty else { return }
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
            var activeFD = Self.openRegularNoFollow(url.path, flags: O_WRONLY | O_CREAT | O_APPEND, mode: 0o600)
            guard activeFD >= 0 else { return }
            fchmod(activeFD, 0o600)
            defer { close(activeFD) }

            // Rotate under the dedicated sibling lock when the file exceeds `maxFileBytes`.
            var st = stat()
            if fstat(activeFD, &st) == 0 && Int(st.st_size) > maxFileBytes {
                let oldURL = rotatedURL
                var oldSt = stat()
                if lstat(oldURL.path, &oldSt) != 0 || (oldSt.st_mode & S_IFMT) == S_IFREG {
                    try? FileManager.default.removeItem(at: oldURL)
                    if rename(url.path, oldURL.path) == 0 {
                        let newFD = Self.openRegularNoFollow(url.path, flags: O_WRONLY | O_CREAT | O_APPEND, mode: 0o600)
                        if newFD >= 0 {
                            fchmod(newFD, 0o600)
                            close(activeFD)
                            activeFD = newFD
                        }
                    }
                }
            }

            lineData.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var written = 0
                while written < rawBuf.count {
                    let n = Darwin.write(activeFD, base.advanced(by: written), rawBuf.count - written)
                    if n <= 0 {
                        if n < 0 && errno == EINTR { continue }
                        break
                    }
                    written += n
                }
            }
        }
    }
}