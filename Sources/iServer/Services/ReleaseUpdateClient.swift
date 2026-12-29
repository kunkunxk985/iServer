import Foundation

enum ReleaseUpdateError: LocalizedError {
    case githubUnavailable
    case invalidResponse
    case noDmgAsset
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .githubUnavailable:
            return "无法连接 GitHub，请检查网络后重试。"
        case .invalidResponse:
            return "GitHub 返回了无法识别的发布信息。"
        case .noDmgAsset:
            return "最新发布中没有找到 macOS 安装包。"
        case .downloadFailed(let detail):
            return detail
        }
    }
}

struct ReleaseUpdateInfo: Equatable {
    let version: String
    let dmgDownloadURL: URL
    let sha256: String
}

enum ReleaseUpdateClient {
    static let repoOwner = "kunkunxk985"
    static let repoName = "iServer"
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    static let latestReleasePage = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases/latest")!

    enum CheckOutcome: Equatable {
        case upToDate
        case updateAvailable(ReleaseUpdateInfo)
    }

    static var installedVersion: String {
        let raw = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "0" : trimmed
    }

    static func checkForUpdate(session: URLSession = .shared) async throws -> CheckOutcome {
        let data = try await fetchLatestRelease(session: session)
        return try evaluateRelease(data, installedVersion: installedVersion)
    }

    static func evaluateRelease(_ data: Data, installedVersion: String) throws -> CheckOutcome {
        guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
            throw ReleaseUpdateError.invalidResponse
        }
        let version = SemverVersion.normalizeTag(release.tagName)
        guard release.tagName == "v\(version)",
              version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
            throw ReleaseUpdateError.invalidResponse
        }
        guard SemverVersion.isVersion(version, newerThan: installedVersion) else {
            return .upToDate
        }
        // The old product used higher version numbers and the same bundle ID.
        // A cached pre-rename response must never trigger a downgrade.
        let filename = "iServer-\(version)-macOS.dmg"
        guard let asset = release.assets.first(where: { $0.name == filename }) else {
            if release.assets.contains(where: { $0.name == "Bandwagon-\(version)-macOS.dmg" }) {
                return .upToDate
            }
            throw ReleaseUpdateError.noDmgAsset
        }
        let path = "\(repoOwner)/\(repoName)/releases/download/\(release.tagName)/\(filename)"
        guard asset.browserDownloadURL == "https://github.com/\(path)",
              let url = URL(string: asset.browserDownloadURL),
              let digest = asset.digest,
              digest.range(of: #"^sha256:[a-f0-9]{64}$"#, options: .regularExpression) != nil else {
            throw ReleaseUpdateError.invalidResponse
        }
        return .updateAvailable(ReleaseUpdateInfo(
            version: version, dmgDownloadURL: url, sha256: String(digest.dropFirst("sha256:".count))
        ))
    }

    static func applyGitHubAuth(to request: inout URLRequest, token: String) {
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("iServer", forHTTPHeaderField: "User-Agent")
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
        }
    }

    static func httpAccessFailure(statusCode: Int) -> ReleaseUpdateError {
        .downloadFailed("无法访问 GitHub（HTTP \(statusCode)），请检查网络后重试。")
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case assets
        }

        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String
            let digest: String?

            enum CodingKeys: String, CodingKey {
                case name, digest
                case browserDownloadURL = "browser_download_url"
            }
        }
    }

    private static func fetchLatestRelease(session: URLSession) async throws -> Data {
        var request = URLRequest(url: latestReleaseAPI, cachePolicy: .reloadIgnoringLocalCacheData)
        applyGitHubAuth(to: &request, token: "")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let code = (error as NSError).code
            if code == NSURLErrorTimedOut {
                throw ReleaseUpdateError.downloadFailed("连接 GitHub 超时，请检查网络。")
            }
            throw ReleaseUpdateError.githubUnavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw ReleaseUpdateError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw httpAccessFailure(statusCode: http.statusCode)
        }
        guard (200 ... 299).contains(http.statusCode) else { throw ReleaseUpdateError.githubUnavailable }
        return data
    }
}

enum SemverVersion {
    static func normalizeTag(_ tag: String) -> String {
        var value = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if let dash = value.firstIndex(of: "-") {
            value = String(value[..<dash])
        }
        return value
    }

    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = segments(lhs)
        let right = segments(rhs)
        let count = max(left.count, right.count)
        for index in 0 ..< count {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b {
                return a > b ? .orderedDescending : .orderedAscending
            }
        }
        return .orderedSame
    }

    static func isVersion(_ candidate: String, newerThan installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }

    private static func segments(_ version: String) -> [Int] {
        normalizeTag(version)
            .split(separator: ".", omittingEmptySubsequences: false)
            .map { Int($0) ?? 0 }
    }
}
