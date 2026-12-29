#if canImport(IServerRegressionCore)
@testable import IServerRegressionCore
#endif
import AppKit
import Foundation
@main struct HTTPRegression {
 @MainActor static func main() async {
   var settings = AppSettings()
   settings.xuiBaseUrl = "http://127.0.0.1:" + CommandLine.arguments[1] + "/private"
   settings.xuiUsername = "fixture"
   settings.xuiPassword = "p&+= fixture"
   settings.xuiTwoFactor = "123456"
   let expected = CommandLine.arguments[2]
   if expected == "test-session" {
     settings.xuiTwoFactor = ""
     do {
       let model = AppModel()
       model.settings = settings
       let overview = try await XUIClient.fetch(settings)
       model.overview.xui = overview
       guard let client = overview.clients?.first else { exit(1) }
       model.inspectedClientID = client.id
       let pasteboard = NSPasteboard.withUniqueName()
       defer { pasteboard.releaseGlobally() }
       for format in [SubscriptionLink.Format.clash, .standard] {
         model.inspectedLinkFormat = format
         let path = format == .clash ? "clash" : "sub"
         guard await model.copyInspectedSubscriptionLink(to: pasteboard),
               pasteboard.string(forType: .string) == "https://sub.example/\(path)/sub-fixture" else {
           print("FAIL ⌘C ignored the selected subscription format"); exit(1)
         }
       }
       model.quotaFieldFocused = true
       let blocked = await model.copyInspectedSubscriptionLink(to: pasteboard)
       guard !blocked, model.subscriptionCopyCount == 2 else { exit(1) }
       try await XUIClient.verifyConnection(settings)
       await XUIClient.forgetSession()
       _ = try await XUIClient.fetch(settings)
       print("PASS selected subscription format, editor focus, fresh login for verification and disconnect cleanup")
     } catch { print("FAIL session fixture: \(error)"); exit(1) }
     return
   }
   if expected == "partial-history" {
     var bwh = AppSettings()
     bwh.bwhApiBase = "http://127.0.0.1:" + CommandLine.arguments[1] + "/bwh?discard=this"
     bwh.bwhVeid = "123456"
     bwh.bwhApiKey = "key+abc&= /中文"
     let model = AppModel()
     model.settings = bwh
     for n in 1...7 {
       await model.load()
       precondition(model.overview.bwh?.hostname == "fixture.test" && model.overview.bwh?.error == nil)
       precondition(model.overview.bwhHistory?.count == (n == 7 ? 0 : 1))
       precondition((model.forecast == nil) == (n == 7))
       precondition(model.todayTotalBytes == (n == 7 ? nil : 5))
       precondition(OverviewCacheStore.load()?.bwhHistory == model.overview.bwhHistory)
     }
     print("PASS reserved form characters and history retained through HTTP failures, HTML and bad rows until explicit empty")
     return
   }
   if expected == "session-write" || expected == "write-error" {
     settings.xuiTwoFactor = ""
     settings.xuiBaseUrl = "  " + settings.xuiBaseUrl + "/panel/?skip=query  "
     do {
       let data = try await XUIClient.fetch(settings)
       guard let client = data.clients?.first else { exit(1) }
       try await XUIClient.updateClient(settings, client: client, changes: ClientChanges(enable: false))
       guard expected == "session-write" else { exit(1) }
       try await XUIClient.resetTraffic(settings, client: client)
     } catch XUIError.http(500) where expected == "write-error" {
     } catch {
       print("FAIL write session: \(error)"); exit(1)
     }
     print("PASS write retry policy " + expected)
     return
   }
   if expected == "login-html" || expected == "csrf-html" {
     do {
       _ = try await XUIClient.fetch(settings)
       exit(1)
     } catch XUIError.invalidResponse {
       let record = ConnectionDiagnostics.latest(for: "3X-UI")
       precondition(record?.stage.contains("解析") == true)
     } catch { print("FAIL invalid response: \(error)"); exit(1) }
     print("PASS diagnostics for " + expected)
     return
   }
   if expected.hasPrefix("connect-") {
     settings.bwhApiBase = "http://127.0.0.1:" + CommandLine.arguments[1] + "/bwh"
     settings.bwhVeid = "123456"
     settings.bwhApiKey = "fixture-only"
     do {
       try await BWHClient.verifyConnection(settings)
       guard expected == "connect-valid" else { print("FAIL accepted invalid service"); exit(1) }
     } catch BWHError.api(let message) where expected == "connect-rejected" && message.isEmpty {
     } catch BWHError.invalidResponse where ["connect-malformed", "connect-empty", "connect-html"].contains(expected) {
       precondition(ConnectionDiagnostics.latest(for: "Bandwagon")?.stage.contains("解析") == true)
     } catch BWHError.http(307) where expected == "connect-redirect" {
     } catch {
       print("FAIL unexpected service validation result"); exit(1)
     }
     print("PASS single-request service validation " + expected)
     return
   }
   if expected == "concurrency" {
     settings.bwhApiBase = "http://127.0.0.1:" + CommandLine.arguments[1] + "/bwh"
     settings.bwhVeid = "fixture"; settings.bwhApiKey = "fixture"
     let model = AppModel(); model.settings = settings
     let first = Task { await model.load() }
     let second = Task { await model.load() }
     try? await Task.sleep(for: .milliseconds(500))
     guard model.overview.xui?.clients?.count == 1, !model.xuiLoading, model.bwhLoading else {
       print("FAIL XUI must publish before slow BWH completes"); exit(1)
     }
     await first.value; await second.value
     guard !model.loading, model.overview.xui?.error == nil, model.overview.bwh?.error != nil else {
       print("FAIL independent service errors/loading"); exit(1)
     }
     print("PASS concurrent refresh publishes XUI before BWH; independent errors/loading")
     return
   }
   if expected == "writes" || expected == "write-reject" {
     do {
       let overview = try await XUIClient.fetch(settings)
       guard let client = overview.clients?.first, client.subId == "sub-fixture" else {
         print("FAIL client must carry its subId"); exit(1)
       }
       if expected == "write-reject" {
         do {
           try await XUIClient.updateClient(settings, client: client, changes: ClientChanges(enable: false))
           print("FAIL a skipped client must throw"); exit(1)
         } catch {
           guard XUIError.safeMessage(error).contains("fixture refused") else {
             print("FAIL the panel's refusal reason must reach the user: \(XUIError.safeMessage(error))"); exit(1)
           }
         }
         print("PASS refused client write surfaces the panel's reason")
         return
       }
       // Quota + expiry: read the record, send it back as ToClient would, edited.
       try await XUIClient.updateClient(
         settings, client: client,
         changes: ClientChanges(totalBytes: 50 * 1_073_741_824, expiryTime: 1_893_456_000_000)
       )
       // Enable alone must not rewrite the record.
       try await XUIClient.updateClient(settings, client: client, changes: ClientChanges(enable: false))
       try await XUIClient.resetTraffic(settings, client: client)
       let bases = try await XUIClient.subscriptionBases(settings)
       guard bases == SubscriptionBases(standard: "https://sub.example/sub/", clash: "https://sub.example/clash/") else {
         print("FAIL standard and Clash subscription URIs must come from setting/defaultSettings: \(bases)"); exit(1)
       }
     } catch {
       print("FAIL client writes: \(XUIError.safeMessage(error))"); exit(1)
     }
     print("PASS v3 client update mirrors ToClient, enable via bulk, traffic reset, standard + Clash subscription URIs (fixture)")
     return
   }
   if expected.hasPrefix("routing-") {
     let model = AppModel(); model.settings = settings
     await model.load()
     guard model.xuiNeedsSettings, model.overview.xui?.error != nil else {
       print("FAIL XUI authentication failures must be classified for Settings navigation")
       exit(1)
     }
     print("PASS XUI authentication failure routes to Settings: \(expected)")
     return
   }
   if expected == "bwh-routing" {
     var bwhSettings = AppSettings()
     bwhSettings.bwhApiBase = "http://127.0.0.1:" + CommandLine.arguments[1] + "/bwh"
     bwhSettings.bwhVeid = "fixture"
     bwhSettings.bwhApiKey = "fixture"
     let model = AppModel(); model.settings = bwhSettings
     await model.load()
     guard model.bwhNeedsSettings, model.overview.bwh?.error != nil else {
       print("FAIL Bandwagon credential failures must be classified for Settings navigation")
       exit(1)
     }
     print("PASS Bandwagon credential failure routes to Settings")
     return
   }
   if expected == "csrf-rotate" {
     do {
       let result = try await XUIClient.fetch(settings)
       guard result.clients?.count == 1, result.onlineCount == 1, result.onlineUnknown != true else {
         print("FAIL re-minted CSRF token must restore the online set: onlineCount=\(result.onlineCount ?? -1) unknown=\(result.onlineUnknown ?? false)"); exit(1)
       }
       print("PASS post-login CSRF re-mint restores online status (fixture)")
     } catch {
       print("FAIL csrf-rotate: \(XUIError.safeMessage(error))"); exit(1)
     }
     return
   }
   if expected == "onlines-down" {
     do {
       let result = try await XUIClient.fetch(settings)
       guard result.clients?.count == 1, result.onlineCount == 1, result.onlineUnknown == true, result.error == nil else {
         print("FAIL unreadable online set must fall back to lastOnline, not render 0: onlineCount=\(result.onlineCount ?? -1) unknown=\(result.onlineUnknown ?? false) error=\(result.error ?? "nil")"); exit(1)
       }
       print("PASS unreadable online set falls back to lastOnline and says unknown (fixture)")
     } catch {
       print("FAIL onlines-down: \(XUIError.safeMessage(error))"); exit(1)
     }
     return
   }
   do {
     let result = try await XUIClient.fetch(settings)
     guard expected == "success", result.clients?.count == 1, result.onlineCount == 1 else { print("FAIL expected \(expected)"); exit(1) }
     print("PASS HTTP cookie+CSRF login, base path, 2FA, authenticated list clients=1 (fixture)")
   } catch {
     let message = XUIError.safeMessage(error)
     guard expected != "success", message.contains(expected) else {
       print("FAIL expected \(expected), received \(message)"); exit(1)
     }
     if expected == "HTTP 200" {
       guard message.contains("fixture rejected") else {
         print("FAIL server authentication message was not preserved: \(message)"); exit(1)
       }
     }
     print("PASS HTTP failure retained: \(expected)")
   }
 }
}
