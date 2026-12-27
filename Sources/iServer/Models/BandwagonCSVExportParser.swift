import Foundation

/// The chooser and published login phase only receive descriptors. API keys
/// are retained by the current login attempt until selection or cancellation.
struct BandwagonHost: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let hasKey: Bool
}

struct BandwagonService: Equatable, Sendable {
    let host: BandwagonHost
    let apiKey: String?
}

enum BandwagonCSVParseResult: Equatable, Sendable {
    case notCSV
    case active([BandwagonService])
    case empty
    case allServicesTerminated
    case malformed
    case unexpectedHeader
}

enum BandwagonCSVExportParser {
    private static let requiredColumns = ["VEID", "IS_TERMINATED", "API_KEY"]

    static func parse(_ rawText: String) -> BandwagonCSVParseResult {
        guard !rawText.isEmpty else { return .notCSV }

        // Strip optional HTML wrappers (`<pre>`, `<br>`, etc.) without mangling CSV commas.
        let stripped = rawText
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "\n", options: .regularExpression)

        let rawLines = stripped.components(separatedBy: .newlines)
        var headerIndex: Int?
        var headerMap: [String: Int] = [:]
        var headerColumns: [String] = []

        for (idx, rawLine) in rawLines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.contains(",") else { continue }
            let fields = splitCSVLine(line).map { normalizeHeaderName($0) }
            guard fields.count >= 2 else { continue }

            // Recognize a candidate export header row whenever VEID or API_KEY/IS_TERMINATED appears.
            let looksLikeServiceExportHeader = fields.contains("VEID")
                || (fields.contains("API_KEY") && fields.contains("IS_TERMINATED"))
                || (fields.contains("VM_TYPE") && fields.contains("PRIMARY_IP"))

            guard looksLikeServiceExportHeader else { continue }

            headerIndex = idx
            headerColumns = fields
            for (colIdx, colName) in fields.enumerated() where !colName.isEmpty && headerMap[colName] == nil {
                headerMap[colName] = colIdx
            }
            break
        }

        guard let startLine = headerIndex else {
            return .notCSV
        }

        guard requiredColumns.allSatisfy({ name in headerColumns.filter { $0 == name }.count == 1 }),
              let veidCol = headerMap["VEID"],
              let terminatedCol = headerMap["IS_TERMINATED"],
              let apiKeyCol = headerMap["API_KEY"] else { return .unexpectedHeader }

        let maxRequiredIndex = max(veidCol, max(terminatedCol, apiKeyCol))
        var active: [BandwagonService] = []
        var seen = Set<String>()
        var sawTerminated = false
        var malformed = false
        for rawLine in rawLines.dropFirst(startLine + 1) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let cols = splitCSVLine(line)
            guard cols.count > maxRequiredIndex, isValidVeid(cols[veidCol]) else {
                malformed = true
                continue
            }
            let veid = cols[veidCol]
            switch cols[terminatedCol].lowercased() {
            case "1", "true", "yes":
                sawTerminated = true
            case "0", "false", "no":
                guard seen.insert(veid).inserted else { return .malformed }
                let key = isValidPrivateAPIKey(cols[apiKeyCol]) ? cols[apiKeyCol] : nil
                let name = headerMap["HOSTNAME"].flatMap { cols.indices.contains($0) ? cols[$0] : nil } ?? ""
                let host = BandwagonHost(id: veid, name: name, hasKey: key != nil)
                active.append(BandwagonService(host: host, apiKey: key))
            default:
                malformed = true
            }
        }
        if !active.isEmpty { return .active(active) }
        if malformed { return .malformed }
        return sawTerminated ? .allServicesTerminated : .empty
    }

    /// RFC-4180 single-line CSV field splitter supporting quoted commas and escaped `""`.
    static func splitCSVLine(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var index = 0

        while index < chars.count {
            let ch = chars[index]
            if ch == "\"" {
                if inQuotes, index + 1 < chars.count, chars[index + 1] == "\"" {
                    current.append("\"")
                    index += 2
                    continue
                }
                inQuotes.toggle()
                index += 1
                continue
            }
            if ch == ",", !inQuotes {
                fields.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                index += 1
                continue
            }
            current.append(ch)
            index += 1
        }
        fields.append(current.trimmingCharacters(in: .whitespaces))
        return fields
    }

    private static func normalizeHeaderName(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}\"")))
            .uppercased()
    }

    private static func isValidVeid(_ value: String) -> Bool {
        guard (4...12).contains(value.count) else { return false }
        return value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func isValidPrivateAPIKey(_ value: String) -> Bool {
        guard value.hasPrefix("private_"), (24...80).contains(value.count) else { return false }
        let suffix = value.dropFirst("private_".count)
        return suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }
}
