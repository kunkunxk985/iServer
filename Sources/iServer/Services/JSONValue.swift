import Foundation

enum JSONValue {
    static func int(_ value: Any?) -> Int {
        parsedInt(value) ?? 0
    }

    /// Keep a missing or invalid counter distinct from a genuine zero.
    static func parsedInt(_ value: Any?) -> Int? {
        switch value {
        case let n as Int: return n
        case let n as NSNumber:
            return Int(n.stringValue) ?? truncatedInt(n.doubleValue)
        case let s as String:
            return Int(s) ?? Double(s).flatMap(truncatedInt)
        default: return nil
        }
    }

    private static func truncatedInt(_ value: Double) -> Int? {
        guard value.isFinite else { return nil }
        return Int(exactly: value.rounded(.towardZero))
    }

    static func double(_ value: Any?) -> Double {
        let number: Double
        switch value {
        case let n as NSNumber: number = n.doubleValue
        case let s as String: number = Double(s) ?? 0
        default: return 0
        }
        return number.isFinite ? number : 0
    }

    static func string(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if value is NSNull || value == nil { return "" }
        if let n = value as? NSNumber { return n.stringValue }
        return String(describing: value ?? "")
    }

    static func bool(_ value: Any?, default defaultValue: Bool = false) -> Bool {
        switch value {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        case let s as String: return ["1", "true", "yes", "on"].contains(s.lowercased())
        default: return defaultValue
        }
    }

    static func object(_ value: Any?) -> [String: Any] {
        if let dict = value as? [String: Any] { return dict }
        if let s = value as? String, let data = s.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        return [:]
    }

    static func array(_ value: Any?) -> [Any] {
        if let arr = value as? [Any] { return arr }
        if let dict = value as? [String: Any] { return Array(dict.values) }
        return []
    }
}
