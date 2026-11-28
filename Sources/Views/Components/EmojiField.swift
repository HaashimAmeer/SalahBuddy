import SwiftUI
import UIKit

/// A field that opens straight onto the emoji keyboard and keeps exactly one
/// emoji (2026-11-27 — the profile's avatar, replacing the photo).
///
/// UIKit has no "emoji" keyboard type; returning the emoji input mode from
/// `textInputMode` is the standard way to start on it. Anything typed that
/// isn't an emoji is ignored, and a new emoji replaces the old one.
struct EmojiField: UIViewRepresentable {
    @Binding var emoji: String
    @Binding var isEditing: Bool

    func makeUIView(context: Context) -> EmojiTextField {
        let field = EmojiTextField()
        field.delegate = context.coordinator
        field.tintColor = .clear              // no caret over the big emoji
        field.textColor = .clear              // the SwiftUI circle draws it
        field.autocorrectionType = .no
        return field
    }

    func updateUIView(_ field: EmojiTextField, context: Context) {
        if isEditing, !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !isEditing, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        let parent: EmojiField
        init(_ parent: EmojiField) { self.parent = parent }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            if let picked = string.last(where: \.isEmoji) {
                parent.emoji = String(picked)
                parent.isEditing = false
            }
            return false
        }

        func textFieldDidEndEditing(_ textField: UITextField) { parent.isEditing = false }
    }
}

final class EmojiTextField: UITextField {
    override var textInputContextIdentifier: String? { "" }   // remember nothing
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }
}

extension Character {
    /// A character that draws as an emoji (not a digit or "#", which are
    /// technically emoji-capable).
    var isEmoji: Bool {
        guard let first = unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation
            || (unicodeScalars.count > 1 && first.properties.isEmoji)
    }
}
