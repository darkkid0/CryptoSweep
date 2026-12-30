import Foundation

/// Local-First + iCloud Drive encrypted configuration synchronization service.
///
/// Design invariants:
/// - Works with ad-hoc signed macOS 13+ apps without requiring paid iCloud Entitlements by
///   storing strictly AEAD-encrypted envelopes (`config.enc.json`) in the user's iCloud Drive folder.
/// - Refuses to write plaintext data under any circumstance (`ConfigCrypto.inspectEnvelope` gate).
/// - Uses a single `NSFileCoordinator` accessor for push read-check-backup-write atomicity and
///   checks evicted `.icloud` placeholder files so an undownloaded cloud file is never overwritten.
/// - Detects concurrent edits and first-sync divergence across Macs via `(revision, deviceID, hash)`
///   and surfaces explicit conflict resolution rather than silently clobbering either side.
enum CloudSyncService {
    static let cloudFileName = "config.enc.json"
    static let defaultSubfolderName = "CryptoSweep"

    struct ConflictInfo: Equatable {
        let localRevision: Int
        let localUpdatedAt: String
        let localDeviceID: String
        let remoteRevision: Int
        let remoteUpdatedAt: String
        let remoteDeviceID: String
        let remoteData: Data
        let cloudURL: URL
    }

    enum PushResult {
        case pushed(revision: Int, hash: String, syncedAt: String)
        case unchanged
        case downloadingPlaceholder
        case conflict(ConflictInfo)
        case unavailable(LocalizedMessage)
        case failed(LocalizedMessage)
    }

    enum PullResult {
        case upToDate
        case noRemoteFile
        case downloadingPlaceholder
        case pulled(envelope: EncryptedConfigEnvelope, data: Data, hash: String, fromDifferentDevice: Bool)
        case localAhead
        case conflict(ConflictInfo)
        case unavailable(LocalizedMessage)
        case failed(LocalizedMessage)
    }

    // MARK: - Paths & Availability

    /// Standard macOS iCloud Drive root (`~/Library/Mobile Documents/com~apple~CloudDocs`).
    static var defaultICloudDriveRoot: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    static var isDefaultICloudDriveAvailable: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: defaultICloudDriveRoot.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Validates a user-supplied custom sync directory path (rejects relative paths, NUL bytes,
    /// `.` / `..` segments, symlinks anywhere in the path except macOS root `/tmp`/`/var`/`/etc`,
    /// non-directories, root/system paths, and the local config directory itself or its ancestors/children).
    static func validateCustomDirectoryPath(_ raw: String, localConfigURL: URL = AppConfig.configURL) -> (url: URL?, error: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }
        guard !trimmed.contains("\0") else {
            return (nil, L("cloud.dir.control_chars"))
        }
        guard trimmed.hasPrefix("/") else {
            return (nil, L("cloud.dir.must_absolute"))
        }
        let segments = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        if segments.contains("..") || segments.contains(".") {
            return (nil, L("cloud.dir.no_relative"))
        }
        // Strip trailing slashes so `lstat` inspects the symlink itself instead of dereferencing it.
        var cleanPath = trimmed
        while cleanPath.count > 1 && cleanPath.hasSuffix("/") {
            cleanPath.removeLast()
        }
        // Inspect every path prefix for symlinks (allowing macOS's /tmp & /var ONLY as intermediate prefixes,
        // NEVER as the final target directory itself and NEVER /etc).
        let allowedIntermediateMacOSRootSymlinks: Set<String> = ["/tmp", "/var"]
        var prefix = ""
        for (idx, seg) in segments.enumerated() {
            prefix += "/\(seg)"
            let isIntermediate = idx < segments.count - 1
            var prefixStat = stat()
            if lstat(prefix, &prefixStat) == 0 {
                let mode = prefixStat.st_mode & S_IFMT
                if mode == S_IFLNK && !(isIntermediate && allowedIntermediateMacOSRootSymlinks.contains(prefix)) {
                    return (nil, L("cloud.dir.no_symlink_prefix", prefix))
                }
                if mode != S_IFDIR && mode != S_IFLNK {
                    return (nil, L("cloud.dir.not_folder"))
                }
            }
        }
        var st = stat()
        if lstat(cleanPath, &st) == 0 {
            let mode = st.st_mode & S_IFMT
            if mode == S_IFLNK {
                return (nil, L("cloud.dir.no_symlink_target"))
            }
            if mode != S_IFDIR {
                return (nil, L("cloud.dir.not_folder"))
            }
        }
        let candidateURL = URL(fileURLWithPath: cleanPath, isDirectory: true)
        let canonicalCandidate = AppConfig.canonicalDirectoryPath(for: candidateURL)
        let candidateLower = canonicalCandidate.lowercased()
        let forbiddenExactLower: Set<String> = [
            "/", "/system", "/tmp", "/private/tmp", "/var", "/private/var",
            "/var/tmp", "/private/var/tmp", "/etc", "/private/etc",
            "/usr", "/bin", "/sbin", "/dev",
        ]
        if forbiddenExactLower.contains(candidateLower)
            || candidateLower.hasPrefix("/system/")
            || candidateLower.hasPrefix("/private/etc/")
            || candidateLower.hasPrefix("/dev/") {
            return (nil, L("cloud.dir.no_system_dir"))
        }
        let localDir = AppConfig.canonicalDirectoryPath(for: localConfigURL.deletingLastPathComponent())
        let defaultDir = AppConfig.canonicalDirectoryPath(for: AppConfig.defaultConfigDirectory)
        for forbidden in [localDir, defaultDir] {
            let forbiddenLower = forbidden.lowercased()
            if candidateLower == forbiddenLower
                || candidateLower.hasPrefix(forbiddenLower + "/")
                || forbiddenLower.hasPrefix(candidateLower + "/") {
                return (nil, L("cloud.dir.no_overlap_local", forbidden))
            }
        }
        return (candidateURL, nil)
    }

    static func syncDirectoryURL(for storage: StorageConfig, localConfigURL: URL = AppConfig.configURL) -> URL? {
        let custom = storage.customICloudDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return validateCustomDirectoryPath(custom, localConfigURL: localConfigURL).url
        }
        guard isDefaultICloudDriveAvailable else { return nil }
        return defaultICloudDriveRoot.appendingPathComponent(defaultSubfolderName, isDirectory: true)
    }

    static func syncFileURL(for storage: StorageConfig, localConfigURL: URL = AppConfig.configURL) -> URL? {
        syncDirectoryURL(for: storage, localConfigURL: localConfigURL)?.appendingPathComponent(cloudFileName)
    }

    /// Evicted iCloud Drive placeholder path (e.g. `.config.enc.json.icloud`).
    static func placeholderURL(for fileURL: URL) -> URL {
        fileURL.deletingLastPathComponent()
            .appendingPathComponent(".\(fileURL.lastPathComponent).icloud")
    }

    /// Returns true if the cloud file is currently evicted OR stale (`.downloaded` while a newer cloud
    /// revision exists or download is in progress), and initiates download via `FileManager`.
    static func isEvictedPlaceholder(at fileURL: URL) -> Bool {
        let fm = FileManager.default
        let placeholder = placeholderURL(for: fileURL)
        if !fm.fileExists(atPath: fileURL.path) && fm.fileExists(atPath: placeholder.path) {
            if (try? fm.startDownloadingUbiquitousItem(at: fileURL)) == nil {
                try? fm.startDownloadingUbiquitousItem(at: placeholder)
            }
            return true
        }
        if fm.fileExists(atPath: fileURL.path) {
            var mutableURL = fileURL
            mutableURL.removeCachedResourceValue(forKey: .isUbiquitousItemKey)
            mutableURL.removeCachedResourceValue(forKey: .ubiquitousItemDownloadingStatusKey)
            mutableURL.removeCachedResourceValue(forKey: .ubiquitousItemIsDownloadingKey)
            if let vals = try? mutableURL.resourceValues(forKeys: [
                .isUbiquitousItemKey,
                .ubiquitousItemDownloadingStatusKey,
                .ubiquitousItemIsDownloadingKey,
            ]),
               vals.isUbiquitousItem == true {
                let status = vals.ubiquitousItemDownloadingStatus
                let isDownloading = vals.ubiquitousItemIsDownloading == true
                if isDownloading || (status != nil && status != .current) {
                    try? fm.startDownloadingUbiquitousItem(at: fileURL)
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Coordinated Read / Write

    static func coordinatedRead(at url: URL) throws -> Data? {
        var coordError: NSError?
        var readResult: Result<Data?, Error> = .success(nil)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { actualURL in
            guard FileManager.default.fileExists(atPath: actualURL.path) else {
                readResult = .success(nil)
                return
            }
            do {
                readResult = .success(try Data(contentsOf: actualURL))
            } catch let nsErr as NSError where nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSFileReadNoSuchFileError {
                readResult = .success(nil)
            } catch {
                readResult = .failure(error)
            }
        }
        if let coordError {
            if coordError.domain == NSCocoaErrorDomain && coordError.code == NSFileReadNoSuchFileError {
                return nil
            }
            throw coordError
        }
        return try readResult.get()
    }

    /// Coordinates removal of the iCloud encrypted file AND any evicted `.icloud` placeholder.
    /// Returns an error description if deletion failed, or `nil` when clean / already absent.
    @discardableResult
    static func deleteCloudCopy(for storage: StorageConfig) -> String? {
        guard let cloudURL = syncFileURL(for: storage) else { return nil }
        let targets = [cloudURL, placeholderURL(for: cloudURL)]
        let fm = FileManager.default
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var firstError: String?
        for target in targets {
            guard fm.fileExists(atPath: target.path) else { continue }
            var coordError: NSError?
            var removeError: Error?
            coordinator.coordinate(writingItemAt: target, options: .forDeleting, error: &coordError) { actualURL in
                do {
                    if fm.fileExists(atPath: actualURL.path) {
                        try fm.removeItem(at: actualURL)
                    }
                } catch {
                    if !AppConfig.isFileNotFoundError(error) {
                        removeError = error
                    }
                }
            }
            if let coordError, !AppConfig.isFileNotFoundError(coordError), firstError == nil {
                firstError = coordError.localizedDescription
            }
            if let removeError, firstError == nil {
                firstError = removeError.localizedDescription
            }
        }
        return firstError
    }

    // MARK: - Push / Pull / Conflict Backup

    private static func makeStampFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }

    private static func makeISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    /// Pushes an already-encrypted local envelope to the configured iCloud Drive path.
    /// Read, conflict check, backup, and atomic write execute inside a single `NSFileCoordinator`
    /// accessor. Fails closed on plaintext, evicted placeholder, corrupt/future-version cloud files,
    /// or any concurrent remote change.
    static func push(
        localEnvelopeData: Data,
        storage: StorageConfig,
        forceOverwrite: Bool = false,
        expectedRemoteHash: String? = nil
    ) -> PushResult {
        guard storage.encryptionEnabled else {
            return .failed(LocalizedMessage("cloud.svc.require_encryption"))
        }
        guard let cloudURL = syncFileURL(for: storage) else {
            return .unavailable(LocalizedMessage("cloud.op.dir_not_found"))
        }
        let localEnv: EncryptedConfigEnvelope
        do {
            localEnv = try ConfigCrypto.inspectEnvelope(localEnvelopeData)
        } catch {
            return .failed(LocalizedMessage("cloud.svc.reject_unencrypted", error.localizedDescription))
        }

        if isEvictedPlaceholder(at: cloudURL) {
            return .downloadingPlaceholder
        }

        let localHash = AppConfig.hashOf(localEnvelopeData)
        let dir = cloudURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return .failed(LocalizedMessage("cloud.svc.mkdir_failed", error.localizedDescription))
        }

        var coordError: NSError?
        var outcome: PushResult = .failed(LocalizedMessage("cloud.svc.coord_not_run"))
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: cloudURL, options: .forMerging, error: &coordError) { actualURL in
            if isEvictedPlaceholder(at: actualURL) {
                outcome = .downloadingPlaceholder
                return
            }
            if FileManager.default.fileExists(atPath: actualURL.path) {
                let remoteData: Data
                do {
                    remoteData = try Data(contentsOf: actualURL)
                } catch {
                    outcome = .failed(LocalizedMessage("cloud.svc.read_remote_failed", error.localizedDescription))
                    return
                }
                let remoteHash = AppConfig.hashOf(remoteData)
                if remoteHash == localHash {
                    outcome = .unchanged
                    return
                }
                if !forceOverwrite {
                    let remoteEnv: EncryptedConfigEnvelope
                    do {
                        remoteEnv = try ConfigCrypto.inspectEnvelope(remoteData)
                    } catch {
                        // Fail closed: NEVER silently clobber a corrupted or newer-format (v2) cloud file.
                        outcome = .failed(LocalizedMessage("cloud.svc.remote_unsupported_abort", error.localizedDescription))
                        return
                    }
                    // Detect ANY remote divergence since last common sync point (even when deviceID matches,
                    // protecting cloned Macs, switched sync directories, and CLI-vs-GUI writes).
                    let remoteChangedSinceSync = storage.lastSyncedEnvelopeHash.isEmpty
                        || !AppConfig.hashMatches(remoteHash, storage.lastSyncedEnvelopeHash)
                    if remoteChangedSinceSync || remoteEnv.revision >= localEnv.revision {
                        outcome = .conflict(ConflictInfo(
                            localRevision: localEnv.revision,
                            localUpdatedAt: localEnv.updatedAt,
                            localDeviceID: localEnv.deviceID,
                            remoteRevision: remoteEnv.revision,
                            remoteUpdatedAt: remoteEnv.updatedAt,
                            remoteDeviceID: remoteEnv.deviceID,
                            remoteData: remoteData,
                            cloudURL: cloudURL
                        ))
                        return
                    }
                } else {
                    // TOCTOU protection on explicit forceOverwrite: if the cloud file changed AGAIN
                    // after the user reviewed the conflict dialog, refuse to blindly overwrite the newer file!
                    if let expectedRemoteHash, !expectedRemoteHash.isEmpty,
                       !AppConfig.hashMatches(remoteHash, expectedRemoteHash) {
                        if let freshRemoteEnv = try? ConfigCrypto.inspectEnvelope(remoteData) {
                            outcome = .conflict(ConflictInfo(
                                localRevision: localEnv.revision,
                                localUpdatedAt: localEnv.updatedAt,
                                localDeviceID: localEnv.deviceID,
                                remoteRevision: freshRemoteEnv.revision,
                                remoteUpdatedAt: freshRemoteEnv.updatedAt,
                                remoteDeviceID: freshRemoteEnv.deviceID,
                                remoteData: remoteData,
                                cloudURL: cloudURL
                            ))
                        } else {
                            outcome = .failed(LocalizedMessage("cloud.svc.remote_changed_unsupported"))
                        }
                        return
                    }
                    // Preserve displaced remote file as an encrypted (or .bak) conflict backup before overwriting;
                    // abort overwrite if backup fails so no displaced vault is ever silently lost.
                    guard saveConflictBackup(remoteData, in: actualURL.deletingLastPathComponent(), label: "remote") != nil else {
                        outcome = .failed(LocalizedMessage("cloud.svc.conflict_backup_failed"))
                        return
                    }
                }
            }
            do {
                try SecureFile.writeAtomic(localEnvelopeData, to: actualURL)
                let now = makeISOFormatter().string(from: Date())
                outcome = .pushed(revision: localEnv.revision, hash: localHash, syncedAt: now)
            } catch {
                outcome = .failed(LocalizedMessage("cloud.svc.write_failed", error.localizedDescription))
            }
        }
        if let coordError {
            return .failed(LocalizedMessage("cloud.svc.coord_write_failed", coordError.localizedDescription))
        }
        return outcome
    }

    /// Inspects the iCloud Drive file and decides whether to pull, report conflict, push, or stay up to date.
    static func pull(
        localConfigData: Data?,
        storage: StorageConfig
    ) -> PullResult {
        guard let cloudURL = syncFileURL(for: storage) else {
            return .unavailable(LocalizedMessage("cloud.svc.dir_not_detected"))
        }
        if isEvictedPlaceholder(at: cloudURL) {
            return .downloadingPlaceholder
        }
        let remoteData: Data
        do {
            guard let read = try coordinatedRead(at: cloudURL) else {
                return .noRemoteFile
            }
            remoteData = read
        } catch {
            return .failed(LocalizedMessage("cloud.svc.read_remote_failed", error.localizedDescription))
        }
        let remoteEnv: EncryptedConfigEnvelope
        do {
            remoteEnv = try ConfigCrypto.inspectEnvelope(remoteData)
        } catch {
            return .failed(LocalizedMessage("cloud.svc.remote_invalid_envelope", error.localizedDescription))
        }

        let remoteHash = AppConfig.hashOf(remoteData)
        guard let localConfigData else {
            // No local encrypted config yet -> pull remote directly.
            return .pulled(
                envelope: remoteEnv,
                data: remoteData,
                hash: remoteHash,
                fromDifferentDevice: remoteEnv.deviceID != storage.deviceID
            )
        }
        let localEnv: EncryptedConfigEnvelope
        do {
            localEnv = try ConfigCrypto.inspectEnvelope(localConfigData)
        } catch {
            // Fail closed: NEVER silently overwrite an unreadable, plaintext, or future-v2 local file.
            return .failed(LocalizedMessage("cloud.svc.local_invalid_pull_paused", error.localizedDescription))
        }

        let localHash = AppConfig.hashOf(localConfigData)
        if localHash == remoteHash {
            return .upToDate
        }

        let conflictInfo = ConflictInfo(
            localRevision: localEnv.revision,
            localUpdatedAt: localEnv.updatedAt,
            localDeviceID: localEnv.deviceID,
            remoteRevision: remoteEnv.revision,
            remoteUpdatedAt: remoteEnv.updatedAt,
            remoteDeviceID: remoteEnv.deviceID,
            remoteData: remoteData,
            cloudURL: cloudURL
        )

        // First-time sync (or after directory change / re-encryption): both local and remote hold
        // distinct encrypted vaults with no common sync ancestor — ALWAYS surface explicit conflict
        // rather than silently wiping local wallets!
        if storage.lastSyncedEnvelopeHash.isEmpty {
            return .conflict(conflictInfo)
        }

        let localChangedSinceSync = !AppConfig.hashMatches(localHash, storage.lastSyncedEnvelopeHash)
        let remoteChangedSinceSync = !AppConfig.hashMatches(remoteHash, storage.lastSyncedEnvelopeHash)

        // True divergence: BOTH local and remote changed since last common sync point!
        if localChangedSinceSync && remoteChangedSinceSync {
            return .conflict(conflictInfo)
        }

        // Only local changed since last sync: only fast-forward push if local revision strictly advanced;
        // if local revision went backwards or stayed equal (e.g. Time Machine restore), surface conflict!
        if localChangedSinceSync && !remoteChangedSinceSync {
            return localEnv.revision > remoteEnv.revision ? .localAhead : .conflict(conflictInfo)
        }

        // Only remote changed since last sync: only fast-forward pull if remote revision strictly advanced;
        // if remote revision went backwards or stayed equal (e.g. remote rollback), surface conflict!
        if !localChangedSinceSync && remoteChangedSinceSync {
            if remoteEnv.revision > localEnv.revision {
                return .pulled(
                    envelope: remoteEnv,
                    data: remoteData,
                    hash: remoteHash,
                    fromDifferentDevice: remoteEnv.deviceID != storage.deviceID
                )
            }
            return .conflict(conflictInfo)
        }

        return .conflict(conflictInfo)
    }

    /// Saves a 0600 backup copy of displaced config bytes with a collision-resistant unique suffix.
    /// Strictly uses `.enc.json` ONLY when `data` is a verified encrypted envelope;
    /// otherwise saves as `.plaintext-<label>-<stamp>-<uid>.bak` so plaintext is never disguised as `.enc.json`.
    @discardableResult
    static func saveConflictBackup(_ data: Data, in directory: URL, label: String) -> URL? {
        let stamp = makeStampFormatter().string(from: Date())
        let uid = String(UUID().uuidString.prefix(6)).lowercased()
        let isEnc = ConfigCrypto.isEncryptedEnvelope(data)
        let name = isEnc
            ? "config.conflict-\(label)-\(stamp)-\(uid).enc.json"
            : "config.plaintext-\(label)-\(stamp)-\(uid).bak"
        let url = directory.appendingPathComponent(name)
        do {
            try SecureFile.writeAtomic(data, to: url)
            return url
        } catch {
            return nil
        }
    }
}
