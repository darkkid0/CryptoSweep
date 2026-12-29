import SwiftUI
import AppKit

// MARK: - Locked Vault Popover View

struct LockedVaultPopoverView: View {
    @ObservedObject var model: AppModel
    var onRestoreFromICloud: () -> Void
    @State private var password = ""
    @State private var isUnlocking = false
    @State private var errorMessage: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(spacing: 14) {
            IconWell(systemName: "lock.shield.fill", color: .accentColor, size: 52, iconScale: 0.48)
                .padding(.top, 8)

            VStack(spacing: 4) {
                Text("CryptoSweep 已锁定")
                    .font(.system(size: 16, weight: .semibold))
                Text("本地配置文件已启用 AES-256-GCM 整文件加密，解锁后恢复余额监控与自动转账。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)

            if let env = model.lockedEnvelope {
                HStack(spacing: 6) {
                    PillTag(text: "AES-256-GCM", color: .accentColor)
                    PillTag(text: "rev #\(env.revision)", color: .secondary)
                    if model.storageConfig.iCloudSyncEnabled {
                        PillTag(text: "iCloud 同步", color: .blue, icon: "icloud.fill")
                    }
                }
            }

            VStack(spacing: 10) {
                let canSubmitPassword = model.lockedEnvelope != nil
                SecureField("", text: $password, prompt: Text(canSubmitPassword ? "输入主密码解锁…" : "配置文件损坏或版本不受支持，无法解锁"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .focused($passwordFocused)
                    .disabled(isUnlocking || !canSubmitPassword)
                    .onSubmit {
                        if canSubmitPassword { submitPasswordUnlock() }
                    }
                    .appInputChrome(focused: passwordFocused, height: 32)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onTapGesture {
                        if !isUnlocking && canSubmitPassword && !passwordFocused { passwordFocused = true }
                    }

                HStack(spacing: 8) {
                    if model.canUnlockWithBiometrics {
                        Button {
                            submitBiometricUnlock()
                        } label: {
                            Label(model.biometryDisplayName, systemImage: model.biometrySystemImage)
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                        .disabled(isUnlocking)
                    }

                    Button {
                        submitPasswordUnlock()
                    } label: {
                        if isUnlocking {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("正在解锁…")
                            }
                        } else {
                            Label("解锁配置", systemImage: "lock.open.fill")
                        }
                    }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular, fullWidth: true))
                    .disabled(isUnlocking || !canSubmitPassword || password.isEmpty)
                }
            }
            .padding(14)
            .surfaceCard(cornerRadius: 11)

            if let err = errorMessage ?? model.configLoadError {
                BannerCard(style: .error, message: err, selectable: false)
            }

            Button {
                onRestoreFromICloud()
            } label: {
                Label("从 iCloud Drive 恢复其他设备的最新加密配置…", systemImage: "icloud.fill")
            }
            .buttonStyle(AppButtonStyle(.subtle, size: .compact))
            .disabled(isUnlocking)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .onAppear {
            passwordFocused = true
        }
        .onDisappear {
            if !model.isAuthenticatingBiometrics {
                password = ""
                errorMessage = nil
            }
        }
    }

    private func refocusPasswordField(reactivate: Bool) {
        // Defer @FocusState assignment to the next main runloop pass AFTER `.disabled(isUnlocking)`
        // re-enables NSSecureTextField so macOS 13 SwiftUI does not drop makeFirstResponder.
        DispatchQueue.main.async {
            if reactivate {
                model.reactivatePopoverForPasswordInput()
            }
            passwordFocused = true
        }
        if reactivate {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                if model.isLocked && !isUnlocking {
                    model.reactivatePopoverForPasswordInput()
                    passwordFocused = true
                }
            }
        }
    }

    private func submitPasswordUnlock() {
        guard !isUnlocking, !password.isEmpty else { return }
        let entered = password
        isUnlocking = true
        errorMessage = nil
        Task {
            let err = await model.unlock(password: entered)
            isUnlocking = false
            if let err {
                errorMessage = err
                refocusPasswordField(reactivate: false)
            } else {
                password = ""
            }
        }
    }

    private func submitBiometricUnlock() {
        guard !isUnlocking else { return }
        isUnlocking = true
        errorMessage = nil
        Task {
            let err = await model.unlockWithBiometrics()
            isUnlocking = false
            if let err {
                errorMessage = err
                refocusPasswordField(reactivate: true)
            } else if model.isLocked {
                // User cancelled Touch ID -> re-activate popover window and focus password field cleanly.
                refocusPasswordField(reactivate: true)
            } else {
                password = ""
            }
        }
    }
}

// MARK: - Enable Encryption Sheet

struct EnableEncryptionSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var rememberInKeychain = true
    @State private var autoLockMinutes = 15
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var strength: ConfigCrypto.PasswordStrength {
        ConfigCrypto.evaluatePasswordStrength(password)
    }

    private var strengthColor: Color {
        switch strength {
        case .weak: return .red
        case .fair: return .orange
        case .strong: return .green
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "lock.shield.fill",
                tint: .accentColor,
                title: "启用本地配置文件加密",
                subtitle: "使用 PBKDF2-HMAC-SHA512 (600,000 轮) + AES-256-GCM 保护全部钱包与配置"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard("设置主密码") {
                        VStack(alignment: .leading, spacing: 10) {
                            AppSecureField(
                                placeholder: "新主密码（至少 \(ConfigCrypto.minimumPasswordLength) 位）",
                                text: $password
                            )
                            .disabled(isWorking)

                            AppSecureField(
                                placeholder: "再次确认主密码",
                                text: $confirmPassword
                            )
                            .disabled(isWorking)

                            if !password.isEmpty {
                                HStack(spacing: 8) {
                                    Text("密码强度")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                    PillTag(text: strength.label, color: strengthColor)
                                    if !confirmPassword.isEmpty && password != confirmPassword {
                                        Text("两次输入不一致")
                                            .font(.system(size: 11))
                                            .foregroundColor(.red)
                                    }
                                    Spacer()
                                }
                            }
                        }
                        .padding(14)
                    }

                    SettingsSectionCard("解锁与自动锁定") {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("使用 \(model.biometryDisplayName) 记住解锁密钥（本机钥匙串）", isOn: $rememberInKeychain)
                                .toggleStyle(AppSwitchStyle())
                                .disabled(isWorking)
                            Text("开启后启动或解锁时可通过 \(model.biometryDisplayName) 快速验证；不会在云端或磁盘明文保存主密码。")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)

                        SettingsDivider()

                        SettingsRow("空闲自动锁定") {
                            AppSegmentedControl(
                                selection: $autoLockMinutes,
                                options: [
                                    .init(value: 0, label: "关闭", icon: "lock.open", tint: .secondary),
                                    .init(value: 5, label: "5分", icon: "clock", tint: .accentColor),
                                    .init(value: 15, label: "15分", icon: "clock", tint: .accentColor),
                                    .init(value: 30, label: "30分", icon: "clock", tint: .accentColor),
                                    .init(value: 60, label: "60分", icon: "clock", tint: .accentColor),
                                ],
                                compact: true
                            )
                            .disabled(isWorking)
                        }
                    }

                    BannerCard(
                        style: .warning,
                        title: "请务必妥善离线保管主密码",
                        message: "主密码采用单向派生，忘记后无法找回。启用整文件加密后，所有密钥将统一加密保存在 config.json 密文信封中（若之前开启了单字段钥匙串分离模式，将在回读自检通过后自动合并）。",
                        selectable: false
                    )
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                if let err = errorMessage {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                            .lineLimit(2)
                            .help(err)
                    }
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("正在加密…")
                        }
                    } else {
                        Text("启用加密")
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking || password.count < ConfigCrypto.minimumPasswordLength || password != confirmPassword)
            }
        }
        .frame(width: 500)
        .frame(minHeight: 470, maxHeight: 580)
        .interactiveDismissDisabled(isWorking)
        .onDisappear {
            password = ""
            confirmPassword = ""
        }
    }

    private func submit() {
        guard !isWorking else { return }
        guard password.count >= ConfigCrypto.minimumPasswordLength else {
            errorMessage = ConfigCryptoError.weakPassword(minLength: ConfigCrypto.minimumPasswordLength).localizedDescription
            return
        }
        guard password == confirmPassword else {
            errorMessage = "两次输入的主密码不一致"
            return
        }
        isWorking = true
        errorMessage = nil
        let pwd = password
        let remember = rememberInKeychain
        let autoLock = autoLockMinutes
        Task {
            let err = await model.enableEncryption(password: pwd, rememberInKeychain: remember, autoLockMinutes: autoLock)
            isWorking = false
            if let err {
                errorMessage = err
            } else {
                password = ""
                confirmPassword = ""
                dismiss()
            }
        }
    }
}

// MARK: - Change Master Password Sheet

struct ChangePasswordSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var strength: ConfigCrypto.PasswordStrength {
        ConfigCrypto.evaluatePasswordStrength(newPassword)
    }

    private var strengthColor: Color {
        switch strength {
        case .weak: return .red
        case .fair: return .orange
        case .strong: return .green
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "key.fill",
                tint: .orange,
                title: "修改配置文件主密码",
                subtitle: "将使用全新随机盐值重新加密配置，并通过回读自检后生效"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard("验证与新密码") {
                        VStack(alignment: .leading, spacing: 10) {
                            AppSecureField(placeholder: "当前主密码", text: $currentPassword)
                                .disabled(isWorking)
                            AppSecureField(
                                placeholder: "新主密码（至少 \(ConfigCrypto.minimumPasswordLength) 位）",
                                text: $newPassword
                            )
                            .disabled(isWorking)
                            AppSecureField(placeholder: "再次确认新主密码", text: $confirmPassword)
                                .disabled(isWorking)

                            if !newPassword.isEmpty {
                                HStack(spacing: 8) {
                                    Text("新密码强度")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                    PillTag(text: strength.label, color: strengthColor)
                                    if !confirmPassword.isEmpty && newPassword != confirmPassword {
                                        Text("两次输入不一致")
                                            .font(.system(size: 11))
                                            .foregroundColor(.red)
                                    }
                                    Spacer()
                                }
                            }
                        }
                        .padding(14)
                    }

                    if model.storageConfig.iCloudSyncEnabled {
                        BannerCard(
                            style: .info,
                            message: "改密后会自动同步新密文到 iCloud Drive；其他已同步的 Mac 在拉取更新后将提示输入新主密码重新解锁。",
                            selectable: false
                        )
                    }
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                if let err = errorMessage {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                            .lineLimit(2)
                            .help(err)
                    }
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("正在重加密…")
                        }
                    } else {
                        Text("确认修改")
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking || currentPassword.isEmpty || newPassword.count < ConfigCrypto.minimumPasswordLength || newPassword != confirmPassword)
            }
        }
        .frame(width: 480)
        .frame(minHeight: 370, maxHeight: 490)
        .interactiveDismissDisabled(isWorking)
        .onDisappear {
            currentPassword = ""
            newPassword = ""
            confirmPassword = ""
        }
    }

    private func submit() {
        guard !isWorking else { return }
        guard !currentPassword.isEmpty,
              newPassword.count >= ConfigCrypto.minimumPasswordLength,
              newPassword == confirmPassword else { return }
        isWorking = true
        errorMessage = nil
        let cur = currentPassword
        let next = newPassword
        Task {
            let err = await model.changeMasterPassword(currentPassword: cur, newPassword: next)
            isWorking = false
            if let err {
                errorMessage = err
            } else {
                currentPassword = ""
                newPassword = ""
                confirmPassword = ""
                dismiss()
            }
        }
    }
}

// MARK: - Disable Encryption Sheet

struct DisableEncryptionSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var deleteCloudCopy = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "lock.open.fill",
                tint: .orange,
                title: "关闭本地加密（恢复明文）",
                subtitle: "验证主密码后将把 config.json 恢复为本地 0600 明文 JSON"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard("验证当前主密码") {
                        VStack(alignment: .leading, spacing: 12) {
                            AppSecureField(placeholder: "输入当前主密码", text: $currentPassword) {
                                if !currentPassword.isEmpty && !isWorking {
                                    submit()
                                }
                            }
                            .disabled(isWorking)

                            if model.storageConfig.iCloudSyncEnabled {
                                Toggle("同时删除 iCloud Drive 中的加密副本 (config.enc.json)", isOn: $deleteCloudCopy)
                                    .toggleStyle(AppSwitchStyle())
                                    .disabled(isWorking)
                            }
                        }
                        .padding(14)
                    }

                    BannerCard(
                        style: .warning,
                        title: "安全提示",
                        message: "关闭加密后，iCloud Drive 同步将自动关闭（绝不向 iCloud 上传明文私钥），本地 config.json 将以 0600 权限明文保存。",
                        selectable: false
                    )
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                if let err = errorMessage {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                            .lineLimit(2)
                            .help(err)
                    }
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("正在恢复明文…")
                        }
                    } else {
                        Text("确认关闭加密")
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular, accent: .orange))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking || currentPassword.isEmpty)
            }
        }
        .frame(width: 480)
        .frame(minHeight: 330, maxHeight: 430)
        .interactiveDismissDisabled(isWorking)
        .onDisappear {
            currentPassword = ""
        }
    }

    private func submit() {
        guard !isWorking, !currentPassword.isEmpty else { return }
        isWorking = true
        errorMessage = nil
        let cur = currentPassword
        let delCloud = deleteCloudCopy
        Task {
            let err = await model.disableEncryption(currentPassword: cur, deleteCloudCopy: delCloud)
            isWorking = false
            if let err {
                errorMessage = err
            } else {
                currentPassword = ""
                dismiss()
            }
        }
    }
}

// MARK: - Restore from iCloud Sheet

struct RestoreFromICloudSheet: View {
    @ObservedObject var model: AppModel
    var onRestored: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var draftCustomDirectoryPath: String
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    init(model: AppModel, onRestored: (() -> Void)? = nil) {
        self.model = model
        self.onRestored = onRestored
        self._draftCustomDirectoryPath = State(initialValue: model.storageConfig.customICloudDirectoryPath)
    }

    private var previewStorageConfig: StorageConfig {
        var copy = model.storageConfig
        copy.customICloudDirectoryPath = draftCustomDirectoryPath
        return copy
    }

    private var customDirectoryValidationError: String? {
        let trimmed = draftCustomDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CloudSyncService.validateCustomDirectoryPath(trimmed).error
    }

    private var cloudPathDisplay: String {
        if let err = customDirectoryValidationError {
            return "所选目录无效：\(err)"
        }
        return CloudSyncService.syncFileURL(for: previewStorageConfig)?.path
            ?? "未检测到默认 iCloud Drive 目录，请点击「选择目录…」指定"
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "icloud.fill",
                tint: .blue,
                title: "从 iCloud Drive 恢复加密配置",
                subtitle: "在新 Mac 上导入并解密已同步的 config.enc.json"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard("iCloud 源文件") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(cloudPathDisplay)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(customDirectoryValidationError != nil ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            HStack(spacing: 8) {
                                Button("选择同步目录…") {
                                    errorMessage = nil
                                    model.chooseDirectoryPanel { url in
                                        if let url {
                                            if let pathErr = CloudSyncService.validateCustomDirectoryPath(url.path).error {
                                                errorMessage = pathErr
                                            } else {
                                                draftCustomDirectoryPath = url.path
                                            }
                                        }
                                    }
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                                .disabled(isWorking)

                                if !draftCustomDirectoryPath.isEmpty {
                                    Button("恢复默认目录") {
                                        errorMessage = nil
                                        draftCustomDirectoryPath = ""
                                    }
                                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                                    .disabled(isWorking)
                                }
                                Spacer()
                            }
                        }
                        .padding(14)
                    }

                    SettingsSectionCard("输入主密码解密") {
                        AppSecureField(placeholder: "输入该 iCloud 加密配置的主密码", text: $password)
                            .disabled(isWorking)
                            .padding(14)
                    }

                    BannerCard(
                        style: .info,
                        message: "恢复前会自动备份本机现有配置文件。如果云端配置开启了自动转账总开关，恢复后本机将默认暂停自动转账以防双机并发，确认后可一键开启。",
                        selectable: false
                    )
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                if let err = errorMessage {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                            .lineLimit(2)
                            .help(err)
                    }
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("正在解密恢复…")
                        }
                    } else {
                        Text("恢复配置")
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking || password.isEmpty || CloudSyncService.syncFileURL(for: previewStorageConfig) == nil)
            }
        }
        .frame(width: 500)
        .frame(minHeight: 410, maxHeight: 510)
        .interactiveDismissDisabled(isWorking)
        .onDisappear {
            password = ""
        }
    }

    private func submit() {
        guard !isWorking, !password.isEmpty else { return }
        isWorking = true
        errorMessage = nil
        let pwd = password
        let dirOverride = draftCustomDirectoryPath
        Task {
            let err = await model.restoreFromICloud(password: pwd, customDirectoryPath: dirOverride)
            isWorking = false
            if let err {
                errorMessage = err
            } else {
                password = ""
                onRestored?()
                dismiss()
            }
        }
    }
}

// MARK: - iCloud Sync Conflict Resolution Sheet

struct CloudConflictSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var remotePassword = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        let needsRemotePassword = model.conflictRequiresRemotePassword
        VStack(spacing: 0) {
            SheetHeader(
                icon: "exclamationmark.icloud",
                tint: .orange,
                title: "处理 iCloud 配置同步冲突",
                subtitle: needsRemotePassword
                    ? "云端配置使用了不同的主密码或盐值；验证云端主密码后才可采用云端版本"
                    : "检测到本机与另一台设备同时修改了加密配置，请选择要保留的版本"
            )

            ScrollView {
                VStack(spacing: 12) {
                    if let conflict = model.pendingCloudConflict {
                        HStack(spacing: 10) {
                            versionCard(
                                title: "本机版本",
                                revision: conflict.localRevision,
                                updatedAt: conflict.localUpdatedAt,
                                deviceID: conflict.localDeviceID,
                                accent: .accentColor
                            )
                            versionCard(
                                title: "iCloud 云端版本",
                                revision: conflict.remoteRevision,
                                updatedAt: conflict.remoteUpdatedAt,
                                deviceID: conflict.remoteDeviceID,
                                accent: .blue
                            )
                        }

                        if needsRemotePassword {
                            SettingsSectionCard("验证云端版本主密码") {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("另一台设备可能修改了主密码，或同步目录中存在另一份加密配置。为防止未鉴权文件覆盖本机，请输入云端配置的主密码进行解密验证：")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    AppSecureField(placeholder: "输入 iCloud 云端版本主密码", text: $remotePassword) {
                                        if !remotePassword.isEmpty && !isWorking && !model.isTransferBusy {
                                            applyRemoteWithPassword()
                                        }
                                    }
                                    .disabled(isWorking)
                                }
                                .padding(12)
                            }
                        }

                        if model.isTransferBusy {
                            BannerCard(
                                style: .warning,
                                message: "当前正在执行链上转账，请等待转账完成后再处理同步冲突。",
                                selectable: false
                            )
                        }

                        if let err = errorMessage {
                            BannerCard(style: .error, message: err, selectable: false)
                        }

                        BannerCard(
                            style: .info,
                            message: "无论选择哪一方，被替换的旧版本都会先以加密副本（config.conflict-*.enc.json）自动备份保留，绝不丢数据。",
                            selectable: false
                        )
                    } else {
                        Text("当前已无待处理冲突。")
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                            .padding(.vertical, 24)
                    }
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                Button("稍后决定") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Spacer(minLength: 8)
                if model.pendingCloudConflict != nil {
                    Button("用本机覆盖 iCloud") {
                        if let err = model.resolveCloudConflict(useRemote: false) {
                            errorMessage = err
                        } else {
                            dismiss()
                        }
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .disabled(model.isTransferBusy || isWorking)

                    if needsRemotePassword {
                        Button {
                            applyRemoteWithPassword()
                        } label: {
                            if isWorking {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text("验证解密中…")
                                }
                            } else {
                                Text("验证密码并采用 iCloud")
                            }
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .disabled(model.isTransferBusy || isWorking || remotePassword.isEmpty)
                    } else {
                        Button("采用 iCloud 版本") {
                            if let err = model.resolveCloudConflict(useRemote: true) {
                                errorMessage = err
                            } else {
                                dismiss()
                            }
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .disabled(model.isTransferBusy || isWorking)
                    }
                }
            }
        }
        .frame(width: 520)
        .frame(minHeight: needsRemotePassword ? 400 : 320, maxHeight: 520)
        .interactiveDismissDisabled(isWorking)
        .onDisappear {
            remotePassword = ""
        }
    }

    private func applyRemoteWithPassword() {
        guard !isWorking, !remotePassword.isEmpty else { return }
        isWorking = true
        errorMessage = nil
        let pwd = remotePassword
        Task {
            let err = await model.resolveCloudConflictWithRemotePassword(password: pwd)
            isWorking = false
            if let err {
                errorMessage = err
            } else {
                remotePassword = ""
                dismiss()
            }
        }
    }

    private func versionCard(title: String, revision: Int, updatedAt: String, deviceID: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                PillTag(text: "rev #\(revision)", color: accent)
            }
            Text("更新时间：\(updatedAt)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(2)
            Text("设备 ID：\(String(deviceID.prefix(8)))…")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 10)
    }
}
