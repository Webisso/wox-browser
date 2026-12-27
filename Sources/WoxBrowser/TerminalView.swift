import AppKit

/// Terminal ekranını çizer; klavyeyi, fareyi, seçimi ve panoyu karşılar.
final class TerminalView: NSView, NSTextInputClient {
    let screen: TerminalScreen
    /// Yazılanlar bağlantıya gider.
    var onInput: ([UInt8]) -> Void = { _ in }
    var onResize: (_ columns: Int, _ rows: Int) -> Void = { _, _ in }
    /// ⌘ ile tıklanan bağlantı.
    var onOpen: (URL) -> Void = { _ in }

    static let background = NSColor(srgbRed: 0.075, green: 0.082, blue: 0.106, alpha: 1)
    private static let foreground = NSColor(srgbRed: 0.87, green: 0.89, blue: 0.92, alpha: 1)
    private static let margin: CGFloat = 10

    private var fonts: [NSFont] = []        // düz, kalın, eğik, kalın eğik
    private(set) var cell = CGSize(width: 8, height: 16)
    private var baseline: CGFloat = 12
    var fontSize: CGFloat = 13 { didSet { if fontSize != oldValue { measure() } } }

    /// Kaç satır geriye kaydırıldı; 0: en alt.
    private var back = 0 { didSet { if back != oldValue { needsDisplay = true } } }
    private var wheel: CGFloat = 0
    /// Seçim silinen satırları da sayan mutlak satır numaralarıyla tutulur.
    private var anchor: TerminalScreen.Point?, selection: (start: TerminalScreen.Point, end: TerminalScreen.Point)?
    private enum Unit { case letter, word, line }
    private var unit = Unit.letter
    private var marked = ""
    private var pressed: Int?

    init(screen: TerminalScreen) {
        self.screen = screen
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 480))
        clipsToBounds = true      // yan paneldeyken başlığın üstünü boyamasın
        measure()
        setAccessibilityElement(true)
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Terminal")
    }

    required init?(coder: NSCoder) { fatalError("Kullanılmıyor") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityValue() -> Any? { screen.visibleText }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    private func measure() {
        let base = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular), bold = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        func italic(_ f: NSFont) -> NSFont { NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(.italic.union(f.fontDescriptor.symbolicTraits)), size: fontSize) ?? f }
        fonts = [base, bold, italic(base), italic(bold)]
        cell = CGSize(width: ("M" as NSString).size(withAttributes: [.font: base]).width, height: ceil(base.ascender - base.descender + base.leading) + 2)
        baseline = ceil(base.ascender) + 1
        fit()
        needsDisplay = true
    }

    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); fit() }

    private func fit() {
        guard bounds.width > 60, bounds.height > 40 else { return }
        let c = Int((bounds.width - Self.margin * 2) / cell.width), r = Int((bounds.height - Self.margin * 2) / cell.height)
        guard c > 1, r > 0, c != screen.columns || r != screen.rows else { return }
        screen.resize(columns: c, rows: r)
        selection = nil
        back = min(back, screen.history.count)
        onResize(screen.columns, screen.rows)
        needsDisplay = true
    }

    /// Yeni veri işlendi. Geriye kaydırılmışken okunan yer kaymasın.
    func changed(added: Int) {
        if back > 0 { back = min(back + added, screen.history.count) }
        if let s = selection, s.end.line < screen.dropped { selection = nil }
        needsDisplay = true
        inputContext?.invalidateCharacterCoordinates()
    }

    // MARK: Çizim

    /// xterm'in 256 rengi; ilk on altısı koyu zeminde okunacak biçimde seçildi.
    private static let palette: [NSColor] = {
        let base: [UInt32] = [0x2B303B, 0xF07178, 0x9ECE6A, 0xE5C07B, 0x6CA8F7, 0xC792EA, 0x56C8D8, 0xC8CCD4,
                              0x6B7280, 0xFF8B92, 0xB9E88A, 0xFFD995, 0x8FC1FF, 0xDDB3FF, 0x7FE3F0, 0xFFFFFF]
        func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
        let steps = [0, 95, 135, 175, 215, 255]
        return base.map { c(Int($0 >> 16), Int($0 >> 8 & 255), Int($0 & 255)) }
            + (0..<216).map { c(steps[$0 / 36], steps[$0 / 6 % 6], steps[$0 % 6]) }
            + (0..<24).map { c(8 + $0 * 10, 8 + $0 * 10, 8 + $0 * 10) }
    }()

    private static func color(_ ink: TerminalScreen.Ink, _ standard: NSColor) -> NSColor {
        switch ink {
        case .standard: standard
        case .palette(let i): palette[Int(i)]
        case .rgb(let r, let g, let b): NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }

    private static func colors(_ s: TerminalScreen.Style) -> (ink: NSColor, paper: NSColor) {
        var ink = s.ink
        if s.bold, case .palette(let i) = ink, i < 8 { ink = .palette(i + 8) }
        var a = color(ink, foreground), b = color(s.paper, background)
        if s.inverse { swap(&a, &b) }
        if s.faint { a = a.blended(withFraction: 0.4, of: b) ?? a }
        if s.hidden { a = b }
        return (a, b)
    }

    /// En üstte görünen satırın numarası.
    private var firstLine: Int { screen.history.count - back }

    override func draw(_ dirty: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        Self.background.setFill()
        dirty.fill()
        for row in 0..<screen.rows {
            let y = Self.margin + CGFloat(row) * cell.height
            guard y < dirty.maxY, y + cell.height > dirty.minY, firstLine + row < screen.lineCount else { continue }
            draw(screen.line(firstLine + row).cells, at: y, in: context)
        }
        drawSelection()
        drawCursor(context)
    }

    private func draw(_ cells: [TerminalScreen.Cell], at y: CGFloat, in context: CGContext) {
        var x = 0
        let count = min(cells.count, screen.columns)
        while x < count {
            let style = cells[x].style, start = x
            while x < count, cells[x].style == style { x += 1 }
            let (ink, paper) = Self.colors(style)
            if paper != Self.background {
                paper.setFill()
                NSRect(x: Self.margin + CGFloat(start) * cell.width, y: y, width: CGFloat(x - start) * cell.width, height: cell.height).fill()
            }
            draw(cells[start..<x], ink: ink, style: style, y: y, in: context)
        }
    }

    /// Sıradan harfler topluca, ötekiler ızgaradan kaymasın diye tek tek çizilir.
    private func draw(_ cells: ArraySlice<TerminalScreen.Cell>, ink: NSColor, style: TerminalScreen.Style, y: CGFloat, in context: CGContext) {
        var attributes: [NSAttributedString.Key: Any] = [.font: fonts[(style.bold ? 1 : 0) + (style.italic ? 2 : 0)], .foregroundColor: ink, .ligature: 0]
        if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        let decorated = style.underline || style.strike
        func place(_ s: String, _ column: Int) {
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: Self.margin + CGFloat(column) * cell.width, y: y + baseline)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attributes)), context)
        }
        var run = "", from = cells.startIndex
        func flush() { if decorated || run.contains(where: { $0 != " " }) { place(run, from) }; run = "" }
        for i in cells.indices {
            let c = cells[i]
            if c.width == 1, c.text.isASCII || ("\u{A1}"..."\u{17F}").contains(c.text) {
                if run.isEmpty { from = i }
                run.append(c.text)
            } else {
                if !run.isEmpty { flush() }
                if c.width > 0, !drawShape(c.text, i, y, ink) { place(String(c.text), i) }
            }
        }
        if !run.isEmpty { flush() }
    }

    /// Kutu çizgileri yazı tipinden gelirse satır aralarında kopar; kollar (sol, sağ, üst, alt) hücre kenarına kadar çizilir.
    private static let arms: [Character: (Bool, Bool, Bool, Bool)] = [
        "─": (true, true, false, false), "│": (false, false, true, true), "┌": (false, true, false, true), "┐": (true, false, false, true),
        "└": (false, true, true, false), "┘": (true, false, true, false), "├": (false, true, true, true), "┤": (true, false, true, true),
        "┬": (true, true, false, true), "┴": (true, true, true, false), "┼": (true, true, true, true),
    ]

    private func drawShape(_ c: Character, _ column: Int, _ y: CGFloat, _ ink: NSColor) -> Bool {
        let x = Self.margin + CGFloat(column) * cell.width, w = cell.width, h = cell.height
        ink.setFill()
        if let (left, right, up, down) = Self.arms[c] {
            let t: CGFloat = 1, cx = (x + w / 2 - t / 2).rounded(), cy = (y + h / 2 - t / 2).rounded()
            if left || right { NSRect(x: left ? x : cx, y: cy, width: (right ? x + w : cx + t) - (left ? x : cx), height: t).fill() }
            if up || down { NSRect(x: cx, y: up ? y : cy, width: t, height: (down ? y + h : cy + t) - (up ? y : cy)).fill() }
            return true
        }
        switch c {
        case "█": NSRect(x: x, y: y, width: w, height: h).fill()
        case "▀": NSRect(x: x, y: y, width: w, height: h / 2).fill()
        case "▄": NSRect(x: x, y: y + h / 2, width: w, height: h / 2).fill()
        case "▌": NSRect(x: x, y: y, width: w / 2, height: h).fill()
        case "▐": NSRect(x: x + w / 2, y: y, width: w / 2, height: h).fill()
        default: return false
        }
        return true
    }

    private func drawSelection() {
        guard let s = selection else { return }
        NSColor(srgbRed: 0.42, green: 0.62, blue: 1, alpha: 0.32).setFill()
        for row in 0..<screen.rows {
            let line = firstLine + row + screen.dropped
            guard (s.start.line...s.end.line).contains(line) else { continue }
            let a = line == s.start.line ? s.start.column : 0, b = line == s.end.line ? s.end.column : screen.columns
            NSRect(x: Self.margin + CGFloat(a) * cell.width, y: Self.margin + CGFloat(row) * cell.height, width: CGFloat(b - a) * cell.width, height: cell.height).fill(using: .sourceOver)
        }
    }

    private var cursorRect: NSRect {
        NSRect(x: Self.margin + CGFloat(screen.cursor.column) * cell.width, y: Self.margin + CGFloat(screen.cursor.line + back) * cell.height, width: cell.width, height: cell.height)
    }

    private func drawCursor(_ context: CGContext) {
        guard screen.showsCursor || !marked.isEmpty, screen.cursor.line + back < screen.rows else { return }
        var r = cursorRect
        let focused = window?.isKeyWindow == true && window?.firstResponder === self
        if !marked.isEmpty {
            // Yazımı süren harf (´ + e gibi).
            let s = NSAttributedString(string: marked, attributes: [.font: fonts[0], .foregroundColor: Self.background])
            r.size.width = max(cell.width, s.size().width)
            Self.foreground.setFill(); r.fill()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: r.minX, y: r.minY + baseline)
            CTLineDraw(CTLineCreateWithAttributedString(s), context)
            return
        }
        Self.foreground.set()
        guard focused else { return NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke() }
        r.fill()
        var under = screen.screen[screen.cursor.line].cells[screen.cursor.column]
        guard under.width > 0, under.text != " " else { return }
        under.style = .init()
        draw([under][...], ink: Self.background, style: under.style, y: r.minY, column: screen.cursor.column, in: context)
    }

    private func draw(_ cells: ArraySlice<TerminalScreen.Cell>, ink: NSColor, style: TerminalScreen.Style, y: CGFloat, column: Int, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: CGFloat(column) * cell.width, y: 0)
        draw(cells, ink: ink, style: style, y: y, in: context)
        context.restoreGState()
    }

    // MARK: Klavye

    private func send(_ s: String) {
        back = 0
        onInput(Array(s.utf8))
    }

    override func becomeFirstResponder() -> Bool { needsDisplay = true; if screen.reportsFocus { onInput(Array("\u{1B}[I".utf8)) }; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; if screen.reportsFocus { onInput(Array("\u{1B}[O".utf8)) }; return true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(focusChanged), name: name, object: window)
        }
    }

    @objc private func focusChanged() { needsDisplay = true }

    /// Özel tuşların xterm karşılığı.
    static func sequence(_ key: Int, _ flags: NSEvent.ModifierFlags, application: Bool) -> String? {
        let modifier = 1 + (flags.contains(.shift) ? 1 : 0) + (flags.contains(.option) ? 2 : 0) + (flags.contains(.control) ? 4 : 0)
        let e = "\u{1B}"
        func letter(_ c: String) -> String { modifier > 1 ? "\(e)[1;\(modifier)\(c)" : application ? "\(e)O\(c)" : "\(e)[\(c)" }
        func number(_ n: Int) -> String { modifier > 1 ? "\(e)[\(n);\(modifier)~" : "\(e)[\(n)~" }
        func function(_ c: String) -> String { modifier > 1 ? "\(e)[1;\(modifier)\(c)" : "\(e)O\(c)" }
        switch key {
        case NSUpArrowFunctionKey: return letter("A")
        case NSDownArrowFunctionKey: return letter("B")
        // ⌥ ok: kabukta sözcük sözcük gider (macOS Terminal'deki gibi).
        case NSRightArrowFunctionKey: return modifier == 3 ? "\(e)f" : letter("C")
        case NSLeftArrowFunctionKey: return modifier == 3 ? "\(e)b" : letter("D")
        case NSHomeFunctionKey: return letter("H")
        case NSEndFunctionKey: return letter("F")
        case NSInsertFunctionKey: return number(2)
        case NSDeleteFunctionKey: return number(3)
        case NSPageUpFunctionKey: return number(5)
        case NSPageDownFunctionKey: return number(6)
        case NSF1FunctionKey: return function("P")
        case NSF2FunctionKey: return function("Q")
        case NSF3FunctionKey: return function("R")
        case NSF4FunctionKey: return function("S")
        case NSF5FunctionKey...NSF12FunctionKey: return number([15, 17, 18, 19, 20, 21, 23, 24][key - NSF5FunctionKey])
        default: return nil
        }
    }

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection([.shift, .control, .option, .command])
        if flags.contains(.command) { return super.keyDown(with: e) }
        NSCursor.setHiddenUntilMouseMoves(true)
        if !marked.isEmpty { return interpretKeyEvents([e]) }
        let raw = e.charactersIgnoringModifiers?.unicodeScalars.first.map { Int($0.value) } ?? 0
        if flags.contains(.shift), !screen.isAlternate, raw == NSPageUpFunctionKey || raw == NSPageDownFunctionKey {
            return scroll(raw == NSPageUpFunctionKey ? screen.rows - 1 : 1 - screen.rows)
        }
        if let s = Self.sequence(raw, flags, application: screen.arrowsAreApplication) { return send(s) }
        switch e.keyCode {
        case 36, 76: return send(flags.contains(.option) ? "\u{1B}\r" : "\r")
        case 51: return send(flags.contains(.option) ? "\u{1B}\u{7F}" : flags.contains(.control) ? "\u{08}" : "\u{7F}")
        case 48: return send(flags.contains(.shift) ? "\u{1B}[Z" : "\t")
        case 53: return send("\u{1B}")
        default: break
        }
        if flags.contains(.control) {
            if let c = e.characters?.unicodeScalars.first, c.value < 0x20 { return send(String(c)) }
            // Türkçe klavyede denetim karakteri üretmeyen birleşimler.
            let special: [Int: String] = [0x20: "\0", 0x40: "\0", 0x32: "\0", 0x5B: "\u{1B}", 0x5C: "\u{1C}", 0x5D: "\u{1D}", 0x36: "\u{1E}", 0x2D: "\u{1F}", 0x2F: "\u{1F}", 0x131: "\t"]
            if let s = special[raw] { return send(s) }
        }
        interpretKeyEvents([e])
    }

    override func doCommand(by selector: Selector) {}

    func insertText(_ string: Any, replacementRange: NSRange) {
        marked = ""
        needsDisplay = true
        let s = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        if !s.isEmpty { send(s) }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        needsDisplay = true
    }

    func unmarkText() { marked = ""; needsDisplay = true }
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { 0 }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        window.map { $0.convertToScreen(convert(cursorRect, to: nil)) } ?? .zero
    }

    // MARK: Pano

    @objc func copy(_ sender: Any?) {
        guard let text = selectedText else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func paste(_ sender: Any?) { if let s = NSPasteboard.general.string(forType: .string) { paste(text: s) } }

    /// Yapıştırılan metin, yapıştırmayı bitiren gizli bir dizi içerse de komut olarak çalışamaz.
    func paste(text: String) {
        var s = text.replacing("\r\n", with: "\n").replacing("\n", with: "\r")
        if screen.bracketsPaste {
            s = String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\r" || $0 == "\t" }))
            s = "\u{1B}[200~\(s)\u{1B}[201~"
        }
        send(s)
    }

    override func selectAll(_ sender: Any?) {
        selection = (.init(line: screen.dropped, column: 0), .init(line: screen.dropped + screen.lineCount - 1, column: screen.columns))
        needsDisplay = true
    }

    var selectedText: String? {
        guard let s = selection, s.start < s.end, s.end.line >= screen.dropped else { return nil }
        func local(_ p: TerminalScreen.Point) -> TerminalScreen.Point { p.line < screen.dropped ? .init(line: 0, column: 0) : .init(line: p.line - screen.dropped, column: p.column) }
        return screen.text(from: local(s.start), to: local(s.end))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.autoenablesItems = false
        let copy = m.addItem(withTitle: "Kopyala", action: #selector(copy(_:)), keyEquivalent: "")
        copy.isEnabled = selectedText != nil
        m.addItem(withTitle: "Yapıştır", action: #selector(paste(_:)), keyEquivalent: "")
        m.addItem(withTitle: "Tümünü Seç", action: #selector(selectAll(_:)), keyEquivalent: "")
        m.items.forEach { $0.target = self }
        return m
    }

    // MARK: Fare

    private func point(_ e: NSEvent) -> TerminalScreen.Point {
        let p = convert(e.locationInWindow, from: nil)
        let row = min(max(Int(((p.y - Self.margin) / cell.height).rounded(.down)), 0), screen.rows - 1)
        // Harfin sağ yarısı bir sonraki sınır sayılır.
        let column = unit == .letter ? Int(((p.x - Self.margin) / cell.width).rounded()) : Int((p.x - Self.margin) / cell.width)
        return .init(line: firstLine + row + screen.dropped, column: min(max(column, 0), screen.columns))
    }

    private func report(_ e: NSEvent, _ button: Int, down: Bool = true) {
        let p = convert(e.locationInWindow, from: nil)
        let x = min(max(Int((p.x - Self.margin) / cell.width), 0), screen.columns - 1) + 1, y = min(max(Int((p.y - Self.margin) / cell.height), 0), screen.rows - 1) + 1
        let code = button + (e.modifierFlags.contains(.option) ? 8 : 0) + (e.modifierFlags.contains(.control) ? 16 : 0)
        if screen.mouseIsSGR { onInput(Array("\u{1B}[<\(code);\(x);\(y)\(down ? "M" : "m")".utf8)) }
        else if x < 224, y < 224 { onInput(Array("\u{1B}[M".utf8) + [UInt8(32 + (down ? code : 3)), UInt8(32 + x), UInt8(32 + y)]) }
    }

    /// ⇧ basılıyken programın fare isteği yok sayılır ve metin seçilir.
    private func isReported(_ e: NSEvent) -> Bool { screen.mouse != .off && back == 0 && !e.modifierFlags.contains(.shift) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        unit = .word
        let exact = point(e)
        if e.modifierFlags.contains(.command) { if let url = link(at: exact) { onOpen(url) }; return }
        if isReported(e) { pressed = 0; return report(e, 0) }
        unit = [.letter, .letter, .word, .line][min(e.clickCount, 3)]
        let p = unit == .letter ? point(e) : exact
        if e.modifierFlags.contains(.shift), let s = selection { anchor = p < s.end ? s.end : s.start } else { anchor = p }
        extend(to: p)
    }

    override func mouseDragged(with e: NSEvent) {
        if pressed != nil { if screen.mouse == .drag || screen.mouse == .all { report(e, 32) }; return }
        guard anchor != nil else { return }
        let y = convert(e.locationInWindow, from: nil).y
        if y < 0 { scroll(1) } else if y > bounds.height { scroll(-1) }
        extend(to: point(e))
    }

    override func mouseUp(with e: NSEvent) {
        if pressed != nil { pressed = nil; return report(e, 0, down: false) }
        anchor = nil
    }

    private func extend(to p: TerminalScreen.Point) {
        guard let anchor else { return }
        var a = min(anchor, p), b = max(anchor, p)
        switch unit {
        case .letter: break
        case .word: a.column = word(a).lowerBound; b.column = word(b).upperBound
        case .line: a.column = 0; b.column = screen.columns
        }
        selection = a < b ? (a, b) : nil
        needsDisplay = true
    }

    private func word(_ p: TerminalScreen.Point) -> Range<Int> {
        let i = p.line - screen.dropped
        guard (0..<screen.lineCount).contains(i) else { return 0..<0 }
        let cells = screen.line(i).cells, x = min(p.column, cells.count - 1)
        func part(_ c: Character) -> Bool { c.isLetter || c.isNumber || "_-./~:@%+=?&#".contains(c) }
        guard cells[x].width == 0 || part(cells[x].text) else { return x..<(x + 1) }
        var a = x, b = x + 1
        while a > 0, cells[a - 1].width == 0 || part(cells[a - 1].text) { a -= 1 }
        while b < cells.count, cells[b].width == 0 || part(cells[b].text) { b += 1 }
        return a..<b
    }

    private func link(at p: TerminalScreen.Point) -> URL? {
        let r = word(p), i = p.line - screen.dropped
        guard !r.isEmpty else { return nil }
        let s = screen.text(from: .init(line: i, column: r.lowerBound), to: .init(line: i, column: r.upperBound))
        guard let start = s.range(of: "https?://", options: .regularExpression) else { return nil }
        return URL(string: String(s[start.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: ".:,")))
    }

    private func scroll(_ lines: Int) { back = min(max(back + lines, 0), screen.history.count) }

    override func scrollWheel(with e: NSEvent) {
        wheel += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / cell.height : e.scrollingDeltaY * 3
        let n = Int(wheel)
        guard n != 0 else { return }
        wheel -= CGFloat(n)
        if isReported(e) { for _ in 0..<min(abs(n), 10) { report(e, n > 0 ? 64 : 65) } }
        else if screen.isAlternate {
            // less, man gibi programlar tekerleği ok tuşu olarak anlar.
            let key = Self.sequence(n > 0 ? NSUpArrowFunctionKey : NSDownArrowFunctionKey, [], application: screen.arrowsAreApplication)!
            onInput(Array(String(repeating: key, count: min(abs(n), 10)).utf8))
        } else { scroll(n) }
    }
}
