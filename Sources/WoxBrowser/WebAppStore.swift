import AppKit
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Siteleri kendi simgesi, Dock yeri ve penceresi olan uygulamalara çevirir. Yüklü olanların listesi ayrıca tutulmaz,
/// klasördeki uygulamalardan okunur; Finder'dan silinen uygulama listeden de gider.
@Observable
final class WebAppStore {
    struct Installed: Identifiable, Equatable {
        let info: WebAppInfo
        let url: URL
        let version: String
        var id: String { info.id }
    }

    enum Problem: LocalizedError {
        case failed(String)
        var errorDescription: String? { if case .failed(let why) = self { "Uygulama oluşturulamadı: \(why)" } else { nil } }
    }

    private(set) var apps: [Installed] = []
    @ObservationIgnored let folder: URL
    @ObservationIgnored private let dataFolder: URL
    @ObservationIgnored private let template: Bundle
    @ObservationIgnored private var isAsking = false
    // Testlerde değiştirilir.
    @ObservationIgnored var ask: (WebAppManifest, CGImage, NSWindow?) async -> String? = WebAppStore.askName
    @ObservationIgnored var start: (URL) async throws -> Void = { _ = try await NSWorkspace.shared.openApplication(at: $0, configuration: NSWorkspace.OpenConfiguration()) }

    /// - root: tarayıcının veri klasörü. Deneme klasörüyle açılan kopyalar gerçek Uygulamalar klasörüne dokunmaz.
    init(root: URL, template: Bundle = .main) {
        let isReal = root.standardizedFileURL == URL.applicationSupportDirectory.appending(path: "WoxBrowser").standardizedFileURL
        folder = isReal ? .homeDirectory.appending(path: "Applications") : root.appending(path: "Applications")
        dataFolder = root.appending(path: "uygulamalar")
        self.template = template
        reload()
    }

    private var browserID: String { template.bundleIdentifier ?? "local.woxbrowser" }
    private var version: String { template.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let found = files.filter { $0.pathExtension == "app" }.compactMap { url -> Installed? in
            guard let plist = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")),
                  let info = plist[WebAppInfo.plistKey].flatMap({ WebAppInfo.read($0) }), info.browserID == browserID else { return nil }
            return Installed(info: info, url: url, version: plist["CFBundleVersion"] as? String ?? "")
        }.sorted { $0.info.name.localizedStandardCompare($1.info.name) == .orderedAscending }
        if found != apps { apps = found }
    }

    /// Bu sayfayı kapsayan yüklü uygulama.
    func app(for url: URL?) -> Installed? { url.flatMap { url in apps.first { $0.info.contains(url) } } }

    func open(_ app: Installed) async throws { try await start(app.url) }

    // MARK: Yükleme

    /// Adı sorar, uygulamayı oluşturur ve açar. `true`: yüklendi.
    @discardableResult
    func install(from browser: Browser) async -> Bool {
        guard !isAsking, let webView = browser.active.webView else { return false }
        isAsking = true
        defer { isAsking = false }
        guard let manifest = await WebAppManifest.load(from: webView) else { return false }
        let picture = await WebAppManifest.icon(manifest.icons, in: webView) ?? browser.favicons.image(for: manifest.start)
        let icon = WebAppIcon.draw(picture, name: manifest.name, colorHex: manifest.colorHex)
        guard let name = await ask(manifest, icon, webView.window) else { return false }
        do {
            let cookies = browser.isTemporary ? [] : await Self.cookies(for: manifest.start, in: browser.configuration.websiteDataStore)
            let app = try await create(manifest, name: name, icon: icon, cookies: cookies)
            try await open(app)
            return true
        } catch {
            browser.message = error.localizedDescription
            return false
        }
    }

    private static func askName(_ m: WebAppManifest, _ icon: CGImage, _ window: NSWindow?) async -> String? {
        let a = NSAlert()
        a.icon = NSImage(cgImage: icon, size: NSSize(width: 128, height: 128))
        a.messageText = "Uygulama olarak yüklensin mi?"
        a.informativeText = "\(m.start.host(percentEncoded: false) ?? "") kendi penceresinde, kendi Dock simgesiyle açılır. Uygulamalar klasörüne eklenir."
        a.addButton(withTitle: "Yükle")
        a.addButton(withTitle: "Vazgeç")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.stringValue = m.name
        field.setAccessibilityLabel("Uygulamanın adı")
        a.accessoryView = field
        a.window.initialFirstResponder = field
        let answer = if let window { await a.beginSheetModal(for: window) } else { a.runModal() }
        guard answer == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? m.name : name
    }

    /// Sitenin kendi alan adındaki çerezler: uygulama çoğu sitede giriş yapılmış açılır.
    static func cookies(for url: URL, in store: WKWebsiteDataStore) async -> [HTTPCookie] {
        guard let host = url.host()?.lowercased() else { return [] }
        let site = DomainLookup.registered(host)
        return await store.httpCookieStore.allCookies().filter {
            let d = $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return d == site || d.hasSuffix("." + site)
        }
    }

    func create(_ m: WebAppManifest, name: String, icon: CGImage, cookies: [HTTPCookie] = []) async throws -> Installed {
        let id = UUID().uuidString.lowercased().replacing("-", with: "").prefix(12)
        let data = dataFolder.appending(path: String(id))
        let info = WebAppInfo(id: String(id), name: name, start: m.start, scope: m.scope, colorHex: m.colorHex, folder: data.path, browserID: browserID)
        let fm = FileManager.default
        try fm.createDirectory(at: data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !cookies.isEmpty {
            // Uygulama ilk açılışta okuyup siler.
            let file = data.appending(path: "cerezler")
            fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
            try CookieBackup.write(cookies).write(to: file)
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = freeURL(for: name)
            try await build(info, icon: try WebAppIcon.icns(icon), at: url)
            reload()
            guard let app = apps.first(where: { $0.id == info.id }) else { throw Problem.failed("dosya bulunamadı") }
            return app
        } catch {
            try? fm.removeItem(at: data)
            throw error
        }
    }

    private func freeURL(for name: String) -> URL {
        let safe = String(name.map { "/:\\\0\n\r".contains($0) ? "-" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let base = safe.isEmpty ? "Uygulama" : safe
        return (1...).lazy.map { self.folder.appending(path: $0 == 1 ? "\(base).app" : "\(base) \($0).app") }.first { !FileManager.default.fileExists(atPath: $0.path) }!
    }

    private func build(_ info: WebAppInfo, icon: Data, at url: URL) async throws {
        guard let program = template.executableURL else { throw Problem.failed("program bulunamadı") }
        var plist: [String: Any] = [
            "CFBundleIdentifier": info.bundleID, "CFBundleName": info.name, "CFBundleDisplayName": info.name, "CFBundleExecutable": "WoxWebApp",
            "CFBundleIconFile": "AppIcon", "CFBundlePackageType": "APPL", "CFBundleDevelopmentRegion": "tr", "CFBundleLocalizations": ["tr"],
            "NSHighResolutionCapable": true, "NSAppTransportSecurity": ["NSAllowsArbitraryLoadsInWebContent": true],
            WebAppInfo.plistKey: try JSONEncoder().encode(info),
        ]
        for key in ["CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion", "NSCameraUsageDescription", "NSMicrophoneUsageDescription",
                    "NSLocationUsageDescription", "NSLocationWhenInUseUsageDescription"] {
            plist[key] = template.object(forInfoDictionaryKey: key)
        }
        try await Self.write(program: program, plist: try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0), icon: icon, to: url)
    }

    /// Kenarda hazırlar, imzalar, sonra tek adımda yerine koyar.
    @concurrent private nonisolated static func write(program: URL, plist: Data, icon: Data, to url: URL) async throws {
        let fm = FileManager.default
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fm.removeItem(at: work) }
        let new = work.appending(path: url.lastPathComponent), contents = new.appending(path: "Contents")
        for d in ["MacOS", "Resources"] { try fm.createDirectory(at: contents.appending(path: d), withIntermediateDirectories: true) }
        try plist.write(to: contents.appending(path: "Info.plist"))
        try icon.write(to: contents.appending(path: "Resources/AppIcon.icns"))
        let copy = contents.appending(path: "MacOS/WoxWebApp")
        // Yalnızca içerik: indirilen programın karantina işareti kopyaya geçmesin.
        try Data(contentsOf: program, options: .mappedIfSafe).write(to: copy)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path)
        // Info.plist değiştiği için eski imza geçmez; macOS imzasız programı çalıştırmaz.
        let sign = Process(), output = Pipe()
        sign.executableURL = URL(filePath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", new.path]
        sign.standardError = output
        try sign.run()
        let log = output.fileHandleForReading.readDataToEndOfFile()
        sign.waitUntilExit()
        guard sign.terminationStatus == 0 else { throw Problem.failed(String(decoding: log, as: UTF8.self)) }
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: new) } else { try fm.moveItem(at: new, to: url) }
    }

    // MARK: Bakım

    private func isRunning(_ app: Installed) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: app.info.bundleID).isEmpty }

    /// Tarayıcı güncellenince uygulamaların içindeki kopya da yenilenir. Açık olanlar sonraki açılışa kalır.
    func updateOutdated() async {
        for app in apps where app.version != version && !isRunning(app) {
            guard let icon = try? Data(contentsOf: app.url.appending(path: "Contents/Resources/AppIcon.icns")) else { continue }
            do { try await build(app.info, icon: icon, at: app.url) } catch { NSLog("\(app.info.name) güncellenemedi: \(error)") }
        }
        reload()
    }

    /// Uygulamayı ve verilerini Çöp Sepeti'ne taşır.
    func remove(_ app: Installed) async throws {
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.info.bundleID) { running.terminate() }
        for _ in 0..<30 where isRunning(app) { try? await Task.sleep(for: .milliseconds(100)) }
        guard !isRunning(app) else { throw Problem.failed("“\(app.info.name)” hâlâ açık. Kapatıp yeniden dene.") }
        let fm = FileManager.default
        try fm.trashItem(at: app.url, resultingItemURL: nil)
        let library = URL.libraryDirectory, id = app.info.bundleID
        let data = [dataFolder.appending(path: app.id)] + ["WebKit/\(id)", "Caches/\(id)", "HTTPStorages/\(id)", "HTTPStorages/\(id).binarycookies", "Preferences/\(id).plist"]
            .map { library.appending(path: $0) }
        for d in data where fm.fileExists(atPath: d.path) { try? fm.trashItem(at: d, resultingItemURL: nil) }
        reload()
    }
}

/// Site simgesini macOS'in uygulama simgesi biçimine getirir.
enum WebAppIcon {
    static let size = 1024

    static func draw(_ picture: NSImage?, name: String, colorHex: String?) -> CGImage {
        let c = context(size)
        let box = CGRect(x: 100, y: 100, width: 824, height: 824)
        c.addPath(CGPath(roundedRect: box, cornerWidth: 185, cornerHeight: 185, transform: nil))
        c.clip()
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        if let picture {
            NSColor.white.setFill()
            box.fill()
            // Kenarlarına kadar dolu simge kutuyu kaplar, saydam olan içeride kalır.
            let area = fillsEdges(picture) ? box : box.insetBy(dx: 110, dy: 110)
            let scale = min(area.width / picture.size.width, area.height / picture.size.height)
            let w = picture.size.width * scale, h = picture.size.height * scale
            picture.draw(in: CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h))
        } else {
            NSColor(colorHex.flatMap(Color.init(hex:)) ?? Color(red: 0.95, green: 0.42, blue: 0.23)).setFill()
            box.fill()
            let isLight = colorHex.flatMap(Color.init(hex:)).map { !$0.needsLightText } ?? false
            let text = NSAttributedString(string: name.prefix(1).uppercased(with: Locale(identifier: "tr")),
                                          attributes: [.font: NSFont.systemFont(ofSize: 480, weight: .bold), .foregroundColor: isLight ? NSColor.black : .white])
            let s = text.size()
            text.draw(at: NSPoint(x: box.midX - s.width / 2, y: box.midY - s.height / 2))
        }
        return c.makeImage()!
    }

    private static func context(_ n: Int) -> CGContext {
        CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    /// Dört kenarın ortası da doluysa simge zaten kutu biçimindedir.
    static func fillsEdges(_ picture: NSImage) -> Bool {
        let n = 64, c = context(n)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        picture.draw(in: CGRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return [(n / 2, 1), (n / 2, n - 2), (1, n / 2), (n - 2, n / 2)].allSatisfy { data[($0.1 * n + $0.0) * 4 + 3] > 240 }
    }

    static func icns(_ image: CGImage) throws -> Data {
        let data = NSMutableData(), sizes = [16, 32, 128, 256, 512, 1024]
        guard let out = CGImageDestinationCreateWithData(data, UTType.icns.identifier as CFString, sizes.count, nil) else { throw WebAppStore.Problem.failed("simge yazılamadı") }
        for n in sizes {
            let c = context(n)
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            CGImageDestinationAddImage(out, c.makeImage()!, nil)
        }
        guard CGImageDestinationFinalize(out) else { throw WebAppStore.Problem.failed("simge yazılamadı") }
        return data as Data
    }
}

/// Adres çubuğundaki yükle düğmesi; site zaten yüklüyse uygulamasını açar.
struct WebAppButton: View {
    let browser: Browser
    let store: WebAppStore

    var body: some View {
        if let app = store.app(for: browser.active.url) {
            IconButton("arrow.up.forward.app", "“\(app.info.name)” uygulamasında aç") { WebAppActions.open(app, store, browser) }
        } else if browser.active.isInstallable {
            IconButton("arrow.down.app", "Bu siteyi uygulama olarak yükle") { Task { await store.install(from: browser) } }
        }
    }
}

enum WebAppActions {
    static func open(_ app: WebAppStore.Installed, _ store: WebAppStore, _ browser: Browser?) {
        Task { do { try await store.open(app) } catch { store.reload(); browser?.message = "“\(app.info.name)” açılamadı: \(error.localizedDescription)" } }
    }
}

/// Dişli menüsü ile menü çubuğundaki "Uygulamalar" menüsünün içeriği.
struct WebAppMenuItems: View {
    let browser: Browser?
    let manager: ProfileManager
    var front: (() -> Browser?)?

    var body: some View {
        let target = { front.map { $0() } ?? browser }
        Button("Bu Siteyi Uygulama Olarak Yükle…", systemImage: "arrow.down.app") { if let b = target() { Task { await manager.webApps.install(from: b) } } }
            .disabled(browser?.active.webView == nil || !["http", "https"].contains(browser?.active.url?.scheme?.lowercased()))
        if !manager.webApps.apps.isEmpty { Divider() }
        ForEach(manager.webApps.apps) { app in Button(app.info.name, systemImage: "app") { WebAppActions.open(app, manager.webApps, target()) } }
        Divider()
        Button("Uygulamaları Yönet…", systemImage: "square.grid.2x2") { manager.showSettings(.apps) }
    }
}

struct WebAppSettings: View {
    @Environment(ProfileManager.self) private var manager
    @State private var removing: WebAppStore.Installed?
    @State private var problem: String?

    var body: some View {
        let store = manager.webApps
        Form {
            Section {
                if store.apps.isEmpty { Text("Henüz yüklü uygulama yok").foregroundStyle(.secondary) }
                ForEach(store.apps) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.info.name)
                            Text(app.info.start.host(percentEncoded: false) ?? "").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Aç") { Task { do { try await store.open(app) } catch { problem = error.localizedDescription } } }
                        Button("Kaldır…", role: .destructive) { removing = app }
                    }
                }
            } header: { Text("Yüklü siteler") } footer: {
                Text("Siteyi aç, adres çubuğundaki yükle düğmesine ya da dişli › Uygulamalar menüsüne bas. Her uygulamanın oturumu tarayıcıdan ayrıdır.")
            }
            AppLinkSettings(links: manager.appLinks)
        }
        .onAppear { store.reload() }
        .confirmationDialog("“\(removing?.info.name ?? "")” kaldırılsın mı?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { app in
            Button("Kaldır", role: .destructive) { Task { do { try await store.remove(app) } catch { problem = error.localizedDescription } } }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in Text("Uygulama, oturumu ve verileriyle birlikte Çöp Sepeti'ne taşınır. Tarayıcıdaki oturumun değişmez.") }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("Tamam") {} }
    }
}
