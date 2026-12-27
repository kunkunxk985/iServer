import AppKit
import SwiftUI

@MainActor
enum RomanInputPolicy {
    static func apply(to field: NSTextField) {
        (field.cell as? NSTextFieldCell)?.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier]
    }
}

/// A native macOS field that keeps credential entry in a Roman input source.
/// This prevents Chinese IME composition from swallowing ASCII characters
/// such as a standalone lowercase "u" in usernames, passwords, and tokens.
struct RomanCredentialField: NSViewRepresentable {
    @Binding var text: String
    let title: String
    let isSecure: Bool

    init(
        _ title: String,
        text: Binding<String>,
        isSecure: Bool = false
    ) {
        self.title = title
        _text = text
        self.isSecure = isSecure
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = isSecure
            ? NSSecureTextField(frame: .zero)
            : NSTextField(frame: .zero)

        field.delegate = context.coordinator
        field.stringValue = text
        field.setAccessibilityLabel(title)
        field.isEnabled = context.environment.isEnabled
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.textColor = .labelColor
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        RomanInputPolicy.apply(to: field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.isEnabled = context.environment.isEnabled
        if field.stringValue != text {
            field.stringValue = text
        }
        field.setAccessibilityLabel(title)
        RomanInputPolicy.apply(to: field)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RomanCredentialField

        init(_ parent: RomanCredentialField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, field.isEnabled else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, field.isEnabled else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }
    }
}
