import Foundation
import Combine

// MARK: - Standalone Locale JSON Schema

/// Structure of each standalone locale file under `Resources/Locales/<code>.json`.
/// Adding a new language requires ONLY adding a new `.json` file to `Resources/Locales/`
/// with matching keys — no Swift source changes needed.
struct LocalePack: Codable, Equatable {
    let code: String
    let name: String
    let englishName: String
    let strings: [String: String]
}

struct LocaleOption: Identifiable, Equatable, Hashable {
    var id: String { code }
    let code: String
    let nativeName: String
    let englishName: String
}

// MARK: - MainActor SwiftUI Reactive Bridge

@MainActor
final class AppLocaleState: ObservableObject {
    static let shared = AppLocaleState()

    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var selectedCode: String
    @Published private(set) var activeCode: String

    /// Optional hook invoked whenever the active language changes (used by AppDelegate to rebuild NSMenu & status bar).
    var onLanguageChange: (@MainActor () -> Void)?

    private init() {
        let mgr = LocalizationManager.shared
        self.selectedCode = mgr.selectedLanguageCode
        self.activeCode = mgr.activeLanguageCode
    }

    func notifyChanged(selected: String, active: String) {
        self.selectedCode = selected
        self.activeCode = active
        self.revision &+= 1
        onLanguageChange?()
    }
}

// MARK: - Thread-Safe Localization Manager

final class LocalizationManager: @unchecked Sendable {
    static let shared = LocalizationManager()
    static let systemLanguageCode = "system"
    static let userDefaultsKey = "cryptosweep.preferredLanguage"

    /// Canonical display priority for the 14 built-in mainstream languages;
    /// any additional `.json` files placed in `Resources/Locales/` automatically follow alphabetically.
    private static let preferredOrder = [
        "zh-Hans", "zh-Hant", "en", "ja", "ko", "es",
        "fr", "de", "pt-BR", "ru", "it", "vi", "tr", "id"
    ]

    private let lock = NSLock()
    private let defaultsLock = NSLock()
    private var packsByCode: [String: LocalePack] = [:]
    private var orderedOptions: [LocaleOption] = []
    private var _selectedCode: String = systemLanguageCode
    private var _activeCode: String = "zh-Hans"

    private init() {
        loadBundledLocales()
        let saved = UserDefaults.standard.string(forKey: Self.userDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? Self.systemLanguageCode
        if saved.isEmpty || saved.lowercased() == Self.systemLanguageCode {
            _selectedCode = Self.systemLanguageCode
        } else {
            _selectedCode = canonicalLoadedCodeLocked(saved) ?? Self.systemLanguageCode
        }
        _activeCode = resolveEffectiveCode(for: _selectedCode, preferredLanguages: Locale.preferredLanguages)
    }

    /// Discovers and loads every standalone `*.json` file in the bundled `Locales/` directory.
    private func loadBundledLocales() {
        var urls: [URL] = []
        if let found = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Locales") {
            urls.append(contentsOf: found)
        }
        if urls.isEmpty, let resURL = Bundle.module.resourceURL {
            let dir = resURL.appendingPathComponent("Locales", isDirectory: true)
            if let entries = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                urls.append(contentsOf: entries.filter { $0.pathExtension.lowercased() == "json" })
            }
        }
        urls.sort { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        let decoder = JSONDecoder()
        var loaded: [String: LocalePack] = [:]
        var seenLowerCodes: Set<String> = []
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let rawPack = try? decoder.decode(LocalePack.self, from: data) else {
                continue
            }
            let code = rawPack.code.trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerCode = code.lowercased()
            guard !code.isEmpty,
                  lowerCode != Self.systemLanguageCode,
                  !seenLowerCodes.contains(lowerCode) else {
                continue
            }
            seenLowerCodes.insert(lowerCode)
            let rawEnglish = rawPack.englishName.trimmingCharacters(in: .whitespacesAndNewlines)
            let englishName = rawEnglish.isEmpty ? code : rawEnglish
            let rawName = rawPack.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = rawName.isEmpty ? englishName : rawName
            let normalizedPack = LocalePack(
                code: code,
                name: displayName,
                englishName: englishName,
                strings: rawPack.strings
            )
            loaded[code] = normalizedPack
        }
        packsByCode = loaded

        let priorityIndex = Dictionary(uniqueKeysWithValues: Self.preferredOrder.enumerated().map { ($1, $0) })
        orderedOptions = loaded.values
            .map { LocaleOption(code: $0.code, nativeName: $0.name, englishName: $0.englishName) }
            .sorted { a, b in
                let pa = priorityIndex[a.code] ?? Int.max
                let pb = priorityIndex[b.code] ?? Int.max
                if pa != pb { return pa < pb }
                return a.code.localizedCaseInsensitiveCompare(b.code) == .orderedAscending
            }
    }

    var availableLocales: [LocaleOption] {
        lock.lock()
        defer { lock.unlock() }
        return orderedOptions
    }

    var allPacks: [String: LocalePack] {
        lock.lock()
        defer { lock.unlock() }
        return packsByCode
    }

    var selectedLanguageCode: String {
        lock.lock()
        defer { lock.unlock() }
        return _selectedCode
    }

    var activeLanguageCode: String {
        lock.lock()
        defer { lock.unlock() }
        return _activeCode
    }

    /// Normalizes a configured language choice case-insensitively to `"system"` or a loaded canonical locale code.
    func canonicalLanguageChoice(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != Self.systemLanguageCode else {
            return Self.systemLanguageCode
        }
        lock.lock()
        defer { lock.unlock() }
        return canonicalLoadedCodeLocked(trimmed) ?? Self.systemLanguageCode
    }

    private func canonicalLoadedCodeLocked(_ trimmed: String) -> String? {
        if packsByCode[trimmed] != nil { return trimmed }
        let lower = trimmed.lowercased()
        return packsByCode.keys.first(where: { $0.lowercased() == lower })
    }

    private func currentLanguageSnapshot() -> (selected: String, active: String) {
        lock.lock()
        defer { lock.unlock() }
        return (_selectedCode, _activeCode)
    }

    /// Switches the active language immediately and notifies SwiftUI views & AppKit menus.
    func setLanguage(_ code: String, persistToDefaults: Bool = true) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let nextSelected: String
        if trimmed.isEmpty || trimmed.lowercased() == Self.systemLanguageCode {
            nextSelected = Self.systemLanguageCode
        } else {
            nextSelected = canonicalLoadedCodeLocked(trimmed) ?? Self.systemLanguageCode
        }
        let nextActive = resolveEffectiveCode(for: nextSelected, preferredLanguages: Locale.preferredLanguages)
        let changed = (nextSelected != _selectedCode || nextActive != _activeCode)
        _selectedCode = nextSelected
        _activeCode = nextActive
        lock.unlock()

        if persistToDefaults {
            // Serialize UserDefaults persistence on a separate lock (lock order: defaultsLock -> lock)
            // so `lock` is never held across UserDefaults notifications while preventing stale overwrites.
            defaultsLock.lock()
            let latestSelected = currentLanguageSnapshot().selected
            UserDefaults.standard.set(latestSelected, forKey: Self.userDefaultsKey)
            defaultsLock.unlock()
        }

        if changed {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    let latest = self.currentLanguageSnapshot()
                    AppLocaleState.shared.notifyChanged(selected: latest.selected, active: latest.active)
                }
            } else {
                Task { @MainActor in
                    let latest = self.currentLanguageSnapshot()
                    AppLocaleState.shared.notifyChanged(selected: latest.selected, active: latest.active)
                }
            }
        }
    }

    /// Resolves `"system"` against macOS `preferredLanguages` and available standalone locale packs.
    static func resolveSystemLanguage(
        preferredLanguages: [String],
        availableCodes: Set<String>
    ) -> String {
        let lowerMap = Dictionary(availableCodes.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for raw in preferredLanguages {
            let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
            let lower = norm.lowercased()
            if let exact = lowerMap[lower] {
                return exact
            }
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
                if let hant = lowerMap["zh-hant"] { return hant }
                if let hans = lowerMap["zh-hans"] { return hans }
            }
            if lower.hasPrefix("zh") {
                if let hans = lowerMap["zh-hans"] { return hans }
            }
            let primary = lower.split(separator: "-").first.map(String.init) ?? lower
            if let primaryMatch = lowerMap[primary] {
                return primaryMatch
            }
            // Match any locale whose primary subtag equals `primary` (e.g. `fr` -> `fr-FR`).
            if let prefixMatch = availableCodes.sorted().first(where: {
                $0.lowercased().split(separator: "-").first.map(String.init) == primary
            }) {
                return prefixMatch
            }
        }
        if availableCodes.contains("en") { return "en" }
        if availableCodes.contains("zh-Hans") { return "zh-Hans" }
        return availableCodes.sorted().first ?? "zh-Hans"
    }

    private func resolveEffectiveCode(for selected: String, preferredLanguages: [String]) -> String {
        if selected != Self.systemLanguageCode, packsByCode[selected] != nil {
            return selected
        }
        return Self.resolveSystemLanguage(
            preferredLanguages: preferredLanguages,
            availableCodes: Set(packsByCode.keys)
        )
    }

    /// Looks up `key` in the active locale with fallback chain `active -> en -> zh-Hans -> fallback ?? key`,
    /// then performs single-pass safe positional placeholder substitution (`{0}`, `{1}`, ...).
    func string(_ key: String, args: [String] = [], fallback: String? = nil) -> String {
        lock.lock()
        let active = _activeCode
        let template = packsByCode[active]?.strings[key]
            ?? packsByCode["en"]?.strings[key]
            ?? packsByCode["zh-Hans"]?.strings[key]
            ?? fallback
            ?? key
        lock.unlock()
        guard !args.isEmpty else { return template }
        return Self.format(template, args: args)
    }

    /// Single-pass positional placeholder substitution replacing `{0}`, `{1}`, ... with `args[index]`.
    /// Never re-scans substituted values (so an argument containing `{1}` is never re-expanded)
    /// and never crashes on mismatched format specifiers (unlike C `String(format:)`).
    static func format(_ template: String, args: [String]) -> String {
        guard !args.isEmpty, template.contains("{") else { return template }
        var result = ""
        result.reserveCapacity(template.count + args.reduce(0) { $0 + $1.count })
        var idx = template.startIndex
        while idx < template.endIndex {
            let ch = template[idx]
            if ch == "{" {
                let afterOpen = template.index(after: idx)
                if let closeIdx = template[afterOpen...].firstIndex(of: "}") {
                    let token = template[afterOpen..<closeIdx]
                    if !token.isEmpty,
                       token.allSatisfy({ $0.isASCII && $0.isNumber }),
                       let argIndex = Int(token),
                       argIndex >= 0 && argIndex < args.count {
                        result.append(args[argIndex])
                        idx = template.index(after: closeIdx)
                        continue
                    }
                }
            }
            result.append(ch)
            idx = template.index(after: idx)
        }
        return result
    }
}

// MARK: - Hot-Reloadable Localized Message

struct LocalizedMessage: Equatable, Sendable {
    let key: String?
    let args: [String]
    let rawFallback: String

    init(_ key: String, _ args: CustomStringConvertible...) {
        self.key = key
        self.args = args.map { String(describing: $0) }
        self.rawFallback = ""
    }

    init(key: String, args: [String] = []) {
        self.key = key
        self.args = args
        self.rawFallback = ""
    }

    init(raw: String) {
        self.key = nil
        self.args = []
        self.rawFallback = raw
    }

    var text: String {
        if let key {
            return LocalizationManager.shared.string(key, args: args)
        }
        return rawFallback
    }
}

// MARK: - Concise Localization Helpers

func L(_ key: String) -> String {
    LocalizationManager.shared.string(key)
}

func L(_ key: String, _ args: CustomStringConvertible...) -> String {
    LocalizationManager.shared.string(key, args: args.map { String(describing: $0) })
}
