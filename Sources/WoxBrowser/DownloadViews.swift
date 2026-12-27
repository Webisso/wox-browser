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
                .symbolEffect(.bounce.down, value: store.items.first?.id)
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
            HStack(spacing: isRoomy ? 18 : 10) {
                Image(nsImage: item.icon).resizable().frame(width: isRoomy ? 40 : 28, height: isRoomy ? 40 : 28)
                VStack(alignment: .leading, spacing: isRoomy ? 5 : 3) {
                    Text(item.record.name).font(.system(size: isRoomy ? 15 : 13)).lineLimit(1).truncationMode(.middle)
                    if item.isRunning { ProgressView(value: item.record.size > 0 ? item.fraction : nil).controlSize(.small) }
                    Text(item.status).font(.system(size: isRoomy ? 13 : 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .frame(maxHeight: .infinity)
            .overlay {
                if item.record.state == .finished, item.fileExists, let file = item.record.file {
                    FileDragArea(file: file, icon: item.icon) { browser.open(download: item) }
                }
            }
            if item.isRunning {
                IconButton("xmark", "İptal") { browser.downloads.cancel(item) }
            } else if item.fileExists, let file = item.record.file {
                IconButton("magnifyingglass", "Finder'da Göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            } else if item.record.source != nil {
                IconButton("arrow.clockwise", "Yeniden İndir") {
                    browser.retry(item)
                }
            }
        }
        .frame(height: isRoomy ? 56 : 48)
        .contentShape(.rect)
        .onTapGesture { browser.open(download: item) }
        .contextMenu {
            if item.fileExists, let file = item.record.file {
                Button("Aç") { browser.open(download: item) }
                Button("Varsayılan Uygulamada Aç") { NSWorkspace.shared.open(file) }
            }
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
}

/// Sayfanın sağ üstünde kayarak beliren indirme bildirimleri.
struct DownloadNotices: View {
    let browser: Browser

    var body: some View {
        // Kaydedilecek yer sorulurken henüz gösterilecek bir şey yoktur.
        let list = browser.notices.filter { $0.record.file != nil || !$0.isRunning }
        VStack(spacing: 8) {
            ForEach(list) { item in
                DownloadNotice(item: item, browser: browser)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(list.isEmpty ? 0 : 14)
        .animation(.spring(duration: 0.4, bounce: 0.25), value: list.map(\.id))
    }
}

private struct DownloadNotice: View {
    let item: DownloadItem
    let browser: Browser
    @State private var hovering = false
    @State private var dragging = false

    private var title: String {
        switch item.record.state {
        case .running: "İndiriliyor"
        case .finished: "İndirildi"
        case .failed: "İndirilemedi"
        case .cancelled: "İptal edildi"
        }
    }

    private func open() {
        browser.open(download: item)
        browser.hideNotice(item)
    }

    var body: some View {
        let state = item.record.state
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: item.icon).resizable().frame(width: 34, height: 34)
                    .overlay(alignment: .bottomTrailing) {
                        if state != .running {
                            Image(systemName: state == .finished ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(.system(size: 15)).foregroundStyle(.white, state == .finished ? .green : .red)
                                .offset(x: 4, y: 3).transition(.scale.combined(with: .opacity))
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.record.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if item.isRunning { ProgressView(value: item.record.size > 0 ? item.fraction : nil).controlSize(.small) }
                    Text("\(title) · \(item.status)").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            .overlay {
                if state == .finished, let file = item.record.file {
                    FileDragArea(file: file, icon: item.icon, onClick: open) { dragging = $0 }
                }
            }
            if state == .finished, let file = item.record.file {
                IconButton("magnifyingglass", "Finder'da Göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            IconButton("xmark", "Bildirimi kapat") { browser.hideNotice(item) }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 10)
        .frame(width: 330)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
        .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
        .contentShape(.rect)
        .onTapGesture {
            if state == .finished { open() }
        }
        .onHover { hovering = $0 }
        .animation(.snappy, value: state)
        .help(state == .finished ? "Açmak için tıkla, yüklemek için sayfaya sürükle" : "")
        // Fare üstündeyken ve sürüklenirken kapanmaz; durum değişince süre baştan başlar.
        .task(id: "\(state)\(hovering)\(dragging)") {
            guard !hovering, !dragging, (try? await Task.sleep(for: .seconds(5))) != nil else { return }
            browser.hideNotice(item)
        }
    }
}
