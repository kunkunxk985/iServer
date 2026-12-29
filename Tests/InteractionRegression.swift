#if canImport(IServerRegressionCore)
@testable import IServerRegressionCore
#endif
import Foundation

/// App commands and the minimum size of the table copy target.
@main
struct InteractionRegression {
    static func main() throws {
        let app = try source("Sources/iServer/IServerApp.swift")
        let settingsView = try source("Sources/iServer/Views/Pages/SettingsView.swift")
        require(
            app.contains("Button(\"保存设置\")") &&
            app.contains("keyboardShortcut(\"s\", modifiers: .command)") &&
            settingsView.contains("SettingsSaveCommand(isEnabled: isDirty && !saving, save: performSave)"),
            "⌘S must save settings, from the File menu, enabled only with unsaved changes"
        )

        require(
            ClientColumnShare.copy.minimum >= 22 && ClientColumnShare.copy.ideal >= 22,
            "the copy column must stay at least 22pt wide to tap"
        )

        let clients = try source("Sources/iServer/Views/Pages/ClientsView.swift")
        let pattern = "ClientColumnShare\\.copy\\.minimum, height: ([0-9]+)"
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(clients.startIndex..., in: clients)
        guard let match = regex.firstMatch(in: clients, range: range),
              let heightRange = Range(match.range(at: 1), in: clients),
              let height = Int(clients[heightRange]) else {
            print("FAIL cannot find the copy button frame height in ClientsView.swift")
            exit(1)
        }
        require(
            height >= 22,
            "the copy button frame height is \(height)pt, below the 22pt minimum tap area"
        )

        print("PASS keyboard shortcut and copy tap area")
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
