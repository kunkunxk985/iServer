#if canImport(IServerRegressionCore)
@testable import IServerRegressionCore
#endif
import Foundation
@main struct StateRegression {
 @MainActor static func main() async throws {
   guard (try? SecureURLPolicy.baseURL(from: "https://example.com/panel")) != nil,
         (try? SecureURLPolicy.baseURL(from: "http://127.0.0.1:2053")) != nil else {
     print("FAIL HTTPS and loopback HTTP must remain valid")
     exit(1)
   }
   do {
     _ = try SecureURLPolicy.baseURL(from: "http://example.com/panel")
     print("FAIL public cleartext service URLs must be rejected")
     exit(1)
   } catch {
     // Expected: credentials must never be sent over public cleartext HTTP.
   }

   guard let norm1 = try? XUIClient.normalizedBaseURLString(from: "https://example.com:2053/panel"),
         norm1 == "https://example.com:2053",
         let norm2 = try? XUIClient.normalizedBaseURLString(from: "https://example.com:2053/panel/inbounds/"),
         norm2 == "https://example.com:2053",
         let norm3 = try? XUIClient.normalizedBaseURLString(from: "https://example.com:2053/custom/panel/"),
         norm3 == "https://example.com:2053/custom" else {
     print("FAIL panel BaseURL normalization must strip /panel and subroutes")
     exit(1)
   }
   print("PASS 3X-UI base URL normalization strips redundant /panel and subpaths")

   for value in ["http://127.example.invalid", "http://127.123.45", "http://127.1.2.300",
                 "http://127.0.0.1.invalid", "http://127.00.1.1", "http://[::2]",
                 "https://user:secret@example.com", "https://@example.com"] {
     precondition((try? SecureURLPolicy.baseURL(from: value)) == nil, "unexpectedly accepted \(value)")
   }
   for value in ["http://127.255.2.3:2053", "http://localhost", "http://[::1]:3000",
                 "http://[0:0:0:0:0:0:0:1]"] {
     precondition((try? SecureURLPolicy.baseURL(from: value)) != nil, "rejected \(value)")
   }
   let clean = try SecureURLPolicy.baseURL(from: " https://example.com/path?token=test#fragment ")
   precondition(clean.absoluteString == "https://example.com/path")
   print("PASS strict loopback IPs, no embedded credentials or query parameters")

   for value: Any in [Double.nan, Double.infinity, -Double.infinity, "nan", "inf", "1e999",
                      "9223372036854775808", Double(Int.max), NSNumber(value: UInt64.max)] {
     precondition(JSONValue.int(value) == 0)
     precondition(JSONValue.double(value).isFinite)
   }
   precondition(JSONValue.int(Int.max) == Int.max && JSONValue.int("-2.9") == -2)
   print("PASS malformed and out-of-range numeric input fails safely")
   try checkPersistence()
   let now = Date()
   let delayed = Client(expiryTime: -30 * 86_400_000)
   let initial = ClientLimits(delayed, now: now)
   var limits = initial
   limits.unlimited = false
   limits.quotaGB = 50
   precondition(limits.changes(from: initial) == ClientChanges(totalBytes: 50 * 1_073_741_824))
   limits.extend(days: 30, from: delayed, now: now)
   precondition(limits.changes(from: initial)?.expiryTime ?? 0 > 0)
   for invalid: Double in [.infinity, .nan, 0, -1, 1_000_001, 1e100, 1e-100] {
       limits.quotaGB = invalid
       precondition(limits.changes(from: initial) == nil)
   }
   limits.quotaGB = 1_000_000
   precondition(limits.quotaBytes == 1_073_741_824_000_000)
   precondition(Client(expiryTime: .min).delayedStartDays != nil)
   print("PASS explicit delayed expiry, quota-only edits and bounded byte conversion")

   let model = AppModel()
   model.settings = AppSettings()
   model.settings.xuiBaseUrl = "http://127.0.0.1:1"
   model.settings.xuiUsername = "fixture"
   model.settings.xuiPassword = "fixture"
   await model.load()
   guard model.error != nil, model.overview.xui?.clients == nil else {
     print("FAIL connection failure must surface an error, not an empty clients array")
     exit(1)
   }
   print("PASS connection failure surfaces error without false-empty clients")

   let previous = model.settings
   var changed = previous
   changed.bwhVeid = "123"
   let config = SettingsStore.configDirectoryURL.appendingPathComponent(SettingsStore.settingsFileName)
   let unreadable = Data("incomplete".utf8)
   try unreadable.write(to: config, options: .withoutOverwriting)
   let saved = await model.saveSettings(changed)
   let original = try Data(contentsOf: config)
   try FileManager.default.removeItem(at: config)
   guard !saved, original == unreadable, model.settings == previous else {
     print("FAIL rejected secure save must leave active settings unchanged")
     exit(1)
   }
   print("PASS failed credential save does not replace active settings")

   for interval in [60, 300, 900, 1800] {
     for failures in 0...8 {
       precondition(AppModel.pollDelay(seconds: interval, failures: failures) >= Double(interval))
     }
   }
   precondition(AppModel.pollDelay(seconds: 60, failures: 1) == 90)
   let prefs = AppModel()
   await prefs.restoreSettings()
   prefs.startAutoRefresh()
   precondition(!prefs.isAutoRefreshing)
   prefs.settings.xuiBaseUrl = "https://example.invalid"
   prefs.settings.xuiUsername = "fixture"
   prefs.settings.xuiPassword = "fixture"
   prefs.settings.xuiApiToken = "keep-me"
   prefs.settings.refreshSeconds = 0
   prefs.startAutoRefresh()
   precondition(!prefs.isAutoRefreshing)
   prefs.settings.refreshSeconds = 1800
   prefs.startAutoRefresh()
   precondition(prefs.isAutoRefreshing)
   prefs.stopAutoRefresh()
   let stamp = Date().timeIntervalSince1970
   prefs.overview = OverviewResponse(fetchedAt: stamp, xui: XUIOverview(configured: true, clientCount: 8))
   var updated = prefs.settings
   updated.autoUpdate.toggle()
   updated.refreshSeconds = 900
   let savedPreferences = await prefs.saveSettings(updated)
   precondition(savedPreferences && prefs.overview.fetchedAt == stamp && prefs.overview.xui?.clientCount == 8)
   precondition(prefs.settings == updated && prefs.settings.xuiApiToken == "keep-me")
   print("PASS polling restart, backoff and preference-only saves preserve the live snapshot")

   let fresh = AppSettings()
   guard fresh.appearance == .system,
         AppearanceMode.stored("") == .system,
         AppearanceMode.stored("nope") == .system,
         AppearanceMode.stored("light") == .light,
         AppearanceMode.stored("dark") == .dark,
         AppearanceMode.stored("system") == .system else {
     print("FAIL appearance defaults to follow system and ignores unknown values")
     exit(1)
   }
   print("PASS appearance defaults to follow system")
 }

 private static func checkPersistence() throws {
   // Never run file or defaults mutations against the developer's home.
   let fm = FileManager.default
   let home = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
   guard let fixture = ProcessInfo.processInfo.environment["ISERVER_TEST_HOME"],
         home == URL(fileURLWithPath: fixture, isDirectory: true).resolvingSymlinksInPath(),
         home.lastPathComponent == "state-home", Bundle.main.bundleIdentifier != "com.kun.bandwagon" else {
     print("FAIL state tests require an isolated home")
     exit(1)
   }
   let directory = SettingsStore.configDirectoryURL
   let file = directory.appendingPathComponent(SettingsStore.settingsFileName)
   let cache = directory.appendingPathComponent(SettingsStore.overviewCacheFileName)
   let key = "BandwagonNonSecretSettingsBackup"
   let defaults = UserDefaults.standard
   try fm.createDirectory(at: directory, withIntermediateDirectories: true)
   try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
   let legacy: [String: Any] = [
     "BWH_VEID": "123", "BWH_API_KEY": "key", "XUI_USERNAME": "admin", "XUI_PASSWORD": "password",
     "XUI_API_TOKEN": "token", "XUI_TWO_FACTOR": "otp", "XUI_VERIFY_SSL": false,
     "THEME": "old", "REFRESH_SECONDS": 0, "APPEARANCE": "dark", "CUSTOM_SECRET": "unknown",
     "XUI_BASE_URL": "https://example.com/panel?token=secret"
   ]
   defaults.set(legacy, forKey: key)
   var oldFile = legacy
   oldFile["extra"] = NSNull()
   try JSONSerialization.data(withJSONObject: oldFile).write(to: file)
   var loaded = SettingsStore.load().settings
   precondition(loaded.xuiPassword == "password" && loaded.xuiTwoFactor.isEmpty && loaded.refreshSeconds == 0)
   let migrated = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
   precondition(migrated["THEME"] == nil && migrated["XUI_TWO_FACTOR"] == nil && migrated["XUI_VERIFY_SSL"] == nil)
   precondition(migrated["extra"] is NSNull && migrated["CUSTOM_SECRET"] as? String == "unknown")
   let backup = defaults.dictionary(forKey: key)!
   precondition(Set(backup.keys) == ["BWH_VEID", "REFRESH_SECONDS", "APPEARANCE", "XUI_BASE_URL"])
   precondition(backup["XUI_BASE_URL"] as? String == "https://example.com/panel")
   loaded.xuiTwoFactor = "one-time"
   precondition(SettingsStore.save(loaded))
   let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
   precondition(saved["XUI_TWO_FACTOR"] == nil)
   var stale = AppSettings()
   stale.refreshSeconds = 900
   stale.autoUpdate = false
   precondition(SettingsStore.savePreferences(stale) && SettingsStore.saveAppearance(.light))
   let latest = SettingsStore.load().settings
   precondition(latest.xuiApiToken == "token" && latest.xuiPassword == "password" && latest.appearance == .light)
   precondition(!latest.autoUpdate && latest.refreshSeconds == 900)
   precondition(OverviewCacheStore.save(OverviewResponse()) && OverviewCacheStore.load() != nil)
   for (url, expected) in [(directory, 0o700), (file, 0o600), (cache, 0o600)] {
     let attrs = try fm.attributesOfItem(atPath: url.path)
     precondition(attrs[.posixPermissions] as? Int == expected)
   }
   try fm.removeItem(at: file)
   defaults.set(legacy, forKey: key)
   let restored = SettingsStore.load().settings
   precondition(restored.bwhVeid == "123" && restored.xuiPassword.isEmpty && restored.bwhApiKey.isEmpty)
   precondition(restored.xuiApiToken.isEmpty && restored.xuiUsername.isEmpty && restored.appearance == .dark)
   precondition(defaults.dictionary(forKey: key)?["XUI_TWO_FACTOR"] == nil)
   try Data("corrupt".utf8).write(to: file)
   precondition(!SettingsStore.savePreferences(stale))
   let original = try Data(contentsOf: file)
   precondition(original == Data("corrupt".utf8))
   try fm.removeItem(at: file)
   try fm.createSymbolicLink(at: file, withDestinationURL: cache)
   precondition(!SettingsStore.save(loaded))
   try fm.removeItem(at: file)
   defaults.removeObject(forKey: key)
   try fm.removeItem(at: cache)
   print("PASS isolated credential migration, private files, preference-only writes and safe fallback")
 }
}
