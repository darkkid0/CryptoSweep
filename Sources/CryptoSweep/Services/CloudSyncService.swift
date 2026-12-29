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
        case unavailable(String)
        case failed(String)
    }

    enum PullResult {
        case upToDate
        case noRemoteFile
        case downloadingPlaceholder
        case pulled(envelope: EncryptedConfigEnvelope, data: Data, hash: String, fromDifferentDevice: Bool)
        case localAhead
        case conflict(ConflictInfo)
        case unavailable(String)
        case failed(String)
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

    static func syncDirectoryURL(for storage: StorageConfig) -> URL? {
        let custom = storage.customICloudDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        guard isDefaultICloudDriveAvailable else { return nil }
        return defaultICloudDriveRoot.appendingPathComponent(defaultSubfolderName, isDirectory: true)
    }

    static func syncFileURL(for storage: StorageConfig) -> URL? {
        syncDirectoryURL(for: storage)?.appendingPathComponent(cloudFileName)
    }

    /// Evicted iCloud Drive placeholder path (e.g. `.config.enc.json.icloud`).
    static func placeholderURL(for fileURL: URL) -> URL {
        fileURL.deletingLastPathComponent()
            .appendingPathComponent(".\(fileURL.lastPathComponent).icloud")
    }

    /// Returns true if the cloud file is currently evicted (placeholder `.icloud` exists or
    /// `ubiquitousItemDownloadingStatus == .notDownloaded`), and triggers an asynchronous download.
    static func isEvictedPlaceholder(at fileURL: URL) -> Bool {
        let fm = FileManager.default
        let placeholder = placeholderURL(for: fileURL)
        if !fm.fileExists(atPath: fileURL.path) && fm.fileExists(atPath: placeholder.path) {
            try? fm.startDownloadingUbiquitousItem(at: placeholder)
            return true
        }
        if fm.fileExists(atPath: fileURL.path),
           let vals = try? fileURL.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           vals.isUbiquitousItem == true,
           vals.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? fm.startDownloadingUbiquitousItem(at: fileURL)
            return true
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
    static func deleteCloudCopy(for storage: StorageConfig) {
        guard let cloudURL = syncFileURL(for: storage) else { return }
        let targets = [cloudURL, placeholderURL(for: cloudURL)]
        let fm = FileManager.default
        let coordinator = NSFileCoordinator(filePresenter: nil)
        for target in targets {
            guard fm.fileExists(atPath: target.path) else { continue }
            var coordError: NSError?
            coordinator.coordinate(writingItemAt: target, options: .forDeleting, error: &coordError) { actualURL in
                try? fm.removeItem(at: actualURL)
            }
        }
    }

    // MARK: - Push / Pull / Conflict Backup

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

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
            return .failed("必须先启用本地加密才能同步到 iCloud Drive")
        }
        guard let cloudURL = syncFileURL(for: storage) else {
            return .unavailable("未检测到 iCloud Drive 目录（请在系统设置开启 iCloud 云盘，或在下方手动选择同步目录）")
        }
        let localEnv: EncryptedConfigEnvelope
        do {
            localEnv = try ConfigCrypto.inspectEnvelope(localEnvelopeData)
        } catch {
            return .failed("拒绝同步未加密或格式无效的配置文件：\(error.localizedDescription)")
        }

        if isEvictedPlaceholder(at: cloudURL) {
            return .downloadingPlaceholder
        }

        let localHash = AppConfig.hashOf(localEnvelopeData)
        let dir = cloudURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return .failed("无法创建 iCloud 同步目录：\(error.localizedDescription)")
        }

        var coordError: NSError?
        var outcome: PushResult = .failed("协调写入未执行")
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
                    outcome = .failed("读取云端现有配置失败：\(error.localizedDescription)")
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
                        outcome = .failed("云端配置文件格式无效或来自更高版本，已中止覆盖以防丢失数据：\(error.localizedDescription)")
                        return
                    }
                    // Detect ANY remote divergence since last common sync point (even when deviceID matches,
                    // protecting cloned Macs, switched sync directories, and CLI-vs-GUI writes).
                    let remoteChangedSinceSync = storage.lastSyncedEnvelopeHash.isEmpty
                        || remoteHash != storage.lastSyncedEnvelopeHash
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
                    if let expectedRemoteHash, !expectedRemoteHash.isEmpty, remoteHash != expectedRemoteHash {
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
                            outcome = .failed("覆盖前检测到云端配置文件再次变化且格式不受支持，已中止覆盖")
                        }
                        return
                    }
                    // Preserve displaced remote file as an encrypted (or .bak) conflict backup before overwriting;
                    // abort overwrite if backup fails so no displaced vault is ever silently lost.
                    guard saveConflictBackup(remoteData, in: actualURL.deletingLastPathComponent(), label: "remote") != nil else {
                        outcome = .failed("冲突备份写入失败，已取消覆盖 iCloud 配置以防数据丢失")
                        return
                    }
                }
            }
            do {
                try SecureFile.writeAtomic(localEnvelopeData, to: actualURL)
                let now = isoFormatter.string(from: Date())
                outcome = .pushed(revision: localEnv.revision, hash: localHash, syncedAt: now)
            } catch {
                outcome = .failed("写入 iCloud Drive 失败：\(error.localizedDescription)")
            }
        }
        if let coordError {
            return .failed("协调写入 iCloud Drive 失败：\(coordError.localizedDescription)")
        }
        return outcome
    }

    /// Inspects the iCloud Drive file and decides whether to pull, report conflict, push, or stay up to date.
    static func pull(
        localConfigData: Data?,
        storage: StorageConfig
    ) -> PullResult {
        guard let cloudURL = syncFileURL(for: storage) else {
            return .unavailable("未检测到 iCloud Drive 目录")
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
            return .failed("读取 iCloud Drive 文件失败：\(error.localizedDescription)")
        }
        let remoteEnv: EncryptedConfigEnvelope
        do {
            remoteEnv = try ConfigCrypto.inspectEnvelope(remoteData)
        } catch {
            return .failed("iCloud 配置文件格式无效或非加密信封：\(error.localizedDescription)")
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
            return .failed("本地配置文件格式无效、为明文或来自更高版本，已暂停自动拉取以防覆盖：\(error.localizedDescription)")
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

        let localChangedSinceSync = localHash != storage.lastSyncedEnvelopeHash
        let remoteChangedSinceSync = remoteHash != storage.lastSyncedEnvelopeHash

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
        let stamp = stampFormatter.string(from: Date())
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
