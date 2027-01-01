import AppKit
import SwiftUI

/// Sağ tık menüsü kurmak için kısa yol.
final class SQLMenu {
    let menu = NSMenu()

    init() { menu.autoenablesItems = false }

    @discardableResult
    func add(_ title: String, _ symbol: String, enabled: Bool = true, run: @escaping () -> Void) -> SQLMenu {
        let action = Action(run)
        let item = NSMenuItem(title: title, action: #selector(Action.fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action      // `target` nesneyi yaşatmaz
        item.show(symbol)
        item.isEnabled = enabled
        menu.addItem(item)
        return self
    }

    @discardableResult
    func line() -> SQLMenu {
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        return self
    }

    @discardableResult
    func sub(_ title: String, _ symbol: String, _ build: (SQLMenu) -> Void) -> SQLMenu {
        let child = SQLMenu()
        build(child)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.show(symbol)
        item.submenu = child.menu
        menu.addItem(item)
        return self
    }

    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }
}

/// Veri tablosu: sütun genişletme, çoklu seçim, başlıktan sıralama, çift tıkla düzenleme.
/// Binlerce satırda akıcı kalsın diye AppKit tablosu kullanılır.
struct SQLGrid: NSViewRepresentable {
    let data: SQLGridData
    /// Değişince tablo yenilenir; gövdede okunduğu için SwiftUI izler.
    let revision: Int, layout: Int
    /// Sunucuda sıralanan sütun (tablo sekmesi).
    var sort: (column: String, ascending: Bool)?
    /// Başlığa tıklandı; verilmezse eldeki satırlar yerelde sıralanır.
    var onSort: ((String) -> Void)?
    /// Kullanıcının hücreye yazdığı metin (satır, sütun).
    var onType: ((String, Int, Int) -> Void)?
    /// Uzun, çok satırlı ya da ikili hücre ayrı pencerede açılır.
    var onOpen: ((Int, Int) -> Void)?
    /// Sağ tık: seçili satırlar ve tıklanan sütun.
    var menu: ((IndexSet, Int?) -> NSMenu?)?
    /// ⌘S: tablo ya da yazılan hücre odaktayken değişiklikleri uygular.
    var onSave: (() -> Void)?
    var fontSize: CGFloat = 12

    init(_ data: SQLGridData, sort: (column: String, ascending: Bool)? = nil, onSort: ((String) -> Void)? = nil, onType: ((String, Int, Int) -> Void)? = nil,
         onOpen: ((Int, Int) -> Void)? = nil, menu: ((IndexSet, Int?) -> NSMenu?)? = nil, onSave: (() -> Void)? = nil, fontSize: CGFloat = 12) {
        self.data = data
        self.onSave = onSave
        self.fontSize = fontSize
        revision = data.revision
        layout = data.layout
        self.sort = sort
        self.onSort = onSort
        self.onType = onType
        self.onOpen = onOpen
        self.menu = menu
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = Table()
        table.coordinator = context.coordinator
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.style = .plain
        table.rowHeight = fontSize + 10
        table.intercellSpacing = NSSize(width: 1, height: 1)
        table.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.allowsColumnSelection = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked)
        table.setAccessibilityLabel("Veri tablosu")
        context.coordinator.table = table
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.sync()
    }

    /// Görünüm kalkarken (başka bölüme ya da sekmeye geçiş) yazılmakta olan hücre işlenir.
    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) { coordinator.finishEditing() }

    final class Cell: NSTableCellView {
        let field = NSTextField(labelWithString: "")

        init(id: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            identifier = id
            wantsLayer = true
            field.lineBreakMode = .byTruncatingTail
            field.cell?.truncatesLastVisibleLine = true
            field.cell?.usesSingleLineMode = true
            field.focusRingType = .none
            addSubview(field)
            textField = field
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            let h = min(bounds.height, field.intrinsicContentSize.height)
            field.frame = NSRect(x: 2, y: ((bounds.height - h) / 2).rounded(), width: max(0, bounds.width - 4), height: h)
        }
    }

    final class Table: NSTableView {
        weak var coordinator: Coordinator?

        override func mouseDown(with event: NSEvent) {
            let p = convert(event.locationInWindow, from: nil)
            coordinator?.focus(row: row(at: p), column: column(at: p) - 1)
            super.mouseDown(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let p = convert(event.locationInWindow, from: nil), r = row(at: p), c = column(at: p) - 1
            if r >= 0, !selectedRowIndexes.contains(r) { selectRowIndexes([r], byExtendingSelection: false) }
            coordinator?.focus(row: r, column: c)
            return coordinator?.parent.menu?(selectedRowIndexes, c >= 0 ? c : nil)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            // Hücreye yazılırken odak alan düzenleyicisindedir; o da tablonun içindedir.
            guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "s",
                  let coordinator, let onSave = coordinator.parent.onSave, let focus = window?.firstResponder as? NSView, focus === self || focus.isDescendant(of: self)
            else { return super.performKeyEquivalent(with: event) }
            coordinator.finishEditing()
            onSave()
            return true
        }

        override func keyDown(with event: NSEvent) {
            guard let coordinator, !event.modifierFlags.contains(.command) else { return super.keyDown(with: event) }
            switch event.keyCode {
            case 36, 76: coordinator.editFocused()
            case 51, 117: coordinator.deleteSelection()
            default: super.keyDown(with: event)
            }
        }

        @objc func copy(_ sender: Any?) { coordinator?.copySelection() }

        override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            item.action == #selector(copy(_:)) ? !selectedRowIndexes.isEmpty : super.validateUserInterfaceItem(item)
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        var parent: SQLGrid
        weak var table: Table?
        private var revision = -1, layout = -1, loads = -1
        private var size: CGFloat = 0
        private weak var shown: SQLGridData?
        private var editing: (row: Int, column: Int, field: NSTextField)?
        private var focused: (row: Int, column: Int)?
        private var isSyncing = false

        init(_ parent: SQLGrid) { self.parent = parent }

        private var data: SQLGridData { parent.data }
        private static let numberColumn = NSUserInterfaceItemIdentifier("#")

        func sync() {
            guard let table else { return }
            isSyncing = true
            defer { isSyncing = false }
            if shown !== data {
                // Aynı görünüme başka bir sonuç verildi (sonuç sekmeleri); sayaçları aynı olsa da baştan kurulur.
                finishEditing()
                shown?.finishEditing = {}
                shown = data
                data.finishEditing = { [weak self] in self?.finishEditing() }
                layout = -1
                revision = -1
                loads = -1
            }
            if size != parent.fontSize {
                // Sayfa yakınlaştırması: satır yüksekliği ve yazı boyu birlikte değişir.
                size = parent.fontSize
                table.rowHeight = size + 10
                revision = -1
            }
            if layout != data.layout {
                layout = data.layout
                rebuildColumns(table)
                revision = -1
            }
            if revision != data.revision, let row = editing?.row, loads == data.loads, table.numberOfRows == data.rows.count, data.rows.indices.contains(row) {
                // Tab ile yandaki hücreye geçilirken önceki hücrenin değişikliği buraya sonradan ulaşır; açık düzenleme kapanmaz.
                revision = data.revision
                let visible = table.rows(in: table.visibleRect)
                refill(rows: visible.location..<visible.location + visible.length)
            }
            if revision != data.revision {
                revision = data.revision
                endEditing(commit: false)
                table.reloadData()
                if loads != data.loads {
                    loads = data.loads
                    focused = nil
                    // Başlık içeriğin üstünde durur; en üst, başlığın yüksekliği kadar eksidedir. Yatay yer korunur.
                    if let scroll = table.enclosingScrollView {
                        let clip = scroll.contentView
                        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: -clip.contentInsets.top))
                        scroll.reflectScrolledClipView(clip)
                    }
                }
            }
            let wanted = data.selection.filteredIndexSet { $0 < data.rows.count }
            if table.selectedRowIndexes != wanted {
                table.selectRowIndexes(wanted, byExtendingSelection: false)
                if let last = wanted.last { table.scrollRowToVisible(last) }
            }
            for column in table.tableColumns {
                guard let i = index(of: column) else { continue }
                let ascending: Bool? = if let s = parent.sort { s.column == data.columns[i].name ? s.ascending : nil }
                                       else if let s = data.localSort { s.column == i ? s.ascending : nil } else { nil }
                table.setIndicatorImage(ascending.map { NSImage(named: $0 ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") } ?? nil, in: column)
            }
        }

        private func index(of column: NSTableColumn?) -> Int? {
            guard let id = column?.identifier.rawValue, id.hasPrefix("c"), let i = Int(id.dropFirst()), data.columns.indices.contains(i) else { return nil }
            return i
        }

        private func rebuildColumns(_ table: NSTableView) {
            for c in table.tableColumns { table.removeTableColumn(c) }
            let font = NSFont.systemFont(ofSize: parent.fontSize)
            func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
            let number = NSTableColumn(identifier: Self.numberColumn)
            number.title = ""
            number.width = 52
            number.minWidth = 36
            number.maxWidth = 90
            table.addTableColumn(number)
            for (i, c) in data.columns.enumerated() {
                let column = NSTableColumn(identifier: .init("c\(i)"))
                column.title = c.name
                column.headerToolTip = c.isPrimaryKey ? "\(c.name) · \(c.typeName) · birincil anahtar" : "\(c.name) · \(c.typeName)"
                column.headerCell.alignment = c.isNumeric ? .right : .left
                let widest = data.rows.prefix(40).map { width(String(SQLGridData.display($0.cells[i]).prefix(60))) }.max() ?? 0
                column.width = min(max(max(widest, width(c.name) + 18) + 18, 64), 360)
                column.minWidth = 40
                column.maxWidth = 4000
                table.addTableColumn(column)
            }
        }

        // MARK: İçerik

        func numberOfRows(in tableView: NSTableView) -> Int { data.rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row r: Int) -> NSView? {
            guard let tableColumn, data.rows.indices.contains(r) else { return nil }
            let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: nil) as? Cell ?? Cell(id: tableColumn.identifier)
            fill(cell, column: tableColumn, row: r)
            return cell
        }

        /// Görünür hücreleri yerinde yeniler. Tablonun kendi yenilemesi, içinde yazılan satırı yenilerken odağı alıp düzenlemeyi
        /// kapatır; yazılan hücre burada atlanır.
        private func refill(rows: Range<Int>, columns: Range<Int>? = nil) {
            guard let table else { return }
            for r in rows where data.rows.indices.contains(r) {
                for (i, column) in table.tableColumns.enumerated() where columns?.contains(i) ?? true {
                    if let e = editing, e.row == r, e.column + 1 == i { continue }
                    if let cell = table.view(atColumn: i, row: r, makeIfNecessary: false) as? Cell { fill(cell, column: column, row: r) }
                }
            }
        }

        private func fill(_ cell: Cell, column tableColumn: NSTableColumn, row r: Int) {
            let field = cell.field, row = data.rows[r], size = parent.fontSize
            field.delegate = self
            field.isEditable = false
            field.drawsBackground = false
            field.placeholderAttributedString = nil
            cell.layer?.borderWidth = 0
            let tint: NSColor? = row.isDeleted ? .systemRed.withAlphaComponent(0.2) : row.isNew ? .systemGreen.withAlphaComponent(0.18) : nil
            guard let c = index(of: tableColumn) else {
                // Satır numarası
                field.font = .monospacedDigitSystemFont(ofSize: size - 1, weight: .regular)
                field.textColor = .tertiaryLabelColor
                field.alignment = .right
                field.stringValue = row.isNew ? "yeni" : row.isDeleted ? "sil" : "\(data.offset + r + 1)"
                cell.layer?.backgroundColor = tint?.cgColor
                return
            }
            let value = row.cells[c], column = data.columns[c]
            field.font = .systemFont(ofSize: size)
            field.alignment = column.isNumeric ? .right : .left
            let text = SQLGridData.display(value)
            // Biçimli metin alanın hizasını kullanmaz; hiza metne de yazılır.
            let style = NSMutableParagraphStyle()
            style.alignment = field.alignment
            style.lineBreakMode = .byTruncatingTail
            if row.isDeleted {
                field.attributedStringValue = NSAttributedString(string: value.isNull ? "NULL" : text, attributes: [
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: size), .paragraphStyle: style])
            } else {
                field.stringValue = text
                if case .bytes = value { field.textColor = .secondaryLabelColor } else { field.textColor = .labelColor }
                if value.isNull {
                    let label = row.isNew && !row.touched.contains(c) ? "varsayılan" : "NULL"
                    field.placeholderAttributedString = NSAttributedString(string: label, attributes: [
                        .foregroundColor: NSColor.tertiaryLabelColor, .font: NSFontManager.shared.convert(.systemFont(ofSize: size - 1), toHaveTrait: .italicFontMask), .paragraphStyle: style])
                }
            }
            cell.layer?.backgroundColor = (!row.isDeleted && !row.isNew && row.touched.contains(c) ? NSColor.systemYellow.withAlphaComponent(0.32) : tint)?.cgColor
            if let f = focused, f.row == r, f.column == c {
                cell.layer?.borderWidth = 1.5
                cell.layer?.borderColor = NSColor.controlAccentColor.cgColor
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncing, let table else { return }
            if data.selection != table.selectedRowIndexes { data.selection = table.selectedRowIndexes }
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard let i = index(of: tableColumn) else { return }
            if let onSort = parent.onSort { onSort(data.columns[i].name) } else { data.sortLocally(i) }
        }

        // MARK: Odak ve düzenleme

        func focus(row: Int, column: Int) {
            guard let table else { return }
            let old = focused
            focused = row >= 0 && column >= 0 && data.columns.indices.contains(column) ? (row, column) : nil
            for f in [old, focused].compactMap(\.self) where f.row < table.numberOfRows { refill(rows: f.row..<f.row + 1, columns: f.column + 1..<f.column + 2) }
        }

        @objc func doubleClicked() {
            guard let table, table.clickedRow >= 0, table.clickedColumn >= 1 else { return }
            edit(row: table.clickedRow, column: table.clickedColumn - 1)
        }

        func editFocused() {
            guard let table else { return }
            let row = focused?.row ?? table.selectedRow
            if row >= 0 { edit(row: row, column: focused?.column ?? 0) }
        }

        func deleteSelection() {
            guard let table, data.isEditable, parent.onType != nil, !table.selectedRowIndexes.isEmpty else { return NSSound.beep() }
            data.delete(table.selectedRowIndexes)
        }

        func copySelection() {
            guard let table, !table.selectedRowIndexes.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(data.tsv(table.selectedRowIndexes), forType: .string)
        }

        /// Hücreyi yerinde düzenlemeye açar; uzun ya da ikili değerler ayrı pencereye gider.
        func edit(row r: Int, column c: Int) {
            guard let table, data.rows.indices.contains(r), data.columns.indices.contains(c) else { return }
            endEditing(commit: true)
            guard editsInline(row: r, column: c) else {
                parent.onOpen?(r, c)
                return
            }
            let value = data.rows[r].cells[c]
            focus(row: r, column: c)
            table.scrollRowToVisible(r)
            table.scrollColumnToVisible(c + 1)
            guard let cell = table.view(atColumn: c + 1, row: r, makeIfNecessary: true) as? Cell else { return }
            let field = cell.field
            field.placeholderAttributedString = nil
            field.stringValue = value.string ?? ""
            field.textColor = .labelColor
            field.isEditable = true
            field.drawsBackground = true
            field.backgroundColor = .textBackgroundColor
            editing = (r, c, field)
            table.window?.makeFirstResponder(field)
        }

        /// Yerinde yazılabilen hücre: düzenlenebilir tabloda, silinmeyecek satırda, kısa ve tek satırlık değer.
        private func editsInline(row r: Int, column c: Int) -> Bool {
            guard data.isEditable, parent.onType != nil, !data.rows[r].isDeleted, data.columns[c].type != SQLColumn.geometry else { return false }
            switch data.rows[r].cells[c] {
            case .bytes: return false
            case .text(let s): return s.utf8.count <= 300 && !s.contains(where: \.isNewline)
            case .null: return true
            }
        }

        /// Yazılmakta olan hücreyi işler ve odağı tabloya verir.
        func finishEditing() {
            guard editing != nil else { return }
            endEditing(commit: true)
            if let table, table.window?.firstResponder !== table { table.window?.makeFirstResponder(table) }
        }

        private func endEditing(commit: Bool) {
            guard let e = editing else { return }
            editing = nil
            let text = e.field.stringValue
            e.field.isEditable = false
            e.field.drawsBackground = false
            if e.field.currentEditor() != nil { e.field.abortEditing() }
            guard data.rows.indices.contains(e.row), data.columns.indices.contains(e.column) else { return }
            let old = data.rows[e.row].cells[e.column]
            if commit, text != (old.string ?? "") { parent.onType?(text, e.row, e.column) }
            else { table?.reloadData(forRowIndexes: [e.row], columnIndexes: [e.column + 1]) }
        }

        func controlTextDidEndEditing(_ note: Notification) {
            guard let e = editing, note.object as? NSTextField === e.field else { return }
            endEditing(commit: true)
            DispatchQueue.main.async { if let t = self.table, t.window?.firstResponder !== t, self.editing == nil { t.window?.makeFirstResponder(t) } }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let e = editing else { return false }
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)):
                endEditing(commit: false)
                table?.window?.makeFirstResponder(table)
                return true
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                // Yazılan değer işlenir, aynı satırda yerinde yazılabilen bir sonraki (⇧ ile önceki) hücre açılır.
                // Düzenlemeyi bitirip sonradan açmak yerine doğrudan geçilir; yoksa tablo odağı geri alıp yeni düzenlemeyi kapatabiliyor.
                let step = selector == #selector(NSResponder.insertTab(_:)) ? 1 : -1
                var c = e.column + step
                while data.columns.indices.contains(c), !editsInline(row: e.row, column: c) { c += step }
                guard data.columns.indices.contains(c) else { return false }
                edit(row: e.row, column: c)
                return true
            default: return false
            }
        }
    }
}

/// Bir hücrenin tamamı: uzun metin, JSON ya da ikili veri. Düzenlenebilirse değişiklik tabloya yazılır.
struct SQLCellSheet: View {
    let column: SQLColumn
    let value: SQLValue
    /// nil: yalnızca göster.
    let save: ((SQLValue) -> Void)?
    @State private var text: String
    @State private var bytes: Data?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(column: SQLColumn, value: SQLValue, save: ((SQLValue) -> Void)?) {
        self.column = column
        self.value = value
        self.save = save
        _text = State(initialValue: value.string ?? "")
        _bytes = State(initialValue: { if case .bytes(let d) = value { d } else { nil } }())
    }

    private var isBinary: Bool { bytes != nil || column.isBinary }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(column.name).font(.headline)
                Text(column.typeName).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if value.isNull { Text("NULL").font(.callout.italic()).foregroundStyle(.tertiary) }
            }
            if isBinary {
                let data = bytes ?? Data()
                VStack(alignment: .leading, spacing: 8) {
                    Text("İkili veri · \(Int64(data.count).formatted(.byteCount(style: .file).locale(Locale(identifier: "tr_TR"))))").foregroundStyle(.secondary)
                    if let image = NSImage(data: data), image.isValid, data.count > 8 {
                        Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 220).clipShape(.rect(cornerRadius: 8))
                    }
                    ScrollView {
                        Text(Self.dump(data)).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                    HStack {
                        Button("Dosyaya Kaydet…") { export(data) }.disabled(data.isEmpty)
                        if save != nil { Button("Dosyadan Yükle…", action: load) }
                    }
                }
            } else {
                TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).scrollContentBackground(.hidden).padding(6)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                    .autocorrectionDisabled()
                if column.type == SQLColumn.json || text.first == "{" || text.first == "[" { Button("JSON'u Düzenle (girintile)", action: pretty).buttonStyle(.link) }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            HStack {
                Button("Kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bytes.map { "0x" + SQLValue.hex($0) } ?? text, forType: .string)
                }
                Spacer()
                if let save {
                    if column.flags & 1 == 0 { Button("NULL Yap") { save(.null); dismiss() } }
                    Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Tamam") { save(bytes.map(SQLValue.bytes) ?? .text(text)); dismiss() }.keyboardShortcut(.defaultAction)
                } else { Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
        }
        .padding(20)
        .frame(width: 620, height: 480)
    }

    /// İlk baytların onaltılık dökümü.
    static func dump(_ data: Data, limit: Int = 4096) -> String {
        var lines: [String] = []
        let bytes = Array(data.prefix(limit))
        for start in stride(from: 0, to: bytes.count, by: 16) {
            let part = bytes[start..<min(start + 16, bytes.count)]
            let hex = part.map { String(format: "%02X", $0) }.joined(separator: " ")
            let text = String(part.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "." })
            lines.append(String(format: "%06X  ", start) + hex.padding(toLength: 48, withPad: " ", startingAt: 0) + " " + text)
        }
        if data.count > limit { lines.append("… (\(data.count - limit) bayt daha)") }
        return lines.joined(separator: "\n")
    }

    private func pretty() {
        guard let any = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed),
              let out = try? JSONSerialization.data(withJSONObject: any, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys, .fragmentsAllowed]) else {
            problem = "Bu metin geçerli bir JSON değil."
            return
        }
        problem = nil
        text = String(decoding: out, as: UTF8.self)
    }

    private func export(_ data: Data) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = column.name
        if panel.runModal() == .OK, let url = panel.url { do { try data.write(to: url) } catch { problem = error.localizedDescription } }
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 32 << 20 else { problem = "Dosya 32 MB'tan büyük; bu pencereden yüklenemez."; return }
            bytes = try Data(contentsOf: url)
            problem = nil
        } catch { problem = error.localizedDescription }
    }
}
