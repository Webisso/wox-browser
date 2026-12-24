import AppKit
import SwiftUI

/// Adres çubuğu. Tıklanınca veya ⌘L ile tüm metni seçer; Esc yazılanı geri alır.
struct AddressField: NSViewRepresentable {
    let tabID: Tab.ID
    let text: String
    let focusRequest: Int
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 13)
        f.placeholderString = "Ara veya adres yaz"
        f.lineBreakMode = .byTruncatingTail
        f.cell?.isScrollable = true
        f.cell?.usesSingleLineMode = true
        f.delegate = context.coordinator
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.setAccessibilityLabel("Adres çubuğu")
        return f
    }

    func updateNSView(_ f: Field, context: Context) {
        let c = context.coordinator
        let tabChanged = c.parent.tabID != tabID
        c.parent = self
        // Profil rengine göre yazı rengi de açık/koyu olsun.
        f.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        // Kullanıcı yazarken sayfa olayları metni ezmesin; sekme değiştiyse yenile.
        if tabChanged || f.currentEditor() == nil { c.isEdited = false }
        if !c.isEdited, f.stringValue != text {
            f.stringValue = text
            f.currentEditor()?.selectAll(nil)
        }
        if c.handledFocusRequest != focusRequest {
            c.handledFocusRequest = focusRequest
            DispatchQueue.main.async { f.focusAndSelectAll() }
        } else if tabChanged, f.currentEditor() != nil {
            DispatchQueue.main.async { f.window?.makeFirstResponder(nil); c.parent.onCancel() }
        }
    }

    final class Field: NSTextField {
        func focusAndSelectAll() {
            window?.makeFirstResponder(self)
            currentEditor()?.selectAll(nil)
        }

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            if let editor = currentEditor(), editor.selectedRange.length == 0 { editor.selectAll(nil) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressField
        var handledFocusRequest = 0
        /// Kullanıcı bir şey yazdı ve henüz onaylamadı.
        var isEdited = false

        init(_ parent: AddressField) { self.parent = parent }

        func controlTextDidChange(_ n: Notification) { isEdited = true }
        func controlTextDidEndEditing(_ n: Notification) { isEdited = false }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                let text = control.stringValue
                control.window?.makeFirstResponder(nil)
                parent.onSubmit(text)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                control.stringValue = parent.text
                control.window?.makeFirstResponder(nil)
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}
