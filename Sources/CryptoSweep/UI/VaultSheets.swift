import SwiftUI
import AppKit

// MARK: - Locked Vault Popover View

struct LockedVaultPopoverView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    var onRestoreFromICloud: () -> Void
    @State private var password = ""
    @State private var isUnlocking = false
    @State private var errorMessage: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 14) {
            IconWell(systemName: "lock.shield.fill", color: .accentColor, size: 52, iconScale: 0.48)
                .padding(.top, 8)

            VStack(spacing: 4) {
                Text(L("vault.locked_title"))
                    .font(.system(size: 16, weight: .semibold))
                Text(L("vault.locked_sub"))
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
                        PillTag(text: L("vault.icloud_tag"), color: .blue, icon: "icloud.fill")
                    }
                }
            }

            VStack(spacing: 10) {
                let canSubmitPassword = model.lockedEnvelope != nil
                SecureField("", text: $password, prompt: Text(canSubmitPassword ? L("vault.password_placeholder") : L("vault.corrupt_placeholder")))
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
                                Text(L("vault.unlocking"))
                            }
                        } else {
                            Label(L("vault.unlock_btn"), systemImage: "lock.open.fill")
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
                Label(L("vault.restore_link"), systemImage: "icloud.fill")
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
    @ObservedObject private var localeState = AppLocaleState.shared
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
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: "lock.shield.fill",
                tint: .accentColor,
                title: L("vault.enable_title"),
                subtitle: L("vault.enable_sub")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard(L("vault.set_password_section")) {
                        VStack(alignment: .leading, spacing: 10) {
                            AppSecureField(
                                placeholder: L("vault.new_password_placeholder", ConfigCrypto.minimumPasswordLength),
                                text: $password
                            )
                            .disabled(isWorking)

                            AppSecureField(
                                placeholder: L("vault.confirm_password_placeholder"),
                                text: $confirmPassword
                            )
                            .disabled(isWorking)

                            if !password.isEmpty {
                                HStack(spacing: 8) {
                                    Text(L("vault.strength"))
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                    PillTag(text: strength.label, color: strengthColor)
                                    if !confirmPassword.isEmpty && password != confirmPassword {
                                        Text(L("vault.mismatch"))
                                            .font(.system(size: 11))
                                            .foregroundColor(.red)
                                    }
                                    Spacer()
                                }
                            }
                        }
                        .padding(14)
                    }

                    SettingsSectionCard(L("vault.unlock_autolock_section")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(L("vault.remember_bio_toggle", model.biometryDisplayName), isOn: $rememberInKeychain)
                                .toggleStyle(AppSwitchStyle())
                                .disabled(isWorking)
                            Text(L("vault.remember_bio_sub", model.biometryDisplayName))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)

                        SettingsDivider()

                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("settings.idle_auto_lock"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.primary)
                            AppSegmentedControl(
                                selection: $autoLockMinutes,
                                options: [
                                    .init(value: 0, label: L("settings.autolock_off"), icon: "lock.open", tint: .secondary),
                                    .init(value: 5, label: L("settings.autolock_5m"), icon: "clock", tint: .accentColor),
                                    .init(value: 15, label: L("settings.autolock_15m"), icon: "clock", tint: .accentColor),
                                    .init(value: 30, label: L("settings.autolock_30m"), icon: "clock", tint: .accentColor),
                                    .init(value: 60, label: L("settings.autolock_60m"), icon: "clock", tint: .accentColor),
                                ],
                                compact: true
                            )
                            .disabled(isWorking)
                        }
                        .padding(14)
                    }

                    BannerCard(
                        style: .warning,
                        title: L("vault.keep_password_title"),
                        message: L("vault.keep_password_msg"),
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
                Button(L("common.cancel")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(L("vault.encrypting"))
                        }
                    } else {
                        Text(L("vault.enable_btn"))
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking || password.count < ConfigCrypto.minimumPasswordLength || password != confirmPassword)
            }
        }
        .frame(width: 520)
        .frame(minHeight: 490, maxHeight: 600)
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
            errorMessage = L("vault.err_mismatch")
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
    @ObservedObject private var localeState = AppLocaleState.shared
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
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: "key.fill",
                tint: .orange,
                title: L("vault.change_title"),
                subtitle: L("vault.change_sub")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard(L("vault.verify_new_section")) {
                        VStack(alignment: .leading, spacing: 10) {
                            AppSecureField(placeholder: L("vault.current_password"), text: $currentPassword)
                                .disabled(isWorking)
                            AppSecureField(
                                placeholder: L("vault.new_password_placeholder", ConfigCrypto.minimumPasswordLength),
                                text: $newPassword
                            )
                            .disabled(isWorking)
                            AppSecureField(placeholder: L("vault.confirm_new_password"), text: $confirmPassword)
                                .disabled(isWorking)

                            if !newPassword.isEmpty {
                                HStack(spacing: 8) {
                                    Text(L("vault.new_strength"))
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                    PillTag(text: strength.label, color: strengthColor)
                                    if !confirmPassword.isEmpty && newPassword != confirmPassword {
                                        Text(L("vault.mismatch"))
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
                            message: L("vault.change_icloud_note"),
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
                Button(L("common.cancel")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(L("vault.reencrypting"))
                        }
                    } else {
                        Text(L("vault.confirm_change"))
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
    @ObservedObject private var localeState = AppLocaleState.shared
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var deleteCloudCopy = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: "lock.open.fill",
                tint: .orange,
                title: L("vault.disable_title"),
                subtitle: L("vault.disable_sub")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard(L("vault.verify_current_section")) {
                        VStack(alignment: .leading, spacing: 12) {
                            AppSecureField(placeholder: L("vault.enter_current_password"), text: $currentPassword) {
                                if !currentPassword.isEmpty && !isWorking {
                                    submit()
                                }
                            }
                            .disabled(isWorking)

                            if model.storageConfig.iCloudSyncEnabled {
                                Toggle(L("vault.delete_cloud_copy"), isOn: $deleteCloudCopy)
                                    .toggleStyle(AppSwitchStyle())
                                    .disabled(isWorking)
                            }
                        }
                        .padding(14)
                    }

                    BannerCard(
                        style: .warning,
                        title: L("vault.security_tip"),
                        message: L("vault.disable_warn"),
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
                Button(L("common.cancel")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(L("vault.restoring_plain"))
                        }
                    } else {
                        Text(L("vault.confirm_disable"))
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
    @ObservedObject private var localeState = AppLocaleState.shared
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
            return L("vault.dir_invalid", err)
        }
        return CloudSyncService.syncFileURL(for: previewStorageConfig)?.path
            ?? L("vault.dir_not_detected")
    }

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: "icloud.fill",
                tint: .blue,
                title: L("vault.restore_title"),
                subtitle: L("vault.restore_sub")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsSectionCard(L("vault.icloud_source_section")) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(cloudPathDisplay)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(customDirectoryValidationError != nil ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            HStack(spacing: 8) {
                                Button(L("vault.choose_sync_dir")) {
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
                                    Button(L("settings.reset_default_dir")) {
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

                    SettingsSectionCard(L("vault.enter_decrypt_section")) {
                        AppSecureField(placeholder: L("vault.enter_icloud_password"), text: $password)
                            .disabled(isWorking)
                            .padding(14)
                    }

                    BannerCard(
                        style: .info,
                        message: L("vault.restore_backup_note"),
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
                Button(L("common.cancel")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button {
                    submit()
                } label: {
                    if isWorking {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text(L("vault.decrypting_restore"))
                        }
                    } else {
                        Text(L("vault.restore_btn"))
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
    @ObservedObject private var localeState = AppLocaleState.shared
    @Environment(\.dismiss) private var dismiss
    @State private var remotePassword = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        let _ = localeState.revision
        let needsRemotePassword = model.conflictRequiresRemotePassword
        VStack(spacing: 0) {
            SheetHeader(
                icon: "exclamationmark.icloud",
                tint: .orange,
                title: L("vault.conflict_title"),
                subtitle: needsRemotePassword
                    ? L("vault.conflict_sub_rekey")
                    : L("vault.conflict_sub_same")
            )

            ScrollView {
                VStack(spacing: 12) {
                    if let conflict = model.pendingCloudConflict {
                        HStack(spacing: 10) {
                            versionCard(
                                title: L("vault.local_version"),
                                revision: conflict.localRevision,
                                updatedAt: conflict.localUpdatedAt,
                                deviceID: conflict.localDeviceID,
                                accent: .accentColor
                            )
                            versionCard(
                                title: L("vault.remote_version"),
                                revision: conflict.remoteRevision,
                                updatedAt: conflict.remoteUpdatedAt,
                                deviceID: conflict.remoteDeviceID,
                                accent: .blue
                            )
                        }

                        if needsRemotePassword {
                            SettingsSectionCard(L("vault.verify_remote_title")) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(L("vault.verify_remote_desc"))
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    AppSecureField(placeholder: L("vault.enter_remote_password"), text: $remotePassword) {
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
                                message: L("vault.conflict_busy_transfer"),
                                selectable: false
                            )
                        }

                        if let err = errorMessage {
                            BannerCard(style: .error, message: err, selectable: false)
                        }

                        BannerCard(
                            style: .info,
                            message: L("vault.conflict_backup_note"),
                            selectable: false
                        )
                    } else {
                        Text(L("vault.no_pending_conflict"))
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)
                            .padding(.vertical, 24)
                    }
                }
                .padding(18)
            }
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                Button(L("vault.decide_later")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Spacer(minLength: 8)
                if model.pendingCloudConflict != nil {
                    Button(L("vault.use_local_overwrite")) {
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
                                    Text(L("vault.verifying_decrypt"))
                                }
                            } else {
                                Text(L("vault.verify_and_use_remote"))
                            }
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .disabled(model.isTransferBusy || isWorking || remotePassword.isEmpty)
                    } else {
                        Button(L("vault.use_remote")) {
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
        .frame(width: 560)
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
            Text(L("vault.updated_time", updatedAt))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(2)
            Text(L("vault.device_id", String(deviceID.prefix(8))))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 10)
    }
}
