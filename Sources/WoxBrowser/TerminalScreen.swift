import Foundation

/// Terminalin ekranı: gelen baytları xterm kurallarıyla harflere, renklere ve imleç hareketlerine çevirir.
/// Çizim ve bağlantı burada değildir.
final class TerminalScreen {
    enum Ink: Equatable { case standard, palette(UInt8), rgb(UInt8, UInt8, UInt8) }

    struct Style: Equatable {
        var ink = Ink.standard, paper = Ink.standard
        var bold = false, faint = false, italic = false, underline = false, inverse = false, hidden = false, strike = false
    }

    struct Cell: Equatable {
        var text: Character = " "
        var style = Style()
        /// 2: geniş harf (Çince, emoji), 0: geniş harfin ikinci yarısı.
        var width: UInt8 = 1
    }

    struct Line { var cells: [Cell]; var wraps = false }
    struct Point: Equatable, Comparable {
        var line: Int, column: Int
        static func < (a: Point, b: Point) -> Bool { (a.line, a.column) < (b.line, b.column) }
    }

    enum Mouse { case off, click, drag, all }

    private(set) var columns: Int, rows: Int
    /// Yukarı kayıp ekrandan çıkan satırlar.
    private(set) var history: [Line] = []
    /// Sınırı aşınca baştan silinen satır sayısı; seçim bununla yerinde tutulur.
    private(set) var dropped = 0
    private(set) var screen: [Line]
    private(set) var cursor = Point(line: 0, column: 0)
    private(set) var showsCursor = true, isAlternate = false
    private(set) var arrowsAreApplication = false, bracketsPaste = false, reportsFocus = false, mouseIsSGR = false
    private(set) var mouse = Mouse.off
    private(set) var title = ""
    /// Karşı tarafa giden yanıtlar (imlecin yeri, terminal türü).
    var reply: (String) -> Void = { _ in }
    static let limit = 10_000

    private struct Saved { var cursor = Point(line: 0, column: 0), style = Style(), origin = false, drawing = [false, false], shift = 0 }
    private var style = Style(), saved = Saved(), otherSaved = Saved()
    private var other: [Line]
    private var top = 0, bottom: Int
    private var wrapPending = false, wraps = true, inserts = false, origin = false
    private var tabs: Set<Int> = []
    /// Çizgi çizme harfleri açık mı (G0, G1) ve hangisi kullanılıyor.
    private var drawing = [false, false], shift = 0
    private var last: Character = " "

    private enum State { case ground, escape, charset(Int), pattern, skipOne, csi, osc, string }
    private var state = State.ground
    private var params = "", text: [UInt8] = [], sawEscape = false
    private var utf: [UInt8] = [], needed = 0

    init(columns: Int = 80, rows: Int = 24) {
        self.columns = columns
        self.rows = rows
        bottom = rows - 1
        screen = Self.blank(rows, columns)
        other = screen
        resetTabs()
    }

    private static func blank(_ rows: Int, _ columns: Int) -> [Line] { Array(repeating: Line(cells: Array(repeating: Cell(), count: columns)), count: rows) }
    private func resetTabs() { tabs = Set(stride(from: 0, to: 1000, by: 8)) }
    /// Silinen yerler o anki arka plan rengini alır.
    private var empty: Cell { Cell(style: Style(paper: style.paper)) }
    private var emptyLine: Line { Line(cells: Array(repeating: empty, count: columns)) }

    var lineCount: Int { history.count + screen.count }
    func line(_ i: Int) -> Line { i < history.count ? history[i] : screen[i - history.count] }

    // MARK: Boyut

    func resize(columns c: Int, rows r: Int) {
        let c = max(2, c), r = max(1, r)
        guard c != columns || r != rows else { return }
        func fit(_ lines: [Line], cursor y: inout Int, keepsHistory: Bool) -> [Line] {
            var lines = lines
            if lines.count > r {
                // Önce imlecin altındaki boş satırlar, sonra üstten.
                while lines.count > r, lines.count - 1 > y, lines.last!.cells.allSatisfy({ $0.text == " " }) { lines.removeLast() }
                let extra = lines.count - r
                if extra > 0 {
                    if keepsHistory { history += lines.prefix(extra) }
                    lines.removeFirst(extra)
                    y = max(0, y - extra)
                }
            } else if keepsHistory, !history.isEmpty {
                let back = min(r - lines.count, history.count)
                lines = history.suffix(back) + lines
                history.removeLast(back)
                y += back
            }
            for i in lines.indices {
                if lines[i].cells.count > c { lines[i].cells.removeLast(lines[i].cells.count - c) }
                else if lines[i].cells.count < c { lines[i].cells += Array(repeating: Cell(), count: c - lines[i].cells.count) }
            }
            while lines.count < r { lines.append(Line(cells: Array(repeating: Cell(), count: c))) }
            return lines
        }
        var y = cursor.line, otherY = otherSaved.cursor.line
        screen = fit(screen, cursor: &y, keepsHistory: !isAlternate)
        other = fit(other, cursor: &otherY, keepsHistory: isAlternate)
        otherSaved.cursor.line = min(otherY, r - 1)
        columns = c
        rows = r
        top = 0
        bottom = r - 1
        cursor = Point(line: min(y, r - 1), column: min(cursor.column, c - 1))
        wrapPending = false
    }

    // MARK: Gelen baytlar

    func feed(_ data: some Sequence<UInt8>) { for b in data { take(b) } }
    func feed(_ s: String) { feed(s.utf8) }

    private func take(_ b: UInt8) {
        switch state {
        case .osc, .string:
            // BEL ya da ESC \ ile biter.
            if sawEscape {
                sawEscape = false
                finishString()
                if b != 0x5C { state = .escape; take(b) }
            } else if b == 0x1B { sawEscape = true }
            else if b == 0x07 || b == 0x18 || b == 0x1A { finishString() }
            else if text.count < 4096 { text.append(b) }
            return
        default: break
        }
        if needed > 0 {
            if b & 0xC0 == 0x80 {
                utf.append(b); needed -= 1
                if needed == 0 { put(String(decoding: utf, as: UTF8.self).unicodeScalars.first ?? "\u{FFFD}") }
                return
            }
            needed = 0
            put("\u{FFFD}")
        }
        if b == 0x1B { state = .escape; return }
        if b < 0x20 { if b == 0x18 || b == 0x1A { state = .ground } else { control(b) }; return }
        switch state {
        case .ground:
            if b < 0x7F { put(Unicode.Scalar(b)) }
            else if b >= 0xC2, b < 0xF5 { utf = [b]; needed = b < 0xE0 ? 1 : b < 0xF0 ? 2 : 3 }
            else if b >= 0x80 { put("\u{FFFD}") }
        case .escape: escape(b)
        case .charset(let n): drawing[n] = b == 0x30; state = .ground
        case .skipOne: state = .ground
        case .pattern:
            if b == 0x38 { screen = screen.map { _ in Line(cells: Array(repeating: Cell(text: "E"), count: columns)) } }
            state = .ground
        case .csi:
            if (0x40...0x7E).contains(b) { state = .ground; command(Character(Unicode.Scalar(b))) }
            else if params.utf8.count < 256 { params.unicodeScalars.append(Unicode.Scalar(b)) }
        case .osc, .string: break
        }
    }

    private func control(_ b: UInt8) {
        switch b {
        case 0x08: cursor.column = max(0, cursor.column - 1); wrapPending = false
        case 0x09:
            cursor.column = ((cursor.column + 1)..<max(columns, cursor.column + 1)).first(where: tabs.contains) ?? columns - 1
        case 0x0A, 0x0B, 0x0C: newLine()
        case 0x0D: cursor.column = 0; wrapPending = false
        case 0x0E: shift = 1
        case 0x0F: shift = 0
        default: break
        }
    }

    private func escape(_ b: UInt8) {
        state = .ground
        switch b {
        case 0x5B: params = ""; state = .csi                       // [
        case 0x5D: text = []; sawEscape = false; state = .osc                       // ]
        case 0x50, 0x58, 0x5E, 0x5F: text = []; sawEscape = false; state = .string  // P X ^ _
        case 0x28: state = .charset(0)
        case 0x29: state = .charset(1)
        case 0x23: state = .pattern
        case 0x20, 0x25, 0x2A, 0x2B: state = .skipOne              // iki baytlık, bizde etkisi olmayan diziler
        case 0x37: save()
        case 0x38: restore()
        case 0x44: newLine()
        case 0x45: cursor.column = 0; newLine()
        case 0x48: tabs.insert(cursor.column)
        case 0x4D: if cursor.line == top { scrollDown(1) } else if cursor.line > 0 { cursor.line -= 1 }; wrapPending = false
        case 0x63: reset()
        default: break
        }
    }

    private func finishString() {
        if case .osc = state {
            let s = String(decoding: text, as: UTF8.self)
            if let semi = s.firstIndex(of: ";"), ["0", "2"].contains(s[..<semi]) {
                title = String(s[s.index(after: semi)...].filter { !$0.unicodeScalars.contains { $0.value < 0x20 } }.prefix(200))
            }
        }
        state = .ground
        text = []
    }

    private func reset() {
        screen = Self.blank(rows, columns); other = screen
        style = Style(); saved = Saved(); otherSaved = Saved(); cursor = Point(line: 0, column: 0)
        top = 0; bottom = rows - 1
        wrapPending = false; wraps = true; inserts = false; origin = false; drawing = [false, false]; shift = 0
        showsCursor = true; isAlternate = false; arrowsAreApplication = false; bracketsPaste = false; reportsFocus = false; mouseIsSGR = false; mouse = .off
        resetTabs()
    }

    // MARK: Yazma

    private static let box: [Character: Character] = [
        "`": "◆", "a": "▒", "f": "°", "g": "±", "h": "␤", "i": "␋", "j": "┘", "k": "┐", "l": "┌", "m": "└", "n": "┼", "o": "⎺", "p": "⎻", "q": "─",
        "r": "⎼", "s": "⎽", "t": "├", "u": "┤", "v": "┴", "w": "┬", "x": "│", "y": "≤", "z": "≥", "{": "π", "|": "≠", "}": "£", "~": "·",
    ]

    static func width(_ s: Unicode.Scalar) -> Int {
        let v = s.value
        if v < 0x300 { return v == 0xAD ? 0 : 1 }
        switch s.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        switch v {
        case 0x1160...0x11FF: return 0
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0xA4CF, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60,
             0xFFE0...0xFFE6, 0x20000...0x3FFFD: return 2
        default: return s.properties.isEmojiPresentation ? 2 : 1
        }
    }

    private func put(_ s: Unicode.Scalar) {
        let w = Self.width(s)
        if w == 0 {
            // Birleşen işaret önceki harfe eklenir.
            var x = wrapPending ? cursor.column : cursor.column - 1
            guard x >= 0 else { return }
            if screen[cursor.line].cells[x].width == 0, x > 0 { x -= 1 }
            var t = String(screen[cursor.line].cells[x].text)
            t.unicodeScalars.append(s)
            if t.count == 1, t.unicodeScalars.count < 12 { screen[cursor.line].cells[x].text = Character(t) }
            return
        }
        var c = Character(s)
        if drawing[shift], let d = Self.box[c] { c = d }
        write(c, w)
    }

    private func write(_ c: Character, _ w: Int) {
        if wrapPending || (w == 2 && cursor.column == columns - 1 && wraps) {
            screen[cursor.line].wraps = true
            cursor.column = 0
            newLine()
        }
        wrapPending = false
        let y = cursor.line, x = min(cursor.column, columns - w)
        if inserts {
            screen[y].cells.insert(contentsOf: Array(repeating: empty, count: w), at: x)
            screen[y].cells.removeLast(w)
        }
        split(y, x); if w == 2 { split(y, x + 1) }
        screen[y].cells[x] = Cell(text: c, style: style, width: UInt8(w))
        if w == 2 { screen[y].cells[x + 1] = Cell(text: " ", style: style, width: 0) }
        last = c
        if x + w >= columns { cursor.column = columns - 1; wrapPending = wraps } else { cursor.column = x + w }
    }

    /// Geniş harfin bir yarısının üstüne yazılırsa öbür yarısı boşa çıkar.
    private func split(_ y: Int, _ x: Int) {
        guard x < columns else { return }
        switch screen[y].cells[x].width {
        case 0 where x > 0: screen[y].cells[x - 1].text = " "; screen[y].cells[x - 1].width = 1; screen[y].cells[x].width = 1
        case 2 where x + 1 < columns: screen[y].cells[x + 1].width = 1
        default: break
        }
    }

    private func newLine() {
        wrapPending = false
        if cursor.line == bottom { scrollUp(1) } else if cursor.line < rows - 1 { cursor.line += 1 }
    }

    private func scrollUp(_ n: Int) {
        let n = min(max(n, 0), bottom - top + 1)
        guard n > 0 else { return }
        if top == 0, !isAlternate {
            history += screen[0..<n]
            // Her satırda değil, topluca silinir.
            if history.count > Self.limit + 1000 { dropped += history.count - Self.limit; history.removeFirst(history.count - Self.limit) }
        }
        screen.removeSubrange(top..<(top + n))
        screen.insert(contentsOf: Array(repeating: emptyLine, count: n), at: bottom - n + 1)
    }

    private func scrollDown(_ n: Int, from start: Int? = nil) {
        let start = start ?? top, n = min(max(n, 0), bottom - start + 1)
        guard n > 0 else { return }
        screen.removeSubrange((bottom - n + 1)...bottom)
        screen.insert(contentsOf: Array(repeating: emptyLine, count: n), at: start)
    }

    private func erase(_ y: Int, _ range: Range<Int>) {
        let r = range.clamped(to: 0..<columns)
        guard !r.isEmpty else { return }
        split(y, r.lowerBound); split(y, r.upperBound - 1)
        for x in r { screen[y].cells[x] = empty }
        if r.upperBound == columns { screen[y].wraps = false }
    }

    private func save() { saved = Saved(cursor: cursor, style: style, origin: origin, drawing: drawing, shift: shift) }
    private func restore() {
        cursor = Point(line: min(saved.cursor.line, rows - 1), column: min(saved.cursor.column, columns - 1))
        style = saved.style; origin = saved.origin; drawing = saved.drawing; shift = saved.shift
        wrapPending = false
    }

    private func move(line: Int, column: Int) {
        let low = origin ? top : 0, high = origin ? bottom : rows - 1
        cursor = Point(line: min(max(line + low, low), high), column: min(max(column, 0), columns - 1))
        wrapPending = false
    }

    private func alternate(_ on: Bool, saves: Bool) {
        guard on != isAlternate else { return }
        if on, saves { save() }
        swap(&screen, &other)
        swap(&saved, &otherSaved)
        isAlternate = on
        if on { screen = Self.blank(rows, columns) } else if saves { restore() }
        wrapPending = false
    }

    // MARK: Komutlar

    private func command(_ final: Character) {
        let mark = params.first.flatMap { "?>=<".contains($0) ? $0 : nil }
        let body = mark == nil ? params[...] : params.dropFirst()
        let extra = body.last.flatMap { " !\"$'*".contains($0) ? $0 : nil }
        let groups = (extra == nil ? body : body.dropLast()).split(separator: ";", omittingEmptySubsequences: false)
        let list = groups.map { min(Int($0.prefix { $0 != ":" }) ?? 0, 100_000) }
        func n(_ i: Int = 0, _ fallback: Int = 1) -> Int { i < list.count && list[i] > 0 ? list[i] : fallback }

        if extra == "!" , final == "p" { style = Style(); origin = false; wraps = true; inserts = false; top = 0; bottom = rows - 1; showsCursor = true; arrowsAreApplication = false; return }
        if extra != nil { return }
        if let mark {
            if mark == "?", final == "h" || final == "l" { list.forEach { mode($0, final == "h") } }
            if mark == ">", final == "c" { reply("\u{1B}[>0;276;0c") }
            if mark == "?", final == "J" || final == "K" { params.removeFirst(); command(final) }
            return
        }
        switch final {
        case "@":
            let k = min(n(), columns - cursor.column)
            split(cursor.line, cursor.column)
            screen[cursor.line].cells.insert(contentsOf: Array(repeating: empty, count: k), at: cursor.column)
            screen[cursor.line].cells.removeLast(k)
            wrapPending = false
        case "A": cursor.line = max(cursor.line - n(), cursor.line >= top ? top : 0); wrapPending = false
        case "B", "e": cursor.line = min(cursor.line + n(), cursor.line <= bottom ? bottom : rows - 1); wrapPending = false
        case "C", "a": cursor.column = min(cursor.column + n(), columns - 1); wrapPending = false
        case "D": cursor.column = max(cursor.column - n(), 0); wrapPending = false
        case "E": cursor = Point(line: min(cursor.line + n(), cursor.line <= bottom ? bottom : rows - 1), column: 0); wrapPending = false
        case "F": cursor = Point(line: max(cursor.line - n(), cursor.line >= top ? top : 0), column: 0); wrapPending = false
        case "G", "`": cursor.column = min(n(), columns) - 1; wrapPending = false
        case "d": move(line: n() - 1, column: cursor.column)
        case "H", "f": move(line: n() - 1, column: n(1) - 1)
        case "I": for _ in 0..<min(n(), columns) { control(9) }
        case "Z": for _ in 0..<min(n(), columns) { cursor.column = (0..<cursor.column).last(where: tabs.contains) ?? 0 }; wrapPending = false
        case "J":
            switch n(0, 0) {
            case 0: erase(cursor.line, cursor.column..<columns); for y in (cursor.line + 1)..<max(rows, cursor.line + 1) { screen[y] = emptyLine }
            case 1: for y in 0..<cursor.line { screen[y] = emptyLine }; erase(cursor.line, 0..<(cursor.column + 1))
            case 2: for y in 0..<rows { screen[y] = emptyLine }
            case 3: dropped += history.count; history = []
            default: break
            }
            wrapPending = false
        case "K":
            switch n(0, 0) {
            case 0: erase(cursor.line, cursor.column..<columns)
            case 1: erase(cursor.line, 0..<(cursor.column + 1))
            default: erase(cursor.line, 0..<columns)
            }
            wrapPending = false
        case "L": if (top...bottom).contains(cursor.line) { scrollDown(n(), from: cursor.line); cursor.column = 0; wrapPending = false }
        case "M":
            guard (top...bottom).contains(cursor.line) else { return }
            let k = min(n(), bottom - cursor.line + 1)
            screen.removeSubrange(cursor.line..<(cursor.line + k))
            screen.insert(contentsOf: Array(repeating: emptyLine, count: k), at: bottom - k + 1)
            cursor.column = 0
            wrapPending = false
        case "P":
            let k = min(n(), columns - cursor.column)
            split(cursor.line, cursor.column); split(cursor.line, cursor.column + k - 1)
            screen[cursor.line].cells.removeSubrange(cursor.column..<(cursor.column + k))
            screen[cursor.line].cells += Array(repeating: empty, count: k)
            wrapPending = false
        case "X": erase(cursor.line, cursor.column..<min(columns, cursor.column + n())); wrapPending = false
        case "S": scrollUp(n())
        case "T": if list.count <= 1 { scrollDown(n()) }
        case "b": let w = Self.width(last.unicodeScalars.first!); for _ in 0..<min(n(), columns * rows) { write(last, w) }
        case "c": if n(0, 0) == 0 { reply("\u{1B}[?62;22c") }
        case "g": if n(0, 0) == 3 { tabs = [] } else { tabs.remove(cursor.column) }
        case "h", "l": if list.contains(4) { inserts = final == "h" }
        case "m": paint(groups.isEmpty ? ["0"] : groups)
        case "n":
            if n(0, 0) == 5 { reply("\u{1B}[0n") }
            if n(0, 0) == 6 { reply("\u{1B}[\(cursor.line - (origin ? top : 0) + 1);\(cursor.column + 1)R") }
        case "r":
            let a = n() - 1, b = min(n(1, rows), rows) - 1
            if a < b { top = a; bottom = b; move(line: 0, column: 0) }
        case "s": save()
        case "u": restore()
        default: break
        }
    }

    private func mode(_ m: Int, _ on: Bool) {
        switch m {
        case 1: arrowsAreApplication = on
        case 6: origin = on; move(line: 0, column: 0)
        case 7: wraps = on; if !on { wrapPending = false }
        case 25: showsCursor = on
        case 47, 1047: alternate(on, saves: false)
        case 1049: alternate(on, saves: true)
        case 1048: if on { save() } else { restore() }
        case 1000: mouse = on ? .click : .off
        case 1002: mouse = on ? .drag : .off
        case 1003: mouse = on ? .all : .off
        case 1004: reportsFocus = on
        case 1006: mouseIsSGR = on
        case 2004: bracketsPaste = on
        default: break
        }
    }

    private func paint(_ groups: [Substring]) {
        var i = 0
        func number(_ s: Substring) -> Int { Int(s) ?? 0 }
        func byte(_ v: Int) -> UInt8 { UInt8(clamping: v) }
        while i < groups.count {
            let parts = groups[i].split(separator: ":", omittingEmptySubsequences: false), code = number(parts.first ?? "")
            i += 1
            switch code {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.faint = true
            case 3: style.italic = true
            case 4: style.underline = parts.count < 2 || number(parts[1]) != 0
            case 7: style.inverse = true
            case 8: style.hidden = true
            case 9: style.strike = true
            case 21: style.underline = true
            case 22: style.bold = false; style.faint = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 28: style.hidden = false
            case 29: style.strike = false
            case 30...37: style.ink = .palette(byte(code - 30))
            case 39: style.ink = .standard
            case 40...47: style.paper = .palette(byte(code - 40))
            case 49: style.paper = .standard
            case 90...97: style.ink = .palette(byte(code - 82))
            case 100...107: style.paper = .palette(byte(code - 92))
            case 38, 48, 58:
                var ink: Ink?
                if parts.count > 1 {
                    // 38:5:n ya da 38:2:[renk uzayı]:r:g:b
                    let v = parts.dropFirst().map(number)
                    if v[0] == 5, v.count > 1 { ink = .palette(byte(v[1])) }
                    if v[0] == 2, v.count >= 4 { let c = v.suffix(3).map(byte); ink = .rgb(c[0], c[1], c[2]) }
                } else if i < groups.count {
                    let kind = number(groups[i])
                    if kind == 5, i + 1 < groups.count { ink = .palette(byte(number(groups[i + 1]))); i += 2 }
                    else if kind == 2, i + 3 < groups.count { ink = .rgb(byte(number(groups[i + 1])), byte(number(groups[i + 2])), byte(number(groups[i + 3]))); i += 4 }
                    else { i = groups.count }
                }
                if let ink { if code == 38 { style.ink = ink } else if code == 48 { style.paper = ink } }
            default: break
            }
        }
    }

    // MARK: Metin

    /// Seçilen bölüm; sığmadığı için alta geçen satırlar birleştirilir, satır sonu boşlukları atılır. `end` dahil değildir.
    func text(from start: Point, to end: Point) -> String {
        var out = ""
        for y in max(0, start.line)...max(0, min(end.line, lineCount - 1)) where y < lineCount {
            let l = line(y), a = y == start.line ? start.column : 0, b = y == end.line ? min(end.column, l.cells.count) : l.cells.count
            var s = a < b ? String(l.cells[a..<b].filter { $0.width > 0 }.map(\.text)) : ""
            let isOpen = l.wraps && b == l.cells.count
            if !isOpen { while s.last == " " { s.removeLast() } }
            out += s
            if y < end.line, !isOpen { out += "\n" }
        }
        return out
    }

    /// Ekranda görünen yazı.
    var visibleText: String { text(from: Point(line: history.count, column: 0), to: Point(line: lineCount - 1, column: columns)) }
}
