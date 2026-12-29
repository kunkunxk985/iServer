import Foundation
import CryptoKit

@main
struct SecurityRegression {
    static func main() throws {
        let client = try source("Sources/iServer/Services/XUIClient.swift")
        let settings = try source("Sources/iServer/Services/SettingsStore.swift")
        let settingsView = try source("Sources/iServer/Views/Pages/SettingsView.swift")
        let connectionFields = try source("Sources/iServer/Views/Components/ConnectionFields.swift")
        let appModel = try source("Sources/iServer/Services/AppModel.swift")
        let app = try source("Sources/iServer/IServerApp.swift")
        let packageScript = try source("scripts/package-app.sh")
        let infoPlist = try source("packaging/Info.plist")
        let keychain = try source("Sources/iServer/Services/KeychainCredentialStore.swift")
        let helper = try source("Sources/BandwagonCredentialBridge/main.swift")
        let installer = (try? source("scripts/install-credential-bridge.sh")) ?? ""
        require(
            installer.contains("--replace-unused-stub") &&
            installer.contains("com.kun.bandwagon.credentials.v3") &&
            installer.contains("verify-credential-bridge.sh") &&
            !installer.contains("codesign --force"),
            "helper installation must be an explicit one-time verified release, never a rebuild"
        )
        require(
            helper.contains("let parentPID = getppid()") &&
            helper.contains("getppid() == parentPID"),
            "credential helper must reject requests after its authenticated parent exits"
        )

        require(
            !client.contains("InsecureSessionDelegate") &&
            !client.contains(".useCredential") &&
            !client.contains("verifySSL:") &&
            !settings.contains("xuiVerifySsl") &&
            !settingsView.contains("校验 SSL"),
            "TLS certificate verification must not be optional or bypassed"
        )

        require(
            !packageScript.contains("NSAllowsArbitraryLoads") && !infoPlist.contains("NSAllowsArbitraryLoads"),
            "Packaged app must not opt out of App Transport Security"
        )

        require(
            !settings.contains("GITHUB_UPDATE_TOKEN") &&
            !settings.contains("githubUpdateToken"),
            "in-app updates use the public GitHub API; no PAT field in settings"
        )

        require(
            settings.contains("object[\"BWH_API_KEY\"] = settings.bwhApiKey") &&
            settings.contains("object[\"XUI_API_TOKEN\"] = settings.xuiApiToken") &&
            settings.contains("guard writeObject(persistenceObject") &&
            settings.contains("_ = KeychainCredentialStore.save(settings)") &&
            !settings.contains("guard KeychainCredentialStore.save(settings) else { return false }"),
            "long-lived credentials must persist in settings.json; Keychain save is best-effort"
        )
        require(
            helper.contains("com.kun.bandwagon.credentials.v3") &&
            helper.contains("com.kun.bandwagon.credentials.v2") &&
            !helper.contains("SecItemDelete") &&
            keychain.contains("CredentialBridgeClient.perform") &&
            keychain.contains("Bundle.main.bundleIdentifier == \"com.kun.bandwagon\"") &&
            keychain.contains("Bundle.main.bundleURL.pathExtension == \"app\"") &&
            !keychain.contains("SecItemCopyMatching") &&
            !keychain.contains("SecItemAdd") &&
            !keychain.contains("SecItemUpdate"),
            "only the signed helper may touch Keychain; old items must be preserved"
        )
        require(
            packageScript.contains("Bandwagon Local Code Signing") &&
            !packageScript.contains("--sign - ") &&
            packageScript.contains("verify-credential-bridge.sh"),
            "packaging must verify the unchanged helper and never fall back to ad-hoc signing"
        )
        let pinnedDigest = (try? source("scripts/credential-bridge.sha256"))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let releaseBytes = try? Data(contentsOf: URL(fileURLWithPath: "ReleaseAssets/BandwagonCredentialBridge-v1"))
        let actualDigest = releaseBytes.map {
            SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()
        } ?? ""
        require(
            pinnedDigest.count == 64 &&
            pinnedDigest == actualDigest &&
            keychain.contains("helperSHA256 = \"\(pinnedDigest)\""),
            "the shipped helper bytes and app's pinned digest must match"
        )

        require(
            !settings.contains("settings.xuiTwoFactor =") &&
            !settings.contains("current[\"XUI_TWO_FACTOR\"] =") &&
            settings.contains("transientKeys = [\"XUI_TWO_FACTOR\", \"XUI_VERIFY_SSL\"]") &&
            !settings.contains("object[\"XUI_TWO_FACTOR\"] =") &&
            settings.contains("retiredKeys + transientKeys") &&
            !settings.contains("UserDefaults.standard.set(object") &&
            appModel.contains("settings.xuiTwoFactor = \"\"") &&
            !settingsView.contains("$draft.xuiApiToken") &&
            !settingsView.contains("$draft.xuiTwoFactor") &&
            !connectionFields.contains("$draft.xuiApiToken") &&
            !connectionFields.contains("$draft.xuiTwoFactor") &&
            !connectionFields.contains("不在此填写 API Token") &&
            !connectionFields.contains("使用面板 Web 登录") &&
            settings.contains("var xuiReady: Bool { !xuiBaseUrl.isEmpty && !xuiUsername.isEmpty && !xuiPassword.isEmpty }") &&
            !settingsView.contains("draft.xuiApiToken =") &&
            appModel.contains("SettingsStore.savePreferences(newValue)"),
            "one-time 2FA codes must not be reloaded from disk or reused after a refresh attempt; 3X-UI settings UI is panel login only"
        )

        require(
            appModel.contains("let persistence = Task.detached(priority: .userInitiated) { SettingsStore.save(newValue) }") &&
            appModel.contains("guard await persistence.value else {") &&
            appModel.contains("async -> Bool") &&
            settingsView.contains("let didSave = await model.saveSettings(draft)") &&
            settingsView.contains("if didSave"),
            "Settings UI must not report success when secure persistence fails"
        )

        let appRoot = try source("Sources/iServer/Views/Shell/AppRootView.swift")
        require(
            appModel.contains("var settings = AppSettings()") &&
            appModel.contains("func restoreSettings() async") &&
            appModel.contains("Task.detached") &&
            (appRoot.contains(".task { await model.start() }") || app.contains(".task { await model.start() }")) &&
            !app.contains("await model.restoreSettings()") &&
            appModel.contains("func start() async") &&
            (appModel.range(of: "await restoreSettings()")?.lowerBound ?? appModel.endIndex) <
            (appModel.range(of: "        await load()\n        startAutoRefresh()")?.lowerBound ?? appModel.startIndex),
            "Keychain migration must run off the main actor after the window appears"
        )

        // getServiceInfo does not return used disk or the live run state; both belong to
        // getLiveServiceInfo (KVM only). Reading them from the wrong response silently
        // produced a blank disk bar and a hardcoded "running" pill.
        let bwh = try source("Sources/iServer/Services/BWHClient.swift")
        let diagnostics = try source("Sources/iServer/Models/ConnectionDiagnostics.swift")
        require(
            bwh.contains("optionalData(\"getLiveServiceInfo\"") &&
            bwh.contains("diskUsed(live)") &&
            !bwh.contains("info[\"ve_used_disk_space_b\"]"),
            "disk usage and run state must be read from getLiveServiceInfo, not getServiceInfo"
        )
        require(
            diagnostics.contains("static func redact(") &&
            diagnostics.contains("static func sanitizeRoute(") &&
            diagnostics.contains("private_[A-Za-z0-9_-]{6,}") &&
            diagnostics.contains("[已脱敏IP]") &&
            diagnostics.contains("[已脱敏ID]") &&
            diagnostics.contains("[已脱敏密钥]") &&
            appModel.contains("func copyDiagnosticSummary(") &&
            appModel.contains("settings.bwhApiKey") &&
            appModel.contains("settings.xuiPassword"),
            "sanitized diagnostics must strip passwords, IPs, VEIDs, emails, and private API keys before copying"
        )

        print("PASS transport, settings.json credential persistence, TLS verification, ephemeral 2FA policies, sanitized diagnostics, and KiwiVM endpoint selection")
    }

    private static func source(_ path: String) throws -> String {
        try String(contentsOfFile: path, encoding: .utf8)
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            print("FAIL \(message)")
            exit(1)
        }
    }
}
