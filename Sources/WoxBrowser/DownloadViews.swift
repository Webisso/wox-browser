import AppKit
import SwiftUI

/// Araç çubuğundaki indirme düğmesi; sürerken ilerleme halkası gösterir.
struct DownloadsButton: View {
    @Environment(Browser.self) private var browser
    @State private var isOpen = false

    var body: some View {
        let store = browser.downloads
        if !store.items.isEmpty {
            let running = store.running
            IconButton("arrow.down", "İndirilenler") { isOpen.toggle() }
                .overlay {
                    if !running.isEmpty {
                        let fraction = running.reduce(0) { $0 + $1.fraction } / Double(running.count)
                        Circle().stroke(.quaternary, lineWidth: 2).padding(2)
                        Circle().trim(from: 0, to: max(0.04, fraction)).stroke(.tint, lineWidth: 2)
                            .rotationEffect(.degrees(-90)).padding(2)
                    }
                }
                .allowsHitTesting(true)
                .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                    VStack(spacing: 0) {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(store.items.prefix(8)) { DownloadRow(item: $0, browser: browser).padding(.horizontal, 12) }
                            }
                            .padding(.vertical, 6)
                        }
                        .frame(height: min(340, CGFloat(min(store.items.count, 8)) * 48 + 12))
                        Divider()
                        Button("Tümünü Göster") { isOpen = false; browser.show(.downloads) }
                            .buttonStyle(.plain).foregroundStyle(.tint).padding(10)
                    }
                    .frame(width: 360)
                }
                .onChange(of: store.items.first?.id) { isOpen = true }
        }
    }
}

struct DownloadRow: View {
    let item: DownloadItem
    let browser: Browser
    /// Tam sayfada daha büyük ve aralıklı.
    var isRoomy = false

    var body: some View {
        HStack(spacing: isRoomy ? 18 : 10) {
            Image(nsImage: item.icon).resizable().frame(width: isRoomy ? 40 : 28, height: isRoomy ? 40 : 28)
            VStack(alignment: .leading, spacing: isRoomy ? 5 : 3) {
                Text(item.record.name).font(.system(size: isRoomy ? 15 : 13)).lineLimit(1).truncationMode(.middle)
                if item.isRunning { ProgressView(value: item.record.size > 0 ? item.fraction : nil).controlSize(.small) }
                Text(item.status).font(.system(size: isRoomy ? 13 : 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if item.isRunning {
                IconButton("xmark", "İptal") { browser.downloads.cancel(item) }
            } else if item.fileExists, let file = item.record.file {
                IconButton("magnifyingglass", "Finder'da Göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            } else if item.record.source != nil {
                IconButton("arrow.clockwise", "Yeniden İndir") {
                    browser.downloads.retry(item, using: browser.active.webView ?? browser.helperWebView)
                }
            }
        }
        .frame(height: isRoomy ? 56 : 48)
        .contentShape(.rect)
        .onTapGesture(count: 2) { open() }
        .contextMenu {
            if item.fileExists { Button("Aç", action: open) }
            if let source = item.record.source {
                Button("Adresi Kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source.absoluteString, forType: .string)
                }
            }
            Button("Listeden Kaldır") { browser.downloads.remove(item) }
        }
        .help(item.record.file?.path ?? "")
    }

    private func open() {
        if item.record.state == .finished, item.fileExists, let file = item.record.file { NSWorkspace.shared.open(file) }
    }
}
