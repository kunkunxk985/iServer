#if canImport(IServerRegressionCore)
@testable import IServerRegressionCore
#endif
import Foundation

@main
struct ReleaseUpdateRegression {
    static func main() async throws {
        guard SemverVersion.compare("3.0.1", "3.0.0") == .orderedDescending else {
            fail("patch bump must count as newer")
        }
        guard SemverVersion.compare("3.1.0", "3.0.9") == .orderedDescending else {
            fail("minor bump must count as newer")
        }
        guard SemverVersion.compare("4.0.0", "3.9.9") == .orderedDescending else {
            fail("major bump must count as newer")
        }
        guard SemverVersion.compare("3.0.0", "3.0.0") == .orderedSame else {
            fail("identical versions must compare equal")
        }
        guard SemverVersion.compare("3.0", "3.0.0") == .orderedSame else {
            fail("missing patch segment must compare as zero")
        }
        guard SemverVersion.normalizeTag("v3.2.1") == "3.2.1",
              SemverVersion.normalizeTag("V1.0.0-beta") == "1.0.0" else {
            fail("tag normalization must strip v prefix and pre-release suffix")
        }
        guard SemverVersion.isVersion("3.0.1", newerThan: "3.0.0"),
              !SemverVersion.isVersion("2.9.9", newerThan: "3.0.0") else {
            fail("isVersion must mirror compare")
        }

        var request = URLRequest(url: URL(string: "https://api.github.com/test")!)
        ReleaseUpdateClient.applyGitHubAuth(to: &request, token: "")
        guard request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json",
              request.value(forHTTPHeaderField: "User-Agent") == "iServer",
              request.value(forHTTPHeaderField: "Authorization") == nil else {
            fail("anonymous GitHub requests must set Accept and User-Agent only")
        }

        ReleaseUpdateClient.applyGitHubAuth(to: &request, token: "pat-fixture")
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer pat-fixture" else {
            fail("GitHub token must be sent as Authorization Bearer")
        }

        guard case .downloadFailed(let message) = ReleaseUpdateClient.httpAccessFailure(statusCode: 403),
              message.contains("403") else {
            fail("http access failure must describe status without mentioning settings token")
        }

        try testReplacement()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await AppUpdateInstaller.blocking {
                fail("cancelled update must never begin an install step")
            }
        }
        do {
            try await cancelled.value
            fail("cancelled update was treated as successful")
        } catch is CancellationError {}
        pass("update cancellation, atomic exchange, failed handoff and relaunch recovery")

        let apps = URL(fileURLWithPath: "/Applications/iServer.app")
        let desktop = URL(fileURLWithPath: "/Users/me/Desktop/iServer.app")
        guard AppUpdateInstaller.isRunningFromApplications(apps),
              !AppUpdateInstaller.isRunningFromApplications(URL(fileURLWithPath: "/Applications/Bandwagon.app")),
              !AppUpdateInstaller.isRunningFromApplications(desktop) else {
            fail("in-app update must require /Applications/iServer.app")
        }

        pass("release-update semver and GitHub auth helpers")

        let filename = "iServer-0.1.1-macOS.dmg"
        let base = "https://github.com/\(ReleaseUpdateClient.repoOwner)/\(ReleaseUpdateClient.repoName)"
        let expectedURL = "\(base)/releases/download/v0.1.1/\(filename)"
        let sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let fixture = """
        {"tag_name":"v0.1.1","assets":[
          {"name":"\(filename).sha256","browser_download_url":"\(expectedURL).sha256"},
          {"name":"\(filename)","browser_download_url":"\(expectedURL)","digest":"sha256:\(sha)"}
        ]}
        """
        func outcome(_ json: String, from version: String = "0.1.0") throws -> ReleaseUpdateClient.CheckOutcome {
            try ReleaseUpdateClient.evaluateRelease(Data(json.utf8), installedVersion: version)
        }
        let expected = ReleaseUpdateInfo(version: "0.1.1", dmgDownloadURL: URL(string: expectedURL)!, sha256: sha)
        guard try outcome(fixture) == .updateAvailable(expected),
              try outcome(fixture, from: "0.1.1") == .upToDate else {
            fail("only a newer iServer release with the matching DMG should be offered")
        }
        let previousProduct = fixture.replacingOccurrences(of: "iServer-", with: "Bandwagon-")
            .replacingOccurrences(of: "0.1.1", with: "5.3.4")
        guard try outcome(previousProduct) == .upToDate else {
            fail("a cached release from before the rename must not replace iServer")
        }
        for invalid in [
            fixture.replacingOccurrences(of: filename, with: "iServer-0.1.2-macOS.dmg"),
            fixture.replacingOccurrences(of: "github.com/", with: "example.invalid/"),
            fixture.replacingOccurrences(of: sha, with: "invalid")
        ] {
            if (try? outcome(invalid)) != nil { fail("mismatched update metadata must be rejected") }
        }
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sample) }
        try Data("abc".utf8).write(to: sample)
        try AppUpdateInstaller.verifyArchive(sample, sha256: sha)
        try Data("changed".utf8).write(to: sample)
        do {
            try AppUpdateInstaller.verifyArchive(sample, sha256: sha)
            fail("changed disk images must be rejected before mounting")
        } catch AppUpdateInstaller.Failure.checksumMismatch {}
        pass("iServer release selection, legacy release isolation and download integrity")
    }

    private static func testReplacement() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("iServer test '\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let installed = root.appendingPathComponent("iServer.app")
        let work = root.appendingPathComponent("staging")
        let staged = work.appendingPathComponent("iServer.app")
        func version(_ url: URL) throws -> String {
            try String(contentsOf: url.appendingPathComponent("version"), encoding: .utf8)
        }
        for (url, name) in [(installed, "old"), (staged, "new")] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(name.utf8).write(to: url.appendingPathComponent("version"))
        }
        do {
            try AppUpdateInstaller.exchange(staged, with: installed) {
                guard try version(installed) == "new", try version(staged) == "old" else {
                    fail("both bundles must exist at handoff")
                }
                throw CocoaError(.fileNoSuchFile)
            }
            fail("broken helper must not report success")
        } catch is CocoaError {}
        guard try version(installed) == "old", try version(staged) == "new" else {
            fail("failed handoff must atomically restore the old app")
        }
        let mockOpen = root.appendingPathComponent("open fixture")
        try Data("#!/bin/bash\n[[ $(cat \"$1/version\") == old ]]\n".utf8).write(to: mockOpen)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mockOpen.path)
        func handOff(parent: String, open: String) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", AppUpdateInstaller.relaunchScript, "fixture",
                                 installed.path, staged.path, work.path, parent, open, "1"]
            try AppUpdateInstaller.exchange(staged, with: installed) { try process.run() }
            process.waitUntilExit()
            return process.terminationStatus
        }
        let exitedParent = "2000000000"
        guard try handOff(parent: exitedParent, open: mockOpen.path) == 0, try version(installed) == "old",
              !fm.fileExists(atPath: work.path) else { fail("failed open must recover the old bundle") }

        func newDownload() throws {
            try fm.createDirectory(at: staged, withIntermediateDirectories: true)
            try Data("new".utf8).write(to: staged.appendingPathComponent("version"))
        }
        try newDownload()
        guard try handOff(parent: String(ProcessInfo.processInfo.processIdentifier), open: "/usr/bin/true") == 1,
              try version(installed) == "old", !fm.fileExists(atPath: work.path) else {
            fail("if parent refuses to quit, restore its original bundle without launching")
        }
        do {
            try AppUpdateInstaller.exchange(staged, with: installed) { fail("missing new bundle") }
            fail("missing new bundle must not replace the install")
        } catch AppUpdateInstaller.Failure.cannotReplace {}
        guard try version(installed) == "old" else { fail("original app must survive missing download") }
        try newDownload()
        guard try handOff(parent: exitedParent, open: "/usr/bin/true") == 0,
              try version(installed) == "new", !fm.fileExists(atPath: work.path) else {
            fail("successful handoff must keep the new bundle and release all staging files")
        }

        let image = root.appendingPathComponent("image")
        try fm.createDirectory(at: image, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: image.appendingPathComponent("Applications"), withDestinationURL: root)
        try fm.createSymbolicLink(at: image.appendingPathComponent("iServer.app"), withDestinationURL: installed)
        guard AppUpdateInstaller.findApp(in: image) == nil else { fail("must not follow disk image symlinks") }
        let nested = image.appendingPathComponent("Release/iServer.app")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        guard AppUpdateInstaller.findApp(in: image)?.resolvingSymlinksInPath().path
                == nested.resolvingSymlinksInPath().path else { fail("nested release bundle") }
        pass("bounded shutdown, successful relaunch and disk-image symlink isolation")
    }

    private static func pass(_ name: String) {
        print("PASS \(name)")
    }

    private static func fail(_ message: String) -> Never {
        fputs("FAIL \(message)\n", stderr)
        exit(1)
    }
}
