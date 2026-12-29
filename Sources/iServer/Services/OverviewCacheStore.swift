import Foundation

/// Persists the last successful overview snapshot (no secrets) so the first paint
/// after launch can show stale numbers while a refresh runs.
enum OverviewCacheStore {
    private static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(
                "Library/Application Support/\(SettingsStore.applicationSupportBandwagon)/\(SettingsStore.overviewCacheFileName)"
            )
    }

    static func load() -> OverviewResponse? {
        guard let data = try? PrivateFile.read(fileURL) else { return nil }
        return try? JSONDecoder().decode(OverviewResponse.self, from: data)
    }

    @discardableResult
    static func save(_ overview: OverviewResponse) -> Bool {
        do {
            try PrivateFile.write(JSONEncoder().encode(overview), to: fileURL)
            return true
        } catch {
            return false
        }
    }
}
