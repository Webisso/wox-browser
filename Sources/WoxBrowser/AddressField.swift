import AppKit
import SwiftUI

/// Adres çubuğu. Tıklanınca veya ⌘L ile tüm metni seçer; Esc yazılanı geri alır.
/// Tıklayınca ve yazınca önerileri açar; ok tuşlarıyla gezilir.
struct AddressField: NSViewRepresentable {
    let tabID: Tab.ID
    let text: String
    let focusRequest: Int
    let browser: Browser
    let suggester: AddressSuggester
    var placeholder = "Ara veya adres yaz"
    var fontSize: CGFloat = 13
    let onSubmit: (String) -> Void
    /// Seçilen önerinin adresi.
    let onOpen: (URL) -> Void
    let onCancel: () -> Void

    private var hint: NSAttributedString {
        NSAttributedString(string: placeholder, attributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.placeholderTextColor])
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: fontSize)
        f.placeholderAttributedString = hint
        f.lineBreakMode = .byTruncatingTail
        f.cell?.isScrollable = true
        f.cell?.usesSingleLineMode = true
        f.delegate = context.coordinator
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.setAccessibilityLabel(placeholder == "Ara veya adres yaz" ? "Adres çubuğu" : placeholder)
        let c = context.coordinator
        f.onClick = { [weak f, weak c] in if let f { c?.clicked(f) } }
        f.onLeave = { [weak c] in c?.parent.suggester.close() }
        suggester.onPick = { [weak f, weak c] url in
            f?.window?.makeFirstResponder(nil)
            c?.parent.onOpen(url)
        }
        return f
    }

    func updateNSView(_ f: Field, context: Context) {
        let c = context.coordinator
        let tabChanged = c.parent.tabID != tabID
        c.parent = self
        if f.placeholderAttributedString?.string != placeholder { f.placeholderAttributedString = hint }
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
        /// Kutuya her tıklamada; zaten odaktaysa da.
        var onClick: () -> Void = {}
        /// Başka yere tıklanınca ya da odak gidince.
        var onLeave: () -> Void = {}
        private var monitor: Any?

        func focusAndSelectAll() {
            window?.makeFirstResponder(self)
            currentEditor()?.selectAll(nil)
        }

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            if let editor = currentEditor(), editor.selectedRange.length == 0 { editor.selectAll(nil) }
            onClick()
        }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            // Adres yazarken hiçbir düzeltme istenmez.
            if let editor = currentEditor() as? NSTextView {
                editor.isAutomaticSpellingCorrectionEnabled = false
                editor.isAutomaticTextReplacementEnabled = false
                editor.isAutomaticTextCompletionEnabled = false
                editor.isAutomaticQuoteSubstitutionEnabled = false
                editor.isAutomaticDashSubstitutionEnabled = false
                editor.inlinePredictionType = .no
            }
            // Yazarken tıklamalar bu görünüme değil içindeki düzenleyiciye gider; boş yere tıklamak da odağı almaz.
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let isInside = event.window === self.window && self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                        // Önce tıklama işlensin: önerinin kendisine basılmış olabilir.
                        DispatchQueue.main.async { if !isInside { self.onLeave() } else if self.currentEditor() != nil { self.onClick() } }
                    }
                    return event
                }
            }
            return true
        }

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            stopWatching()
        }

        override func viewWillMove(toWindow new: NSWindow?) {
            if new == nil { stopWatching() }
            super.viewWillMove(toWindow: new)
        }

        private func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            onLeave()
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressField
        var handledFocusRequest = 0
        /// Kullanıcı bir şey yazdı ve henüz onaylamadı.
        var isEdited = false

        init(_ parent: AddressField) { self.parent = parent }

        func controlTextDidChange(_ n: Notification) {
            isEdited = true
            if let f = n.object as? NSTextField { parent.suggester.update(f.stringValue, in: parent.browser) }
        }

        func controlTextDidEndEditing(_ n: Notification) { isEdited = false }

        func clicked(_ f: Field) {
            if !parent.suggester.isOpen { parent.suggester.update(isEdited ? f.stringValue : "", in: parent.browser) }
        }

        private func move(_ step: Int, _ f: NSTextField) {
            let s = parent.suggester
            guard s.isOpen else { return s.update(isEdited ? f.stringValue : "", in: parent.browser) }
            guard let fill = s.move(step) else { return }
            // Boş kutuda gezerken listeden çıkınca sayfanın adresi geri gelir.
            let text = fill.isEmpty ? parent.text : fill
            isEdited = true
            f.stringValue = text
            f.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)):
                if let f = control as? NSTextField { move(1, f) }
                return true
            case #selector(NSResponder.moveUp(_:)):
                if let f = control as? NSTextField { move(-1, f) }
                return true
            case #selector(NSResponder.insertNewline(_:)):
                let text = control.stringValue, picked = parent.suggester.picked
                control.window?.makeFirstResponder(nil)
                if let picked { parent.onOpen(picked.url) } else { parent.onSubmit(text) }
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
