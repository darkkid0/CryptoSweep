import Foundation
import CryptoKit
import Darwin

// MARK: - SemVer 2.0.0

struct SemVer: Comparable, Equatable, Hashable, CustomStringConvertible, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    var isPrerelease: Bool { !prerelease.isEmpty }

    var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? core : "\(core)-\(prerelease.joined(separator: "."))"
    }

    init?(string raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        guard !s.isEmpty else { return nil }
        // Strip optional +build metadata per SemVer 2.0.0.
        if let plusIdx = s.firstIndex(of: "+") {
            s = String(s[..<plusIdx])
        }
        let corePart: String
        let prePart: String?
        if let dashIdx = s.firstIndex(of: "-") {
            corePart = String(s[..<dashIdx])
            prePart = String(s[s.index(after: dashIdx)...])
        } else {
            corePart = s
            prePart = nil
        }

        let nums = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard nums.count == 3 else { return nil }
        guard let maj = Self.parseNonNegativeASCIIInt(nums[0]),
              let min = Self.parseNonNegativeASCIIInt(nums[1]),
              let pat = Self.parseNonNegativeASCIIInt(nums[2]) else {
            return nil
        }

        var preSegments: [String] = []
        if let prePart {
            guard !prePart.isEmpty else { return nil }
            let segs = prePart.split(separator: ".", omittingEmptySubsequences: false)
            for seg in segs {
                guard !seg.isEmpty,
                      seg.unicodeScalars.allSatisfy({
                          (48...57).contains($0.value) ||
                          (65...90).contains($0.value) ||
                          (97...122).contains($0.value) ||
                          $0.value == 45
                      }) else {
                    return nil
                }
                preSegments.append(String(seg))
            }
        }

        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = preSegments
    }

    private static func parseNonNegativeASCIIInt(_ sub: Substring) -> Int? {
        guard !sub.isEmpty, sub.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        guard let val = Int(sub), val >= 0 else { return nil }
        return val
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false } // release > prerelease
        if rhs.prerelease.isEmpty { return true }
        let count = min(lhs.prerelease.count, rhs.prerelease.count)
        for i in 0..<count {
            let a = lhs.prerelease[i]
            let b = rhs.prerelease[i]
            if a == b { continue }
            let aNum = parseNonNegativeASCIIInt(Substring(a))
            let bNum = parseNonNegativeASCIIInt(Substring(b))
            switch (aNum, bNum) {
            case (let x?, let y?): return x < y
            case (_?, nil): return true   // numeric < alphanumeric
            case (nil, _?): return false
            case (nil, nil): return a < b
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

// MARK: - GitHub Release Updater (Verified + Atomic Swap + Zero-Garbage Cleanup)

enum UpdateService {
    static let repoOwner = "darkkid0"
    static let repoName = "CryptoSweep"
    static let expectedBundleIdentifier = "local.cryptosweep.app"
    static let expectedExecutableName = "cryptosweep"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    static let autoCheckIntervalSeconds: TimeInterval = 12 * 3600
    static let maxArchiveBytes: Int64 = 150 * 1024 * 1024 // 150 MB hard cap
    static let maxChecksumsBytes: Int = 64 * 1024         // 64 KB hard cap
    static let stageDirPrefix = "cryptosweep-update-"
    static let siblingStagePrefix = ".CryptoSweep.staging-"
    static let backupAppPrefix = ".CryptoSweep.old-"
    static let ownerPIDFilename = ".owner.pid"

    private static let allowedGitHubHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    struct ReleaseInfo: Equatable, Sendable {
        let tagName: String
        let version: SemVer
        let title: String
        let releaseNotes: String
        let publishedAt: String
        let htmlURL: URL
        let zipAssetName: String?
        let zipDownloadURL: URL?
        let zipSizeBytes: Int64
        let checksumsDownloadURL: URL?

        var canOneClickInstall: Bool {
            zipAssetName != nil && zipDownloadURL != nil && checksumsDownloadURL != nil
        }
    }

    enum CheckOutcome: Equatable, Sendable {
        case updateAvailable(ReleaseInfo)
        case upToDate(latestTag: String)
    }

    enum InstallEligibility: Equatable, Sendable {
        case eligible(appURL: URL)
        case ineligible(reason: LocalizedMessage)
    }

    enum UpdateState: Equatable {
        case idle
        case checking
        case upToDate(Date)
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, progress: Double)
        case verifying(ReleaseInfo)
        case installing(ReleaseInfo)
        case failed(LocalizedMessage, canRetryInstall: Bool)

        var isBusy: Bool {
            switch self {
            case .checking, .downloading, .verifying, .installing: return true
            default: return false
            }
        }
    }

    enum StagePhase: Sendable {
        case verifying
    }

    struct StagedUpdate: Sendable {
        let stageDir: URL
        let stagedAppURL: URL
        let release: ReleaseInfo
    }

    enum UpdateError: LocalizedError {
        case invalidCurrentVersion(String)
        case invalidReleasePayload(String)
        case disallowedURL(String)
        case httpError(Int, String)
        case missingInstallAssets
        case checksumMissing(String)
        case checksumMismatch(expected: String, actual: String)
        case archiveTooLarge(Int64)
        case extractionFailed(String)
        case verificationFailed(String)
        case ineligibleTarget(LocalizedMessage)
        case swapLaunchFailed(String)

        var localizedMessage: LocalizedMessage {
            switch self {
            case .invalidCurrentVersion(let v):
                return LocalizedMessage("update.error.invalid_version", v)
            case .invalidReleasePayload(let detail):
                return LocalizedMessage("update.error.invalid_payload", detail)
            case .disallowedURL(let host):
                return LocalizedMessage("update.error.disallowed_host", host)
            case .httpError(let code, let detail):
                return LocalizedMessage("update.error.http", code, detail)
            case .missingInstallAssets:
                return LocalizedMessage("update.error.missing_assets")
            case .checksumMissing(let name):
                return LocalizedMessage("update.error.checksum_missing", name)
            case .checksumMismatch:
                return LocalizedMessage("update.error.checksum_mismatch")
            case .archiveTooLarge:
                return LocalizedMessage("update.error.archive_too_large")
            case .extractionFailed(let detail):
                return LocalizedMessage("update.error.extract_failed", detail)
            case .verificationFailed(let detail):
                return LocalizedMessage("update.error.verify_failed", detail)
            case .ineligibleTarget(let reason):
                return reason
            case .swapLaunchFailed(let detail):
                return LocalizedMessage("update.error.swap_failed", detail)
            }
        }

        var errorDescription: String? { localizedMessage.text }
    }

    static func localizedMessage(for error: Error) -> LocalizedMessage {
        if let updateErr = error as? UpdateError {
            return updateErr.localizedMessage
        }
        return LocalizedMessage(raw: error.localizedDescription)
    }

    // MARK: - URL & Checksum Validation

    /// Strictly allows HTTPS URLs on official GitHub release hosts with no embedded userinfo or non-443 port.
    static func isAllowedGitHubURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              allowedGitHubHosts.contains(host) else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        return true
    }

    /// Parses `shasum -a 256` output (`<64-hex>  <filename>` or `<64-hex> *<filename>`) for `expectedFilename`.
    static func parseSHA256Sums(_ text: String, expectedFilename: String) -> String? {
        let targetName = expectedFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetName.isEmpty, !targetName.contains("/"), !targetName.contains("..") else { return nil }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hash = String(parts[0]).lowercased()
            guard hash.count == 64,
                  hash.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (97...102).contains($0.value) }) else {
                continue
            }
            var filePart = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if filePart.hasPrefix("*") {
                filePart.removeFirst()
            }
            if filePart.hasPrefix("./") {
                filePart.removeFirst(2)
            }
            if filePart == targetName {
                return hash
            }
        }
        return nil
    }

    private static func constantTimeEqualASCII(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }

    // MARK: - Install Target Eligibility

    /// Verifies that the currently running bundle is a real, user-owned, writable `.app` suitable for atomic replacement
    /// and guaranteed zero-garbage removal of the old bundle backup.
    static func evaluateInstallTarget(bundleURL: URL = Bundle.main.bundleURL) -> InstallEligibility {
        let path = bundleURL.path
        guard bundleURL.pathExtension == "app" else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.not_app_bundle"))
        }
        if path.contains("/AppTranslocation/") {
            return .ineligible(reason: LocalizedMessage("update.ineligible.translocated"))
        }
        if path.hasPrefix("/Volumes/") {
            return .ineligible(reason: LocalizedMessage("update.ineligible.readonly_volume"))
        }
        if path.contains("/.build/") {
            return .ineligible(reason: LocalizedMessage("update.ineligible.dev_build"))
        }
        let myUID = getuid()
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.symlink_or_missing"))
        }
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        var contentsSt = stat()
        guard lstat(contentsURL.path, &contentsSt) == 0, (contentsSt.st_mode & S_IFMT) == S_IFDIR else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.not_app_bundle"))
        }
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        var macOSSt = stat()
        guard lstat(macOSURL.path, &macOSSt) == 0, (macOSSt.st_mode & S_IFMT) == S_IFDIR else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.not_app_bundle"))
        }
        let execURL = macOSURL.appendingPathComponent(expectedExecutableName)
        var execSt = stat()
        guard lstat(execURL.path, &execSt) == 0,
              (execSt.st_mode & S_IFMT) == S_IFREG,
              FileManager.default.isExecutableFile(atPath: execURL.path) else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.not_app_bundle"))
        }
        let parentURL = bundleURL.deletingLastPathComponent()
        var fs = statfs()
        if statfs(parentURL.path, &fs) == 0 && (Int32(fs.f_flags) & MNT_RDONLY) != 0 {
            return .ineligible(reason: LocalizedMessage("update.ineligible.readonly_volume"))
        }
        guard access(parentURL.path, W_OK) == 0 else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.no_write_permission", parentURL.path))
        }
        // Require user ownership & write permission on the bundle and every inner directory so
        // moving and immediately deleting `.CryptoSweep.old-*.app` never fails with EACCES/EPERM or leaves orphans.
        guard st.st_uid == myUID,
              contentsSt.st_uid == myUID,
              macOSSt.st_uid == myUID,
              access(path, W_OK) == 0,
              access(contentsURL.path, W_OK) == 0,
              access(macOSURL.path, W_OK) == 0,
              allSubdirectoriesUserWritable(at: bundleURL, uid: myUID) else {
            return .ineligible(reason: LocalizedMessage("update.ineligible.no_write_permission", path))
        }
        return .eligible(appURL: bundleURL)
    }

    /// Zero-copy, bounds-safe extraction of `dirent.d_name` using `d_namlen`, `d_reclen`, and struct offset
    /// (avoids both by-value 1,024-byte tuple copies that over-read past `DIR.dd_buf` and `MAXNAMLEN`
    /// 255-byte truncation of valid >255-byte UTF-8 APFS/HFS+ filenames on 64-bit `ino_t` macOS).
    private static func direntName(_ entryPtr: UnsafeMutablePointer<dirent>) -> String {
        let nameOffset = MemoryLayout<dirent>.offset(of: \.d_name)!
        let maxRecordNameLen = max(0, Int(entryPtr.pointee.d_reclen) - nameOffset)
        let nameLen = min(Int(entryPtr.pointee.d_namlen), min(maxRecordNameLen, Int(MAXPATHLEN) - 1))
        let base = UnsafeRawPointer(entryPtr).advanced(by: nameOffset)
        let bytes = UnsafeRawBufferPointer(start: base, count: nameLen)
        return String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
    }

    /// Bounded non-following `lstat` walk verifying every subdirectory inside `rootDir` is owned by `uid`
    /// and writable (`W_OK`), guaranteeing `rm -rf "$BACKUP_APP"` can cleanly delete the replaced bundle.
    private static func allSubdirectoriesUserWritable(at rootDir: URL, uid: uid_t) -> Bool {
        var visited = 0
        let maxEntries = 4096
        func walk(_ dirURL: URL, depth: Int) -> Bool {
            guard depth <= 32 else { return false }
            guard let dirPtr = opendir(dirURL.path) else { return false }
            defer { closedir(dirPtr) }
            while let entryPtr = readdir(dirPtr) {
                let name = direntName(entryPtr)
                if name == "." || name == ".." { continue }
                visited += 1
                if visited > maxEntries { return false }
                let childURL = dirURL.appendingPathComponent(name)
                var cst = stat()
                guard lstat(childURL.path, &cst) == 0 else { return false }
                if (cst.st_mode & S_IFMT) == S_IFDIR {
                    guard cst.st_uid == uid, access(childURL.path, W_OK) == 0 else {
                        return false
                    }
                    if !walk(childURL, depth: depth + 1) {
                        return false
                    }
                }
            }
            return true
        }
        return walk(rootDir, depth: 0)
    }

    // MARK: - Strict Redirect-Guarded URLSession

    private final class GitHubRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard let url = request.url, UpdateService.isAllowedGitHubURL(url) else {
                completionHandler(nil)
                return
            }
            var sanitized = URLRequest(url: url)
            sanitized.httpMethod = request.httpMethod ?? "GET"
            sanitized.timeoutInterval = request.timeoutInterval
            if let ua = request.value(forHTTPHeaderField: "User-Agent") {
                sanitized.setValue(ua, forHTTPHeaderField: "User-Agent")
            }
            completionHandler(sanitized)
        }
    }

    private static func makeSession(timeoutSeconds: TimeInterval) -> (URLSession, GitHubRedirectGuard) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.timeoutIntervalForResource = max(timeoutSeconds, 180)
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false
        let delegate = GitHubRedirectGuard()
        return (URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil), delegate)
    }

    // MARK: - GitHub Latest Release Parsing & Check

    private struct GitHubReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String
            let size: Int64

            private enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
                case size
            }
        }

        let tagName: String
        let name: String?
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
        let publishedAt: String?
        let htmlURL: String
        let assets: [Asset]?

        private enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case name, body, draft, prerelease
            case publishedAt = "published_at"
            case htmlURL = "html_url"
            case assets
        }
    }

    /// Parses a GitHub Releases JSON payload into a validated `CheckOutcome` (pure & unit-testable).
    static func evaluateReleasePayload(
        _ data: Data,
        currentVersionString: String
    ) throws -> CheckOutcome {
        guard let currentVer = SemVer(string: currentVersionString) else {
            throw UpdateError.invalidCurrentVersion(currentVersionString)
        }
        let payload: GitHubReleasePayload
        do {
            payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw UpdateError.invalidReleasePayload(error.localizedDescription)
        }
        if payload.draft == true {
            return .upToDate(latestTag: "v\(currentVer.description)")
        }
        guard let remoteVer = SemVer(string: payload.tagName) else {
            throw UpdateError.invalidReleasePayload("invalid tag_name: \(payload.tagName)")
        }
        if payload.prerelease == true && !currentVer.isPrerelease {
            return .upToDate(latestTag: "v\(currentVer.description)")
        }
        guard let htmlURL = URL(string: payload.htmlURL), isAllowedGitHubURL(htmlURL) else {
            throw UpdateError.disallowedURL(payload.htmlURL)
        }
        guard remoteVer > currentVer else {
            return .upToDate(latestTag: payload.tagName)
        }

        let assets = payload.assets ?? []
        let zipAsset = assets.first(where: { asset in
            let lower = asset.name.lowercased()
            return !asset.name.contains("/") && !asset.name.contains("..")
                && lower.hasSuffix(".zip")
                && lower.contains("arm64")
                && lower.contains("cryptosweep")
        })
        let checksumsAsset = assets.first(where: { asset in
            let lower = asset.name.lowercased()
            return lower == "sha256sums.txt"
        })

        var zipURL: URL? = nil
        var zipName: String? = nil
        var zipSize: Int64 = 0
        if let zipAsset,
           let parsedZipURL = URL(string: zipAsset.browserDownloadURL),
           isAllowedGitHubURL(parsedZipURL) {
            zipURL = parsedZipURL
            zipName = zipAsset.name
            zipSize = max(0, zipAsset.size)
        }

        var sumsURL: URL? = nil
        if let checksumsAsset,
           let parsedSumsURL = URL(string: checksumsAsset.browserDownloadURL),
           isAllowedGitHubURL(parsedSumsURL) {
            sumsURL = parsedSumsURL
        }

        let info = ReleaseInfo(
            tagName: payload.tagName,
            version: remoteVer,
            title: (payload.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? payload.name!.trimmingCharacters(in: .whitespacesAndNewlines)
                : payload.tagName,
            releaseNotes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            publishedAt: payload.publishedAt ?? "",
            htmlURL: htmlURL,
            zipAssetName: zipName,
            zipDownloadURL: zipURL,
            zipSizeBytes: zipSize,
            checksumsDownloadURL: sumsURL
        )
        return .updateAvailable(info)
    }

    static func checkLatestRelease(
        currentVersionString: String = AppInfo.shortVersion
    ) async throws -> CheckOutcome {
        let (session, delegate) = makeSession(timeoutSeconds: 15)
        defer {
            _ = delegate
            session.finishTasksAndInvalidate()
        }
        var req = URLRequest(url: latestReleaseAPIURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("CryptoSweep/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidReleasePayload("non-HTTP response")
        }
        if let finalURL = http.url, !isAllowedGitHubURL(finalURL) {
            throw UpdateError.disallowedURL(finalURL.host ?? finalURL.absoluteString)
        }
        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 404 {
                return .upToDate(latestTag: "v\(currentVersionString)")
            }
            let snippet = String(data: data.prefix(160), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw UpdateError.httpError(http.statusCode, snippet)
        }
        return try evaluateReleasePayload(data, currentVersionString: currentVersionString)
    }

    // MARK: - Verified Download, Extraction & Pre-Swap Checks

    private final class ToolCancellationToken: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false
        private var activeProcess: Process?

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _cancelled
        }

        func launch(_ process: Process) throws {
            lock.lock()
            defer { lock.unlock() }
            guard !_cancelled else { throw CancellationError() }
            try process.run()
            activeProcess = process
        }

        func unregister(_ process: Process) {
            lock.lock()
            if activeProcess === process {
                activeProcess = nil
            }
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            _cancelled = true
            let proc = activeProcess
            lock.unlock()
            if let proc, proc.isRunning {
                proc.terminate()
            }
        }
    }

    static func downloadAndStageUpdate(
        _ release: ReleaseInfo,
        targetAppURL: URL = Bundle.main.bundleURL,
        currentVersionString: String = AppInfo.shortVersion,
        onProgress: @escaping @Sendable (Double) -> Void,
        onPhase: @escaping @Sendable (StagePhase) -> Void = { _ in }
    ) async throws -> StagedUpdate {
        guard let zipName = release.zipAssetName,
              let zipURL = release.zipDownloadURL,
              let sumsURL = release.checksumsDownloadURL else {
            throw UpdateError.missingInstallAssets
        }
        guard isAllowedGitHubURL(zipURL), isAllowedGitHubURL(sumsURL) else {
            throw UpdateError.disallowedURL(zipURL.host ?? "")
        }
        guard let currentVer = SemVer(string: currentVersionString) else {
            throw UpdateError.invalidCurrentVersion(currentVersionString)
        }
        let targetEligibility = evaluateInstallTarget(bundleURL: targetAppURL)
        guard case .eligible(let verifiedTarget) = targetEligibility else {
            if case .ineligible(let reason) = targetEligibility {
                throw UpdateError.ineligibleTarget(reason)
            }
            throw UpdateError.ineligibleTarget(LocalizedMessage("update.ineligible.not_app_bundle"))
        }

        // Stage inside the target bundle's parent directory (same filesystem/volume) so
        // the subsequent `/bin/mv` swap is guaranteed to be an atomic POSIX `rename(2)`.
        let parentDir = verifiedTarget.deletingLastPathComponent()
        let stageDir = parentDir
            .appendingPathComponent("\(siblingStagePrefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: stageDir,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        var committed = false
        defer {
            if !committed {
                removeOwnedDirectoryRecursively(stageDir)
            }
        }
        // Record active PID so a concurrently launched app instance never deletes this active staging dir.
        let pidURL = stageDir.appendingPathComponent(ownerPIDFilename)
        try? Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8).write(to: pidURL, options: .atomic)

        let (session, delegate) = makeSession(timeoutSeconds: 30)
        defer {
            _ = delegate
            session.invalidateAndCancel()
        }

        // 1. Download & parse mandatory SHA256SUMS.txt
        var sumsReq = URLRequest(url: sumsURL)
        sumsReq.setValue("CryptoSweep/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        let (sumsData, sumsResp) = try await session.data(for: sumsReq)
        try Task.checkCancellation()
        guard let sumsHTTP = sumsResp as? HTTPURLResponse,
              (200...299).contains(sumsHTTP.statusCode) else {
            let code = (sumsResp as? HTTPURLResponse)?.statusCode ?? -1
            throw UpdateError.httpError(code, "SHA256SUMS.txt")
        }
        if let finalURL = sumsHTTP.url, !isAllowedGitHubURL(finalURL) {
            throw UpdateError.disallowedURL(finalURL.host ?? "")
        }
        guard sumsData.count <= maxChecksumsBytes,
              let sumsText = String(data: sumsData, encoding: .utf8),
              let expectedHash = parseSHA256Sums(sumsText, expectedFilename: zipName) else {
            throw UpdateError.checksumMissing(zipName)
        }

        // 2. Stream ZIP archive in chunks with hard size cap + incremental SHA-256 + instant cancellation
        let zipFileURL = stageDir.appendingPathComponent("release.zip")
        var zipReq = URLRequest(url: zipURL)
        zipReq.setValue("CryptoSweep/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        let actualHash = try await streamDownloadAndHash(
            request: zipReq,
            destinationURL: zipFileURL,
            fallbackExpectedBytes: release.zipSizeBytes,
            assetName: zipName,
            onProgress: onProgress
        )
        try Task.checkCancellation()
        onPhase(.verifying)

        guard constantTimeEqualASCII(actualHash, expectedHash) else {
            throw UpdateError.checksumMismatch(expected: expectedHash, actual: actualHash)
        }

        // 3 & 4. Extract via /usr/bin/ditto, immediately delete archive, and verify staged bundle
        // off the cooperative thread pool with immediate subprocess cancellation support.
        let extractedDir = stageDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(
            at: extractedDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let stagedAppURL = extractedDir.appendingPathComponent("CryptoSweep.app", isDirectory: true)
        let cancelToken = ToolCancellationToken()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        if cancelToken.isCancelled { throw CancellationError() }
                        let extractRes = try runTool(
                            "/usr/bin/ditto",
                            args: ["-x", "-k", zipFileURL.path, extractedDir.path],
                            timeoutSeconds: 45,
                            cancelToken: cancelToken
                        )
                        try? FileManager.default.removeItem(at: zipFileURL)
                        if cancelToken.isCancelled { throw CancellationError() }
                        guard extractRes.exitCode == 0 else {
                            throw UpdateError.extractionFailed(extractRes.stderr.isEmpty ? "ditto exit \(extractRes.exitCode)" : extractRes.stderr)
                        }
                        try verifyStagedAppBundle(
                            at: stagedAppURL,
                            extractedRoot: extractedDir,
                            expectedMinVersion: release.version,
                            currentVersion: currentVer,
                            cancelToken: cancelToken
                        )
                        if cancelToken.isCancelled { throw CancellationError() }
                        cont.resume()
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelToken.cancel()
        }
        try Task.checkCancellation()

        committed = true
        return StagedUpdate(stageDir: stageDir, stagedAppURL: stagedAppURL, release: release)
    }

    /// Streams a release archive in OS-sized chunks to a `0600` `O_NOFOLLOW` file while computing SHA-256
    /// incrementally, enforcing `maxArchiveBytes` and `isAllowedGitHubURL` across every redirect.
    private static func streamDownloadAndHash(
        request: URLRequest,
        destinationURL: URL,
        fallbackExpectedBytes: Int64,
        assetName: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> String {
        final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private let destinationURL: URL
            private let fallbackExpectedBytes: Int64
            private let assetName: String
            private let onProgress: @Sendable (Double) -> Void
            private var continuation: CheckedContinuation<String, Error>?
            private var finished = false
            private var fileHandle: FileHandle?
            private var hasher = SHA256()
            private var expectedLen: Int64 = 0
            private var received: Int64 = 0
            private var lastPercent = -1
            private var recordedError: Error?

            init(
                destinationURL: URL,
                fallbackExpectedBytes: Int64,
                assetName: String,
                onProgress: @escaping @Sendable (Double) -> Void
            ) {
                self.destinationURL = destinationURL
                self.fallbackExpectedBytes = fallbackExpectedBytes
                self.assetName = assetName
                self.onProgress = onProgress
            }

            func attachAndStart(continuation: CheckedContinuation<String, Error>, task: URLSessionDataTask) {
                lock.lock()
                if let err = recordedError {
                    finished = true
                    lock.unlock()
                    continuation.resume(throwing: err)
                    return
                }
                self.continuation = continuation
                lock.unlock()
                task.resume()
            }

            func failAndCancel(error: Error, task: URLSessionTask?) {
                lock.lock()
                if recordedError == nil { recordedError = error }
                lock.unlock()
                task?.cancel()
            }

            private func finish(with result: Result<String, Error>) {
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    return
                }
                finished = true
                let fh = fileHandle
                fileHandle = nil
                let cont = continuation
                continuation = nil
                lock.unlock()
                try? fh?.close()
                cont?.resume(with: result)
            }

            func urlSession(
                _ session: URLSession,
                task: URLSessionTask,
                willPerformHTTPRedirection response: HTTPURLResponse,
                newRequest request: URLRequest,
                completionHandler: @escaping (URLRequest?) -> Void
            ) {
                guard let url = request.url, UpdateService.isAllowedGitHubURL(url) else {
                    failAndCancel(error: UpdateError.disallowedURL(request.url?.host ?? ""), task: task)
                    completionHandler(nil)
                    return
                }
                var sanitized = URLRequest(url: url)
                sanitized.httpMethod = request.httpMethod ?? "GET"
                sanitized.timeoutInterval = request.timeoutInterval
                if let ua = request.value(forHTTPHeaderField: "User-Agent") {
                    sanitized.setValue(ua, forHTTPHeaderField: "User-Agent")
                }
                completionHandler(sanitized)
            }

            func urlSession(
                _ session: URLSession,
                dataTask: URLSessionDataTask,
                didReceive response: URLResponse,
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
            ) {
                guard let http = response as? HTTPURLResponse else {
                    failAndCancel(error: UpdateError.invalidReleasePayload("non-HTTP response"), task: dataTask)
                    completionHandler(.cancel)
                    return
                }
                if let finalURL = http.url, !UpdateService.isAllowedGitHubURL(finalURL) {
                    failAndCancel(error: UpdateError.disallowedURL(finalURL.host ?? ""), task: dataTask)
                    completionHandler(.cancel)
                    return
                }
                guard (200...299).contains(http.statusCode) else {
                    failAndCancel(error: UpdateError.httpError(http.statusCode, assetName), task: dataTask)
                    completionHandler(.cancel)
                    return
                }
                let expected = http.expectedContentLength > 0 ? http.expectedContentLength : max(0, fallbackExpectedBytes)
                if expected > UpdateService.maxArchiveBytes {
                    failAndCancel(error: UpdateError.archiveTooLarge(expected), task: dataTask)
                    completionHandler(.cancel)
                    return
                }
                let fd = open(destinationURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
                guard fd >= 0 else {
                    failAndCancel(error: UpdateError.extractionFailed("cannot create staged zip"), task: dataTask)
                    completionHandler(.cancel)
                    return
                }
                lock.lock()
                self.expectedLen = expected
                self.fileHandle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                lock.unlock()
                completionHandler(.allow)
            }

            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
                var progressToReport: Double?
                lock.lock()
                guard !finished, let fh = fileHandle else {
                    lock.unlock()
                    return
                }
                received += Int64(data.count)
                if received > UpdateService.maxArchiveBytes {
                    recordedError = UpdateError.archiveTooLarge(received)
                    lock.unlock()
                    dataTask.cancel()
                    return
                }
                do {
                    try fh.write(contentsOf: data)
                    hasher.update(data: data)
                    if expectedLen > 0 {
                        // Clamp in-flight download fraction strictly below 1.0 until didCompleteWithError succeeds.
                        let frac = min(0.99, Double(received) / Double(expectedLen))
                        let pct = Int(frac * 100)
                        if pct != lastPercent {
                            lastPercent = pct
                            progressToReport = frac
                        }
                    }
                } catch {
                    recordedError = error
                    lock.unlock()
                    dataTask.cancel()
                    return
                }
                lock.unlock()
                if let frac = progressToReport {
                    onProgress(frac)
                }
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                lock.lock()
                let err = recordedError ?? error
                let fh = fileHandle
                fileHandle = nil
                let digestHex: String?
                if err == nil && fh != nil {
                    digestHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                } else {
                    digestHex = nil
                }
                lock.unlock()

                if let err {
                    try? fh?.close()
                    finish(with: .failure(err))
                    return
                }
                guard let fh, let digestHex else {
                    finish(with: .failure(UpdateError.invalidReleasePayload("empty archive response")))
                    return
                }
                do {
                    try fh.close()
                } catch {
                    finish(with: .failure(error))
                    return
                }
                finish(with: .success(digestHex))
            }
        }

        try Task.checkCancellation()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpCookieAcceptPolicy = .never
        cfg.httpShouldSetCookies = false

        let delegate = Delegate(
            destinationURL: destinationURL,
            fallbackExpectedBytes: fallbackExpectedBytes,
            assetName: assetName,
            onProgress: onProgress
        )
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        let dataTask = session.dataTask(with: request)
        defer {
            session.invalidateAndCancel()
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                delegate.attachAndStart(continuation: cont, task: dataTask)
            }
        } onCancel: {
            delegate.failAndCancel(error: CancellationError(), task: dataTask)
        }
    }

    /// Recursively walks `rootDir` using `lstat` (never following symlinks) to guarantee that
    /// no special files exist, no absolute symlinks exist, no symlink loops occur, and every symlink
    /// resolves component-by-component at the raw POSIX byte level (`0x2F`) strictly inside `allowedRoot`
    /// (defeating both multi-hop `up/..` escapes and Unicode grapheme-cluster `/` parsing differentials).
    static func validateBundleSymlinkContainment(rootDir: URL, allowedRoot: URL) throws {
        let canonicalRoot = rootDir.resolvingSymlinksInPath().standardizedFileURL
        let allowedCanonical = allowedRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let allowedBytes = Array(allowedCanonical.utf8)
        let allowedPrefixBytes = allowedBytes.last == 0x2F ? allowedBytes : (allowedBytes + [0x2F])

        func relativeComponentsInsideAllowed(_ dirPath: String) -> [String]? {
            let dirBytes = Array(dirPath.utf8)
            if dirBytes == allowedBytes {
                return []
            }
            guard dirBytes.starts(with: allowedPrefixBytes) else {
                return nil
            }
            let suffix = dirBytes.dropFirst(allowedPrefixBytes.count)
            var out: [String] = []
            for seg in suffix.split(separator: 0x2F, omittingEmptySubsequences: true) {
                guard let s = String(bytes: seg, encoding: .utf8) else { return nil }
                out.append(s)
            }
            return out
        }

        func readSymlinkRawBytes(at path: String, displayName: String) throws -> [UInt8] {
            var buf = [UInt8](repeating: 0, count: Int(PATH_MAX) + 1)
            let len = buf.withUnsafeMutableBufferPointer { ptr -> Int in
                ptr.baseAddress!.withMemoryRebound(to: CChar.self, capacity: Int(PATH_MAX) + 1) { cPtr in
                    readlink(path, cPtr, Int(PATH_MAX))
                }
            }
            guard len > 0 && len < Int(PATH_MAX) else {
                throw UpdateError.verificationFailed("unreadable symlink in archive: \(displayName)")
            }
            let bytes = Array(buf.prefix(len))
            guard !bytes.contains(0) else {
                throw UpdateError.verificationFailed("archive symlink contains NUL byte: \(displayName)")
            }
            guard bytes.first != 0x2F else {
                throw UpdateError.verificationFailed("archive contains absolute symlink: \(displayName)")
            }
            return bytes
        }

        func splitPOSIXByteComponents(_ bytes: [UInt8], displayName: String) throws -> [[UInt8]] {
            var parts: [[UInt8]] = []
            for seg in bytes.split(separator: 0x2F, omittingEmptySubsequences: true) {
                let arr = Array(seg)
                guard String(bytes: arr, encoding: .utf8) != nil else {
                    throw UpdateError.verificationFailed("archive symlink contains invalid UTF-8: \(displayName)")
                }
                parts.append(arr)
            }
            return parts
        }

        func resolveSymlinkStepByStep(linkPath: String, startDir: String, displayName: String) throws {
            // Symlinks outside `allowedRoot` (e.g., sibling of CryptoSweep.app inside extractedRoot) are never allowed.
            guard var relStack = relativeComponentsInsideAllowed(startDir) else {
                throw UpdateError.verificationFailed("archive symlink outside app bundle: \(displayName)")
            }
            let initialBytes = try readSymlinkRawBytes(at: linkPath, displayName: displayName)
            var queue: [[UInt8]] = try splitPOSIXByteComponents(initialBytes, displayName: displayName)
            var hops = 1
            let maxHops = 32
            var steps = 0
            let maxSteps = 512

            while !queue.isEmpty {
                steps += 1
                guard steps <= maxSteps else {
                    throw UpdateError.verificationFailed("archive symlink resolution step limit exceeded: \(displayName)")
                }
                let compBytes = queue.removeFirst()
                if compBytes.isEmpty || compBytes == [0x2E] { // "."
                    continue
                }
                if compBytes == [0x2E, 0x2E] { // ".."
                    guard !relStack.isEmpty else {
                        throw UpdateError.verificationFailed("archive symlink escapes app bundle: \(displayName)")
                    }
                    relStack.removeLast()
                    continue
                }
                guard let compStr = String(bytes: compBytes, encoding: .utf8) else {
                    throw UpdateError.verificationFailed("archive symlink contains invalid UTF-8: \(displayName)")
                }
                let candidate: String
                if relStack.isEmpty {
                    candidate = allowedCanonical.hasSuffix("/") ? "\(allowedCanonical)\(compStr)" : "\(allowedCanonical)/\(compStr)"
                } else {
                    let prefix = allowedCanonical.hasSuffix("/") ? allowedCanonical : "\(allowedCanonical)/"
                    candidate = prefix + (relStack + [compStr]).joined(separator: "/")
                }
                var cst = stat()
                if lstat(candidate, &cst) == 0 {
                    if (cst.st_mode & S_IFMT) == S_IFLNK {
                        hops += 1
                        guard hops <= maxHops else {
                            throw UpdateError.verificationFailed("archive symlink loop or hop limit exceeded: \(displayName)")
                        }
                        let nextBytes = try readSymlinkRawBytes(at: candidate, displayName: compStr)
                        let nextParts = try splitPOSIXByteComponents(nextBytes, displayName: compStr)
                        queue.insert(contentsOf: nextParts, at: 0)
                        continue
                    }
                } else {
                    let err = errno
                    guard err == ENOENT || err == ENOTDIR else {
                        throw UpdateError.verificationFailed("cannot inspect symlink path component (errno \(err)): \(displayName)")
                    }
                }
                relStack.append(compStr)
            }
        }

        func walk(_ dirURL: URL, depth: Int) throws {
            guard depth <= 64 else {
                throw UpdateError.verificationFailed("archive directory depth limit exceeded")
            }
            guard let dirPtr = opendir(dirURL.path) else {
                throw UpdateError.verificationFailed("cannot inspect extracted directory")
            }
            defer { closedir(dirPtr) }
            while let entryPtr = readdir(dirPtr) {
                let name = direntName(entryPtr)
                if name == "." || name == ".." { continue }
                let childURL = dirURL.appendingPathComponent(name)
                var st = stat()
                guard lstat(childURL.path, &st) == 0 else {
                    throw UpdateError.verificationFailed("unreadable entry in archive: \(name)")
                }
                switch st.st_mode & S_IFMT {
                case S_IFDIR:
                    try walk(childURL, depth: depth + 1)
                case S_IFREG:
                    continue
                case S_IFLNK:
                    try resolveSymlinkStepByStep(linkPath: childURL.path, startDir: dirURL.path, displayName: name)
                default:
                    throw UpdateError.verificationFailed("disallowed special file in archive: \(name)")
                }
            }
        }

        try walk(canonicalRoot, depth: 0)
    }

    private static func verifyStagedAppBundle(
        at appURL: URL,
        extractedRoot: URL,
        expectedMinVersion: SemVer,
        currentVersion: SemVer,
        cancelToken: ToolCancellationToken
    ) throws {
        var st = stat()
        guard lstat(appURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            throw UpdateError.verificationFailed("CryptoSweep.app missing or not a directory")
        }

        // Validate every entry in extractedRoot BEFORE inspecting plist or invoking codesign/xattr.
        try validateBundleSymlinkContainment(rootDir: extractedRoot, allowedRoot: appURL)
        if cancelToken.isCancelled { throw CancellationError() }

        // Verify intermediate bundle directories are real directories (never symlinks).
        let contentsDir = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSDir = contentsDir.appendingPathComponent("MacOS", isDirectory: true)
        guard lstat(contentsDir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
              lstat(macOSDir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            throw UpdateError.verificationFailed("bundle Contents/MacOS directory invalid")
        }

        let plistURL = contentsDir.appendingPathComponent("Info.plist")
        guard lstat(plistURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              let plistData = try? Data(contentsOf: plistURL),
              let plistObj = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let dict = plistObj as? [String: Any] else {
            throw UpdateError.verificationFailed("Info.plist unreadable")
        }
        guard (dict["CFBundleIdentifier"] as? String) == expectedBundleIdentifier else {
            throw UpdateError.verificationFailed("CFBundleIdentifier mismatch")
        }
        guard (dict["CFBundleExecutable"] as? String) == expectedExecutableName else {
            throw UpdateError.verificationFailed("CFBundleExecutable mismatch")
        }
        guard let rawVer = dict["CFBundleShortVersionString"] as? String,
              let stagedVer = SemVer(string: rawVer),
              stagedVer >= expectedMinVersion,
              stagedVer > currentVersion else {
            throw UpdateError.verificationFailed("version downgrade or mismatch")
        }

        let execURL = macOSDir.appendingPathComponent(expectedExecutableName)
        guard lstat(execURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              FileManager.default.isExecutableFile(atPath: execURL.path) else {
            throw UpdateError.verificationFailed("executable missing")
        }

        // Verify signature integrity FIRST (before touching extended attributes).
        if cancelToken.isCancelled { throw CancellationError() }
        let signRes = try runTool(
            "/usr/bin/codesign",
            args: ["--verify", "--deep", "--strict", appURL.path],
            timeoutSeconds: 15,
            cancelToken: cancelToken
        )
        guard signRes.exitCode == 0 else {
            throw UpdateError.verificationFailed("codesign: \(signRes.stderr)")
        }

        // Strip quarantine ONLY after containment + codesign succeed, using `-s` so symlinks are never dereferenced.
        if cancelToken.isCancelled { throw CancellationError() }
        _ = try? runTool(
            "/usr/bin/xattr",
            args: ["-drs", "com.apple.quarantine", appURL.path],
            timeoutSeconds: 10,
            cancelToken: cancelToken
        )

        #if arch(arm64)
        if cancelToken.isCancelled { throw CancellationError() }
        let lipoRes = try runTool("/usr/bin/lipo", args: ["-info", execURL.path], timeoutSeconds: 10, cancelToken: cancelToken)
        guard lipoRes.exitCode == 0, lipoRes.stdout.contains("arm64") else {
            throw UpdateError.verificationFailed("missing arm64 slice")
        }
        #endif

        // Fast execution smoke test before replacing the user's working bundle.
        if cancelToken.isCancelled { throw CancellationError() }
        let smokeRes = try runTool(execURL.path, args: ["help"], timeoutSeconds: 8, cancelToken: cancelToken)
        guard smokeRes.exitCode == 0 else {
            throw UpdateError.verificationFailed("binary smoke test exit \(smokeRes.exitCode)")
        }
    }

    // MARK: - Atomic Swap + Immediate Old-Version & Staging Cleanup

    /// Launches a detached, zero-interpolation inline `/bin/sh` helper that waits for the current PID
    /// to terminate, atomically swaps the verified new bundle into place (rolling back on failure),
    /// immediately deletes the old bundle and staging directory, and relaunches the updated app.
    static func launchAtomicSwapAndRelaunch(staged: StagedUpdate, targetAppURL: URL) throws {
        guard case .eligible(let verifiedTarget) = evaluateInstallTarget(bundleURL: targetAppURL) else {
            throw UpdateError.ineligibleTarget(LocalizedMessage("update.ineligible.not_app_bundle"))
        }
        guard !verifiedTarget.standardizedFileURL.path.hasPrefix(staged.stageDir.standardizedFileURL.path + "/") else {
            throw UpdateError.verificationFailed("target overlaps staging directory")
        }
        var stagedSt = stat()
        var targetSt = stat()
        guard lstat(staged.stagedAppURL.path, &stagedSt) == 0, (stagedSt.st_mode & S_IFMT) == S_IFDIR,
              lstat(verifiedTarget.path, &targetSt) == 0, (targetSt.st_mode & S_IFMT) == S_IFDIR else {
            throw UpdateError.verificationFailed("staged or target app no longer exists")
        }
        // Require same filesystem device so `/bin/mv` is an atomic POSIX `rename(2)` with zero cross-volume copy risk.
        guard stagedSt.st_dev == targetSt.st_dev else {
            throw UpdateError.verificationFailed("staged app and target app reside on different volumes")
        }

        let parentDir = verifiedTarget.deletingLastPathComponent()
        let backupAppURL = parentDir.appendingPathComponent("\(backupAppPrefix)\(UUID().uuidString).app", isDirectory: true)
        let oldPID = String(ProcessInfo.processInfo.processIdentifier)

        // Positional args only ($1..$5) — zero string interpolation, zero leftover script file.
        let script = """
        OLD_PID="$1"
        TARGET_APP="$2"
        STAGED_APP="$3"
        STAGE_DIR="$4"
        BACKUP_APP="$5"
        i=0
        while [ "$i" -lt 150 ]; do
            if ! /bin/kill -0 "$OLD_PID" 2>/dev/null; then
                break
            fi
            /bin/sleep 0.1
            i=$((i + 1))
        done
        if /bin/kill -0 "$OLD_PID" 2>/dev/null; then
            /bin/rm -rf "$STAGE_DIR"
            exit 1
        fi
        /bin/rm -rf "$BACKUP_APP"
        if ! /bin/mv "$TARGET_APP" "$BACKUP_APP"; then
            /bin/rm -rf "$STAGE_DIR"
            /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
            exit 1
        fi
        if ! /bin/mv "$STAGED_APP" "$TARGET_APP"; then
            /bin/rm -rf "$TARGET_APP" >/dev/null 2>&1 || true
            /bin/mv "$BACKUP_APP" "$TARGET_APP" >/dev/null 2>&1 || true
            /bin/rm -rf "$STAGE_DIR"
            /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
            exit 1
        fi
        /bin/rm -rf "$BACKUP_APP"
        /bin/rm -rf "$STAGE_DIR"
        /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
        exit 0
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [
            "-c", script, "--",
            oldPID,
            verifiedTarget.path,
            staged.stagedAppURL.path,
            staged.stageDir.path,
            backupAppURL.path
        ]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            removeOwnedDirectoryRecursively(staged.stageDir)
            throw UpdateError.swapLaunchFailed(error.localizedDescription)
        }
    }

    // MARK: - Zero-Garbage Startup Sweeper

    /// Removes a user-owned directory without following symlinks, restoring `0700` on any user-owned
    /// read-only subdirectories first so malformed/cancelled archives (`0500`/`0000`) never strand garbage on disk.
    static func removeOwnedDirectoryRecursively(_ url: URL) {
        let myUID = getuid()
        var rootSt = stat()
        guard lstat(url.path, &rootSt) == 0,
              (rootSt.st_mode & S_IFMT) == S_IFDIR,
              rootSt.st_uid == myUID else {
            return
        }

        func ensureWritableDirs(_ dirURL: URL, depth: Int) {
            guard depth <= 64 else { return }
            var st = stat()
            guard lstat(dirURL.path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFDIR,
                  st.st_uid == myUID else {
                return
            }
            if (st.st_mode & 0o700) != 0o700 {
                _ = chmod(dirURL.path, (st.st_mode & 0o7777) | 0o700)
            }
            guard let dirPtr = opendir(dirURL.path) else { return }
            defer { closedir(dirPtr) }
            while let entryPtr = readdir(dirPtr) {
                let name = direntName(entryPtr)
                if name == "." || name == ".." { continue }
                let childURL = dirURL.appendingPathComponent(name)
                var cst = stat()
                guard lstat(childURL.path, &cst) == 0 else { continue }
                if (cst.st_mode & S_IFMT) == S_IFDIR, cst.st_uid == myUID {
                    ensureWritableDirs(childURL, depth: depth + 1)
                }
            }
        }

        ensureWritableDirs(url, depth: 0)
        try? FileManager.default.removeItem(at: url)
    }

    /// Cleans any leftover updater staging dirs or `.CryptoSweep.old-*.app` backup bundles
    /// left behind by a crashed/power-lost update so no stale junk accumulates on disk.
    /// Protects active concurrent updates via `.owner.pid` liveness/identity/start-time checks and `st_ctimespec` age guard.
    static func cleanupStaleUpdateArtifacts(
        currentAppURL: URL = Bundle.main.bundleURL,
        tempDirectory: URL? = nil,
        cleanCaches: Bool = true,
        minAgeSeconds: TimeInterval = 60
    ) {
        let fm = FileManager.default
        let myUID = getuid()
        let now = Date().timeIntervalSince1970

        func hasLiveOwnerPID(in dirURL: URL) -> Bool {
            let pidFile = dirURL.appendingPathComponent(ownerPIDFilename)
            var pst = stat()
            guard lstat(pidFile.path, &pst) == 0, (pst.st_mode & S_IFMT) == S_IFREG, pst.st_uid == myUID else {
                return false
            }
            guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
                  let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  pid > 1 else {
                return false
            }
            // Only our own UID can own our staging directory; EPERM means another UID now owns a recycled PID.
            guard kill(pid, 0) == 0 else {
                return false
            }
            // Verify the live PID is actually a CryptoSweep process owned by myUID that started BEFORE
            // (or concurrently with) `.owner.pid` creation, defeating post-reboot/post-crash PID recycling.
            var bsdInfo = proc_bsdinfo()
            let infoSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, infoSize) == infoSize else {
                return false
            }
            guard bsdInfo.pbi_uid == myUID else {
                return false
            }
            let procStart = Double(bsdInfo.pbi_start_tvsec) + Double(bsdInfo.pbi_start_tvusec) / 1_000_000.0
            let pidFileMtime = Double(pst.st_mtimespec.tv_sec) + Double(pst.st_mtimespec.tv_nsec) / 1_000_000_000.0
            guard procStart <= pidFileMtime + 2.0 else {
                return false
            }
            let comm = withUnsafeBytes(of: &bsdInfo.pbi_comm) { buf in
                String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            let name = withUnsafeBytes(of: &bsdInfo.pbi_name) { buf in
                String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            return comm == expectedExecutableName || name == expectedExecutableName
        }

        func removeOwnedDirectoryIfSafe(_ url: URL, checkOwnerPID: Bool, respectMinAge: Bool) {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return }
            guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == myUID else { return }
            if checkOwnerPID && hasLiveOwnerPID(in: url) {
                return
            }
            if respectMinAge && minAgeSeconds > 0 {
                let ctime = Double(st.st_ctimespec.tv_sec) + Double(st.st_ctimespec.tv_nsec) / 1_000_000_000.0
                if (now - ctime) < minAgeSeconds {
                    return
                }
            }
            removeOwnedDirectoryRecursively(url)
        }

        // 1. Clean legacy/fallback temporary staging dirs
        let tmpDir = tempDirectory ?? fm.temporaryDirectory
        if let entries = try? fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil) {
            for entry in entries where entry.lastPathComponent.hasPrefix(stageDirPrefix) {
                removeOwnedDirectoryIfSafe(entry, checkOwnerPID: true, respectMinAge: true)
            }
        }

        // 2. Clean any orphaned sibling staging dirs or old-version backup bundles next to the running .app
        if currentAppURL.pathExtension == "app" {
            let parentDir = currentAppURL.deletingLastPathComponent()
            if let entries = try? fm.contentsOfDirectory(at: parentDir, includingPropertiesForKeys: nil) {
                for entry in entries {
                    let name = entry.lastPathComponent
                    if name.hasPrefix(siblingStagePrefix) {
                        removeOwnedDirectoryIfSafe(entry, checkOwnerPID: true, respectMinAge: true)
                    } else if name.hasPrefix(backupAppPrefix) && entry.pathExtension == "app" {
                        removeOwnedDirectoryIfSafe(entry, checkOwnerPID: false, respectMinAge: true)
                    }
                }
            }
        }

        // 3. Clean any legacy updater cache folder if present
        if cleanCaches, let cachesURL = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let legacyUpdaterCache = cachesURL
                .appendingPathComponent(expectedBundleIdentifier, isDirectory: true)
                .appendingPathComponent("updater", isDirectory: true)
            removeOwnedDirectoryIfSafe(legacyUpdaterCache, checkOwnerPID: false, respectMinAge: false)
        }
    }

    // MARK: - Subprocess Helper

    private struct ToolOutput {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private static func runTool(
        _ executablePath: String,
        args: [String],
        timeoutSeconds: TimeInterval,
        cancelToken: ToolCancellationToken? = nil
    ) throws -> ToolOutput {
        if cancelToken?.isCancelled == true {
            throw CancellationError()
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        // Drain stdout & stderr concurrently to prevent >64KB pipe buffer deadlock before exit.
        let lock = NSLock()
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()

        if let cancelToken {
            try cancelToken.launch(proc)
        } else {
            try proc.run()
        }
        defer { cancelToken?.unregister(proc) }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock()
            outData = data
            lock.unlock()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = errPipe.fileHandleForReading.readDataToEndOfFile()
            lock.lock()
            errData = data
            lock.unlock()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while proc.isRunning && Date() < deadline && cancelToken?.isCancelled != true {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            proc.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        proc.waitUntilExit()
        _ = group.wait(timeout: .now() + 2.0)

        if cancelToken?.isCancelled == true {
            throw CancellationError()
        }

        lock.lock()
        let finalOut = outData
        let finalErr = errData
        lock.unlock()
        let stdout = String(data: finalOut, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stderr = String(data: finalErr, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ToolOutput(exitCode: proc.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
