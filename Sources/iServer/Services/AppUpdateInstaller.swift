import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation

/// Checks GitHub for updates and replaces the installed `iServer.app` in place.
@MainActor
final class AppUpdateCenter: ObservableObject {
    static let shared = AppUpdateCenter()

    enum Phase: Equatable {
        case idle
        case checking
        case available(ReleaseUpdateInfo)
        case waitingForInteraction
        case downloading
        case installing
        case upToDate
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    /// Latest update found; the Settings card reads its version while the
    /// update downloads and installs.
    @Published private(set) var fallbackUpdate: ReleaseUpdateInfo?

    private var job: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?
    private var autoTask: Task<Void, Never>?

    var isBusy: Bool {
        switch phase {
        case .checking, .waitingForInteraction, .downloading, .installing:
            return true
        case .idle, .available, .upToDate, .failed:
            return false
        }
    }

    /// Auto-installation pauses during login, modal sheets and text edits.
    var interactionInProgress: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { window in
            window.attachedSheet != nil || (window.isKeyWindow &&
                (window.firstResponder as? NSTextView)?.isEditable == true)
        }
    }

    func startAutomaticUpdates(enabled: Bool) {
        guard enabled else {
            autoTask?.cancel()
            autoTask = nil
            return
        }
        guard autoTask == nil else { return }
        autoTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                if !isBusy {
                    await performCheck(autoInstall: true)
                }
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }
    }

    func checkOrInstall() {
        guard !isBusy else { return }
        resetTask?.cancel()
        if case .available(let package) = phase {
            job = Task { await performInstall(package: package) }
        } else {
            job = Task { await performCheck() }
        }
    }

    func resetTransientStatusIfNeeded() {
        resetTask?.cancel()
        switch phase {
        case .upToDate, .failed:
            phase = .idle
        case .idle, .checking, .available, .waitingForInteraction, .downloading, .installing:
            break
        }
    }

    private func scheduleAutoReset() {
        resetTask?.cancel()
        resetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            resetTransientStatusIfNeeded()
        }
    }

    private func performCheck(autoInstall: Bool = false) async {
        phase = .checking
        fallbackUpdate = nil
        do {
            let outcome = try await ReleaseUpdateClient.checkForUpdate()
            try Task.checkCancellation()
            switch outcome {
            case .upToDate:
                phase = .upToDate
                scheduleAutoReset()
            case .updateAvailable(let info):
                fallbackUpdate = info
                if autoInstall {
                    await performInstall(package: info, automatic: true)
                } else {
                    phase = .available(info)
                }
            }
        } catch {
            guard !Task.isCancelled else { phase = .idle; return }
            phase = .failed((error as? ReleaseUpdateError)?.localizedDescription ?? "暂时连不上，稍后再试")
            scheduleAutoReset()
        }
    }

    private func waitForInteraction() async throws {
        while interactionInProgress {
            phase = .waitingForInteraction
            try await Task.sleep(for: .seconds(15))
        }
    }

    private func performInstall(package: ReleaseUpdateInfo, automatic: Bool = false) async {
        do {
            if automatic { try await waitForInteraction() }
            try Task.checkCancellation()
            phase = .downloading
            let installed = try await AppUpdateInstaller.prepare(package: package)
            var handedOff = false
            defer {
                if !handedOff { installed.discard() }
            }
            // A sheet may have opened while the image was downloading.
            if automatic { try await waitForInteraction() }
            try Task.checkCancellation()
            phase = .installing
            do {
                try AppUpdateInstaller.installAndRelaunch(installed)
                handedOff = true
            } catch AppUpdateInstaller.Failure.cannotRestore {
                // The original is still inside the staging directory.
                handedOff = true
                throw AppUpdateInstaller.Failure.cannotRestore
            }
            NSApp.terminate(nil)
        } catch {
            guard !Task.isCancelled else { phase = .available(package); return }
            phase = .failed(error.localizedDescription)
            scheduleAutoReset()
        }
    }
}

enum AppUpdateInstaller {
    static let appName = "iServer.app"
    static let bundleIdentifier = "com.kun.bandwagon"
    static let applicationsPath = "/Applications"

    struct Prepared: Sendable {
        let app: URL
        let work: URL

        func discard() {
            DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: work) }
        }
    }

    enum Failure: LocalizedError {
        case notInstalledApp
        case downloadFailed
        case checksumMismatch
        case unreadablePackage
        case wrongApp
        case cannotReplace
        case cannotRestore

        var errorDescription: String? {
            switch self {
            case .notInstalledApp:
                return "请将 iServer 安装在「应用程序」文件夹后再使用应用内更新"
            case .downloadFailed:
                return "下载没有完成，稍后再试"
            case .checksumMismatch:
                return "安装包校验失败，已停止更新。请重新下载。"
            case .unreadablePackage:
                return "安装包无法打开"
            case .wrongApp:
                return "安装包中的应用名称或版本与此次更新不符"
            case .cannotRestore:
                return "未能自动还原旧版本，已保留备份。"
            case .cannotReplace:
                return "没有权限替换当前的应用"
            }
        }
    }

    static func prepare(package: ReleaseUpdateInfo) async throws -> Prepared {
        try Task.checkCancellation()
        let destination = runningAppBundleURL()
        try validateInstallLocation(destination)

        // The staging and installed bundles must reside on one filesystem.
        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                               appropriateFor: destination, create: true)
        let archive = work.appendingPathComponent(package.dmgDownloadURL.lastPathComponent)
        let expanded = work.appendingPathComponent("expanded", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: expanded, withIntermediateDirectories: true)
            var request = URLRequest(url: package.dmgDownloadURL)
            ReleaseUpdateClient.applyGitHubAuth(to: &request, token: "")
            let (downloaded, response) = try await URLSession.shared.download(for: request)
            try Task.checkCancellation()
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200 ... 299).contains(code) else { throw Failure.downloadFailed }
            if FileManager.default.fileExists(atPath: archive.path) {
                try FileManager.default.removeItem(at: archive)
            }
            do {
                try FileManager.default.moveItem(at: downloaded, to: archive)
            } catch {
                try FileManager.default.copyItem(at: downloaded, to: archive)
            }
            try await blocking { try verifyArchive(archive, sha256: package.sha256) }
            let stagedApp = try await blocking {
                try expandReleaseArchive(at: archive, into: expanded, work: work)
            }
            try await blocking { try verifyApp(stagedApp, version: package.version) }
            return Prepared(app: stagedApp, work: work)
        } catch {
            try? FileManager.default.removeItem(at: work)
            try Task.checkCancellation()
            throw (error as? Failure) ?? Failure.downloadFailed
        }
    }

    /// Let hdiutil finish and detach cleanly even if cancelled mid-operation.
    /// None of these synchronous subprocess waits should occupy a Swift executor.
    static func blocking<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let value: T = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try operation() })
            }
        }
        try Task.checkCancellation()
        return value
    }

    /// Atomic on APFS. If the relaunch helper cannot start, swap the old
    /// bundle straight back. Never remove a working install to make room.
    static func exchange(_ staged: URL, with destination: URL, launch: () throws -> Void) throws {
        func swap() -> Bool {
            renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0
        }
        guard swap() else { throw Failure.cannotReplace }
        do {
            try launch()
        } catch {
            guard swap() else { throw Failure.cannotRestore }
            throw error
        }
    }

    static func installAndRelaunch(_ prepared: Prepared) throws {
        try Task.checkCancellation()
        let destination = runningAppBundleURL()
        try validateInstallLocation(destination)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", relaunchScript, "iServer-update", destination.path, prepared.app.path,
                             prepared.work.path, String(ProcessInfo.processInfo.processIdentifier), "/usr/bin/open"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try exchange(prepared.app, with: destination) { try process.run() }
    }

    /// Arguments are passed as argv, never interpolated into shell source.
    /// After the swap, BACKUP contains the previously running app. If launch
    /// fails, keep both bundles until the original has been restored.
    static let relaunchScript = #"""
    set -eu
    DEST="$1"
    BACKUP="$2"
    WORK="$3"
    PARENT="$4"
    OPEN="$5"
    ATTEMPTS="${6:-150}"
    [[ "$WORK" == /* && "$WORK" != / && ! -L "$WORK" && "$DEST" != "$WORK/"* ]]
    [[ "$BACKUP" == "$WORK/"* && -d "$BACKUP" && ! -L "$BACKUP" && -d "$DEST" && ! -L "$DEST" ]]

    restore_previous() {
      [[ ! -e "$WORK/failed.app" ]] || return 1
      /bin/mv "$DEST" "$WORK/failed.app" || return 1
      if ! /bin/mv "$BACKUP" "$DEST"; then
        /bin/mv "$WORK/failed.app" "$DEST"
        return 1
      fi
    }

    for (( i=0; i<ATTEMPTS; i++ )); do
      if ! kill -0 "$PARENT" 2>/dev/null; then
        if ! "$OPEN" "$DEST"; then
          restore_previous || exit 1
          "$OPEN" "$DEST" || exit 1
        fi
        /bin/rm -rf "$WORK"
        exit 0
      fi
      /bin/sleep 0.2
    done
    # If the parent refused to quit, put its own bundle back without relaunching.
    restore_previous || exit 1
    /bin/rm -rf "$WORK"
    exit 1
    """#

    static func isRunningFromApplications(_ bundleURL: URL) -> Bool {
        let destination = bundleURL.resolvingSymlinksInPath()
        guard destination.lastPathComponent == appName else { return false }
        return destination.deletingLastPathComponent().path == applicationsPath
    }

    private static func runningAppBundleURL() -> URL {
        Bundle.main.bundleURL.resolvingSymlinksInPath()
    }

    private static func validateInstallLocation(_ destination: URL) throws {
        guard destination.lastPathComponent == appName else { throw Failure.notInstalledApp }
        guard destination.deletingLastPathComponent().path == applicationsPath else {
            throw Failure.notInstalledApp
        }
        guard FileManager.default.isWritableFile(atPath: destination.deletingLastPathComponent().path) else {
            throw Failure.cannotReplace
        }
    }

    private static func expandReleaseArchive(at archive: URL, into expanded: URL, work: URL) throws -> URL {
        let ext = archive.pathExtension.lowercased()
        guard ext == "dmg" else { throw Failure.unreadablePackage }

        let mount = work.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", mount.path, archive.path])
        defer {
            do {
                try run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"])
            } catch {
                try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path, "-quiet"])
            }
        }
        guard let mounted = findApp(in: mount) else { throw Failure.unreadablePackage }
        let staged = expanded.appendingPathComponent(appName, isDirectory: true)
        if FileManager.default.fileExists(atPath: staged.path) {
            try FileManager.default.removeItem(at: staged)
        }
        try run("/usr/bin/ditto", [mounted.path, staged.path])
        return staged
    }

    static func findApp(in root: URL) -> URL? {
        // A disk image often contains a link to the user's Applications folder.
        // Never follow it (or a symlink masquerading as the release bundle).
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        func realDirectory(_ url: URL) -> Bool {
            guard let values = try? url.resourceValues(forKeys: keys) else { return false }
            return values.isDirectory == true && values.isSymbolicLink == false
        }
        let direct = root.appendingPathComponent(appName)
        if realDirectory(direct) { return direct }
        let children = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: Array(keys)
        )
        for child in children ?? [] where realDirectory(child) {
            let nested = child.appendingPathComponent(appName)
            if realDirectory(nested) { return nested }
        }
        return nil
    }

    static func verifyArchive(_ archive: URL, sha256: String) throws {
        let bytes = try Data(contentsOf: archive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw Failure.checksumMismatch }
    }

    static func verifyApp(_ app: URL, version: String) throws {
        let info = app.appendingPathComponent("Contents/Info.plist")
        guard app.lastPathComponent == appName,
              let dictionary = NSDictionary(contentsOf: info),
              dictionary["CFBundleIdentifier"] as? String == bundleIdentifier,
              dictionary["CFBundleExecutable"] as? String == "iServer",
              dictionary["CFBundleShortVersionString"] as? String == version else {
            throw Failure.wrongApp
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.unreadablePackage }
    }
}
