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
    let placeholder: String
    let isSecure: Bool

    init(
        _ title: String,
        text: Binding<String>,
        placeholder: String = "",
        isSecure: Bool = false
    ) {
        self.title = title
        _text = text
        self.placeholder = placeholder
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
        field.placeholderString = placeholder
        field.setAccessibilityLabel(title)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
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
        if field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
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
            guard let field = notification.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }
    }
}
