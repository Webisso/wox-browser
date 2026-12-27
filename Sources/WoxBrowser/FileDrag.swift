import AppKit
import SwiftUI

/// Bir satırın üstüne konur: tıklama `onClick`'e gider, çekilince dosyanın kendisi sürüklenir. Finder'dan
/// sürüklenmiş gibidir; sayfadaki yükleme alanına, sekme şeridine ya da başka uygulamaya bırakılabilir.
struct FileDragArea: NSViewRepresentable {
    let file: URL
    let icon: NSImage
    let onClick: () -> Void
    var onDragging: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ v: Area, context: Context) { v.actions = self }

    final class Area: NSView {
        var actions: FileDragArea?
        private var start: NSPoint?
        /// Testler gerçek bir sürükleme başlatmasın.
        var begin: ((NSDraggingItem, NSEvent, FileDragSource) -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// Sağ tık alttaki menüye geçer.
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let type = NSApp.currentEvent?.type, [.rightMouseDown, .rightMouseUp].contains(type) { return nil }
            if NSApp.currentEvent?.type == .leftMouseDown, NSEvent.modifierFlags.contains(.control) { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) { start = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let from = start, let actions else { return }
            let p = event.locationInWindow
            guard hypot(p.x - from.x, p.y - from.y) > 4 else { return }
            start = nil
            guard FileManager.default.fileExists(atPath: actions.file.path) else { return NSSound.beep() }
            let item = NSDraggingItem(pasteboardWriter: actions.file as NSURL)
            let at = convert(p, from: nil)
            item.setDraggingFrame(NSRect(x: at.x - 20, y: at.y - 20, width: 40, height: 40), contents: actions.icon)
            let source = FileDragSource(onEnd: actions.onDragging)
            actions.onDragging(true)
            if let begin { begin(item, event, source) } else { beginDraggingSession(with: [item], event: event, source: source) }
        }

        override func mouseUp(with event: NSEvent) {
            if start != nil { actions?.onClick() }
            start = nil
        }
    }
}

/// Satır sürükleme sırasında ekrandan kalksa da sonuna kadar yaşar.
final class FileDragSource: NSObject, NSDraggingSource {
    private let onEnd: (Bool) -> Void
    private var keep: FileDragSource?

    init(onEnd: @escaping (Bool) -> Void) {
        self.onEnd = onEnd
        super.init()
        keep = self
    }

    /// Yalnızca kopya: bırakılan yer indirilen dosyayı yerinden taşıyamaz.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { ended() }

    func ended() {
        onEnd(false)
        keep = nil
    }
}
