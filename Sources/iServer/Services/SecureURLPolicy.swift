import Darwin
import Foundation

enum TransportSecurityError: LocalizedError {
    case invalidURL
    case publicCleartextURL

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "服务地址无效。"
        case .publicCleartextURL:
            return "为保护账号与凭证，公网服务地址必须使用 HTTPS。"
        }
    }
}

enum SecureURLPolicy {
    static func baseURL(from value: String) throws -> URL {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty, !host.contains("%"),
              components.user == nil, components.password == nil,
              components.percentEncodedHost?.contains("%") != true else {
            throw TransportSecurityError.invalidURL
        }

        guard scheme == "https" || (scheme == "http" && isLoopback(host)) else {
            throw TransportSecurityError.publicCleartextURL
        }

        components.query = nil
        components.fragment = nil
        guard let url = components.url else {
            throw TransportSecurityError.invalidURL
        }
        return url
    }

    private static func isLoopback(_ host: String) -> Bool {
        if host == "localhost" { return true }
        var address = in_addr()
        if inet_pton(AF_INET, host, &address) == 1 {
            let octets = host.split(separator: ".", omittingEmptySubsequences: false)
            return UInt32(bigEndian: address.s_addr) >> 24 == 127 &&
                octets.count == 4 && octets.allSatisfy { $0.count == 1 || $0.first != "0" }
        }
        // URLComponents includes the brackets on some OS releases.
        let literal = host.first == "[" && host.last == "]" ? String(host.dropFirst().dropLast()) : host
        var ipv6 = in6_addr()
        guard inet_pton(AF_INET6, literal, &ipv6) == 1 else { return false }
        return withUnsafeBytes(of: ipv6) { $0.dropLast().allSatisfy { $0 == 0 } && $0.last == 1 }
    }
}

/// A credentialed POST may be redirected to another path of the same service.
/// Never forward its body or authorization headers to a different origin.
final class ServiceRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static let shared = ServiceRedirectPolicy()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let source = task.originalRequest?.url, let target = request.url,
              target.user == nil, target.password == nil,
              source.scheme?.lowercased() == target.scheme?.lowercased(),
              source.host?.lowercased() == target.host?.lowercased(),
              source.port == target.port else { return nil }
        return request
    }
}

enum FormEncoding {
    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func body(_ values: [String: String]) -> Data {
        let encoded = values.keys.sorted().map { key in
            let name = key.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
            let value = values[key]?.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
            return "\(name)=\(value)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }
}
