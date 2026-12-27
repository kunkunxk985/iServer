import Foundation

/// Anti-fragile RFC-4180 CSV parser for BandwagonHost's official
/// `"Export all services with private API keys"` endpoint.
///
/// Design invariants:
/// 1. **Header-name mapping only**: maps `VEID`, `IS_TERMINATED`, and `API_KEY`
///    dynamically by case-insensitive column header name — never hardcoded indices.
/// 2. **Active services only**: strictly retains rows where `IS_TERMINATED` is
///    `"0"` (or `"false"`). Cancelled/terminated hosts (`"1"`) are never selected.
/// 3. **Explicit edge-case diagnostics**: distinguishes missing/empty `API_KEY`
///    on an active host (`.activeServiceMissingAPIKey`) and unexpected/drifted
///    CSV schemas (`.unexpectedHeader`) from `.allServicesTerminated` and `.notCSV`,
///    so the coordinator can fall back to KiwiVM `main-exec.php?mode=api` and report
///    an exact, non-misleading error if fallback also fails.
enum BandwagonCSVParseResult: Equatable, Sendable {
    case notCSV
    case activeCredentials(veid: String, apiKey: String)
    case activeServiceMissingAPIKey(veid: String)
    case allServicesTerminated
    case unexpectedHeader(columns: [String])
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

        for required in requiredColumns where headerMap[required] == nil {
            return .unexpectedHeader(columns: headerColumns)
        }

        guard let veidCol = headerMap["VEID"],
              let terminatedCol = headerMap["IS_TERMINATED"],
              let apiKeyCol = headerMap["API_KEY"] else {
            return .unexpectedHeader(columns: headerColumns)
        }

        let maxRequiredIndex = max(veidCol, max(terminatedCol, apiKeyCol))
        var sawAnyServiceRow = false
        var sawTerminatedServiceRow = false
        var firstActiveMissingKeyVeid: String?

        for rawLine in rawLines[(startLine + 1)...] {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.contains(",") else { continue }
            let cols = splitCSVLine(line)
            // Stop scanning if trailing HTML text after `</pre>` no longer matches CSV structure.
            guard cols.count > maxRequiredIndex else { continue }

            let veid = cols[veidCol].trimmingCharacters(in: .whitespacesAndNewlines)
            guard isValidVeid(veid) else { continue }

            sawAnyServiceRow = true
            let termRaw = cols[terminatedCol].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isActive = (termRaw == "0" || termRaw == "false" || termRaw == "no")
            if !isActive {
                sawTerminatedServiceRow = true
                continue
            }

            let rawKey = cols[apiKeyCol].trimmingCharacters(in: .whitespacesAndNewlines)
            if isValidPrivateAPIKey(rawKey) {
                return .activeCredentials(veid: veid, apiKey: rawKey)
            } else if firstActiveMissingKeyVeid == nil {
                firstActiveMissingKeyVeid = veid
            }
        }

        if let missingKeyVeid = firstActiveMissingKeyVeid {
            return .activeServiceMissingAPIKey(veid: missingKeyVeid)
        }
        if sawTerminatedServiceRow || sawAnyServiceRow {
            return .allServicesTerminated
        }
        // Header existed with zero service rows underneath: account has zero VPSes.
        return .allServicesTerminated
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
        return value.allSatisfy(\.isNumber)
    }

    private static func isValidPrivateAPIKey(_ value: String) -> Bool {
        guard value.hasPrefix("private_"), (24...80).contains(value.count) else { return false }
        let suffix = value.dropFirst("private_".count)
        return suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }
}
