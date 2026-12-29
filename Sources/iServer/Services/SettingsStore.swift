import Foundation

/// Light, dark, or follow the Mac. `system` is the default and is stored as
/// itself — it must not be resolved to the appearance that happens to be
/// active when the choice is saved.
enum AppearanceMode: String, CaseIterable, Sendable {
    case light
    case dark
    case system

    /// Missing and unrecognized values follow the system appearance.
    static func stored(_ raw: String) -> AppearanceMode {
        guard !raw.isEmpty, let mode = AppearanceMode(rawValue: raw) else { return .system }
        return mode
    }
}

struct AppSettings: Equatable, Sendable {
    /// Automatic refresh interval in seconds; 0 disables polling.
    var refreshSeconds = AppSettings.defaultRefreshSeconds
    /// Window appearance. Defaults to following the system. The retired `THEME`
    /// key belongs to the old web build and is not this preference.
    var appearance = AppearanceMode.system

    var bwhVeid = ""
    var bwhApiKey = ""
    var bwhApiBase = "https://api.64clouds.com/v1"
    var xuiBaseUrl = ""
    var xuiApiToken = ""
    var xuiUsername = ""
    var xuiPassword = ""
    var xuiTwoFactor = ""

    /// Automatically checks GitHub for a newer release after launch (and
    /// every few hours while running) and installs it in place when one is
    /// found, restarting the app into the new version.
    var autoUpdate = true

    static let defaultRefreshSeconds = 300
    /// 0 means "only refresh when I ask". Anything above re-reads the panel on a timer.
    static let refreshChoices = [0, 60, 300, 900, 1800]

    func sameBandwagon(as other: Self) -> Bool {
        bwhVeid == other.bwhVeid && bwhApiBase == other.bwhApiBase && bwhApiKey == other.bwhApiKey
    }

    func samePanel(as other: Self) -> Bool {
        xuiBaseUrl == other.xuiBaseUrl && xuiUsername == other.xuiUsername &&
            xuiPassword == other.xuiPassword && xuiApiToken == other.xuiApiToken &&
            xuiTwoFactor == other.xuiTwoFactor
    }

    var bwhReady: Bool { !bwhVeid.isEmpty && !bwhApiKey.isEmpty }
    var xuiReady: Bool { !xuiBaseUrl.isEmpty && !xuiUsername.isEmpty && !xuiPassword.isEmpty }
}

struct SettingsLoadResult: Sendable, Equatable {
    var settings: AppSettings
    var credentialAccessWarning: String?
}

enum SettingsStore {
    static let applicationSupportBandwagon = "Bandwagon"
    static let settingsFileName = "settings.json"
    static let overviewCacheFileName = "cache.json"
    private static let transientKeys = ["XUI_TWO_FACTOR", "XUI_VERIFY_SSL"]

    /// Keys the old web build wrote and nothing reads any more. Merging writes
    /// keep every existing key, so without this they would ride along forever.
    static let retiredKeys = [
        "REFRESH_INTERVAL", "THEME",
        // Server-synced client traffic reset, removed 2026-12-14.
        "SYNC_CLIENT_RESET_WITH_SERVER", "PENDING_SERVER_RESET_AT",
        "LAST_EXECUTED_SERVER_RESET_AT", "NORMALIZED_XUI_RESET_POLICY_AT",
    ]

    private static let backupDefaultsKey = "BandwagonNonSecretSettingsBackup"

    private static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// Lives beside the credential helper, in the app's own folder.
    static var configDirectoryURL: URL {
        supportDirectory.appendingPathComponent(applicationSupportBandwagon, isDirectory: true)
    }

    private static var fileURL: URL {
        configDirectoryURL.appendingPathComponent(settingsFileName)
    }

    /// True when settings.json (or its backup) already names a connection, even if
    /// secrets are still empty — used to skip first-launch wizard for upgraders.
    static func hasPersistedConnectionHints() -> Bool {
        let object = loadObject()
        return !JSONValue.string(object["BWH_VEID"]).isEmpty ||
            !JSONValue.string(object["XUI_BASE_URL"]).isEmpty ||
            !JSONValue.string(object["BWH_API_KEY"]).isEmpty
    }

    static func load() -> SettingsLoadResult {
        var settings = AppSettings()
        let object = loadObject()
        settings.bwhVeid = JSONValue.string(object["BWH_VEID"])
        let bwhBase = JSONValue.string(object["BWH_API_BASE"])
        if !bwhBase.isEmpty { settings.bwhApiBase = bwhBase }
        settings.xuiBaseUrl = JSONValue.string(object["XUI_BASE_URL"])

        settings.bwhApiKey = JSONValue.string(object["BWH_API_KEY"])
        settings.xuiApiToken = JSONValue.string(object["XUI_API_TOKEN"])
        settings.xuiUsername = JSONValue.string(object["XUI_USERNAME"])
        settings.xuiPassword = JSONValue.string(object["XUI_PASSWORD"])

        // A stored 0 means "polling off", so presence of the key is what matters —
        // reading it as a plain Int would silently restore the default interval.
        if let stored = object["REFRESH_SECONDS"] {
            settings.refreshSeconds = max(0, JSONValue.int(stored))
        }
        settings.appearance = AppearanceMode.stored(JSONValue.string(object["APPEARANCE"]))
        if let storedAutoUpdate = object["AUTO_UPDATE"] {
            settings.autoUpdate = JSONValue.bool(storedAutoUpdate, default: true)
        }

        var credentialAccessWarning: String?
        if jsonSecretsEmpty(settings) {
            let credentialLoad = KeychainCredentialStore.load()
            if let credentials = credentialLoad.credentials {
                credentials.apply(to: &settings)
                // Migration may have waited for a system prompt. Never overwrite
                // a connection the user saved in the meantime.
                syncing {
                    guard let latest = try? readObject(),
                          (latest as NSDictionary).isEqual(to: object) else { return }
                    _ = writeObject(persistenceObject(for: settings, merging: latest))
                }
            } else if settingsLookPreviouslyConfigured(settings, object: object) {
                credentialAccessWarning = credentialLoad.warning
            }
        }

        return SettingsLoadResult(settings: settings, credentialAccessWarning: credentialAccessWarning)
    }

    private static func jsonSecretsEmpty(_ settings: AppSettings) -> Bool {
        settings.bwhApiKey.isEmpty &&
            settings.xuiApiToken.isEmpty &&
            settings.xuiUsername.isEmpty &&
            settings.xuiPassword.isEmpty
    }

    private static func settingsLookPreviouslyConfigured(_ settings: AppSettings, object: [String: Any]) -> Bool {
        !settings.bwhVeid.isEmpty ||
            !settings.xuiBaseUrl.isEmpty ||
            !JSONValue.string(object["BWH_VEID"]).isEmpty ||
            !JSONValue.string(object["XUI_BASE_URL"]).isEmpty
    }

    @discardableResult
    static func save(_ settings: AppSettings) -> Bool {
        let wrote = syncing {
            guard let current = try? readObject() else { return false }
            guard writeObject(persistenceObject(for: settings, merging: current)) else { return false }
            return true
        }
        guard wrote else { return false }
        _ = KeychainCredentialStore.save(settings)
        return true
    }

    @discardableResult
    static func savePreferences(_ settings: AppSettings) -> Bool {
        syncing {
            guard var object = try? readObject() else { return false }
            object["REFRESH_SECONDS"] = settings.refreshSeconds
            object["AUTO_UPDATE"] = settings.autoUpdate
            return writeObject(object)
        }
    }

    /// Writes only the appearance key. A full settings snapshot could clobber a
    /// credential save that landed while this click was in flight.
    @discardableResult
    static func saveAppearance(_ mode: AppearanceMode) -> Bool {
        syncing {
            guard var object = try? readObject() else { return false }
            object["APPEARANCE"] = mode.rawValue
            return writeObject(object)
        }
    }

    /// Serializes read-modify-write of settings.json.
    private static let fileLock = NSLock()

    private static func syncing<T>(_ body: () -> T) -> T {
        fileLock.lock()
        defer { fileLock.unlock() }
        return body()
    }

    private static func loadObject() -> [String: Any] {
        syncing { (try? readObject()) ?? [:] }
    }

    // Build the backup from known scalar preferences and connection hints.
    // Unknown keys belong only in settings.json, even in a legacy backup.
    private static func backup(from object: [String: Any]) -> [String: Any] {
        var values: [String: Any] = [:]
        for key in ["REFRESH_SECONDS", "AUTO_UPDATE"] {
            if let value = object[key] as? NSNumber { values[key] = value }
        }
        if let value = object["APPEARANCE"] as? String {
            values["APPEARANCE"] = AppearanceMode.stored(value).rawValue
        }
        if let value = object["BWH_VEID"] as? String { values["BWH_VEID"] = value }
        for key in ["BWH_API_BASE", "XUI_BASE_URL"] {
            if let address = object[key] as? String,
               let url = try? SecureURLPolicy.baseURL(from: address) {
                values[key] = url.absoluteString
            }
        }
        return values
    }

    private static func updateBackup(_ values: [String: Any]) {
        let defaults = UserDefaults.standard
        if values.isEmpty {
            defaults.removeObject(forKey: backupDefaultsKey)
        } else if !(defaults.dictionary(forKey: backupDefaultsKey) as NSDictionary? ?? [:]).isEqual(to: values) {
            defaults.set(values, forKey: backupDefaultsKey)
        }
    }

    /// Called with fileLock held. Scrub old preferences before considering
    /// fallback, even when the file cannot be read or no longer exists.
    private static func readObject() throws -> [String: Any] {
        let defaults = UserDefaults.standard
        let fallback = backup(from: defaults.dictionary(forKey: backupDefaultsKey) ?? [:])
        updateBackup(fallback)
        guard let data = try PrivateFile.read(fileURL) else {
            if !fallback.isEmpty { _ = writeObject(fallback) }
            return fallback
        }
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let obsolete = retiredKeys + transientKeys
        if obsolete.contains(where: { object[$0] != nil }) {
            for key in obsolete { object.removeValue(forKey: key) }
            _ = writeObject(object)
        }
        updateBackup(backup(from: object))
        return object
    }

    private static func persistenceObject(
        for settings: AppSettings,
        merging existing: [String: Any]
    ) -> [String: Any] {
        var object = existing
        object["BWH_VEID"] = settings.bwhVeid
        object["BWH_API_BASE"] = settings.bwhApiBase
        object["BWH_API_KEY"] = settings.bwhApiKey
        object["XUI_BASE_URL"] = settings.xuiBaseUrl
        object["XUI_API_TOKEN"] = settings.xuiApiToken
        object["XUI_USERNAME"] = settings.xuiUsername
        object["XUI_PASSWORD"] = settings.xuiPassword
        object["REFRESH_SECONDS"] = settings.refreshSeconds
        object["APPEARANCE"] = settings.appearance.rawValue
        object["AUTO_UPDATE"] = settings.autoUpdate
        return object
    }

    private static func writeObject(_ object: [String: Any]) -> Bool {
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            try PrivateFile.write(data, to: fileURL)
            updateBackup(backup(from: object))
            return true
        } catch {
            return false
        }
    }
}
