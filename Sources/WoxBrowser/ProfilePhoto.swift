import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ProfilePhoto {
    /// macOS'in kendi kullanıcı resimleri; stok fotoğraf olarak bunları sunuyoruz.
    static let stock: [URL] = {
        let root = URL(filePath: "/Library/User Pictures")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.filter { ["heic", "png", "jpg", "tif"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
    }()

    /// Ortasından kare kırpıp 256 piksele küçültür.
    static func square(_ data: Data) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let c = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        let scale = 256 / CGFloat(min(image.width, image.height)), w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        c.draw(image, in: CGRect(x: (256 - w) / 2, y: (256 - h) / 2, width: w, height: h))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    private static var menuImages: [Profile: NSImage] = [:]

    /// Menüler SwiftUI görünümü çizemediği için resim olarak.
    static func menuImage(_ p: Profile, _ manager: ProfileManager) -> NSImage? {
        if let old = menuImages[p] { return old }
        let r = ImageRenderer(content: ProfileAvatar(profile: p, size: 18).environment(manager))
        r.scale = 2
        let image = r.nsImage
        menuImages[p] = image
        return image
    }
}

/// Profilin yuvarlak fotoğrafı ya da baş harfleri.
struct ProfileAvatar: View {
    let profile: Profile
    let size: CGFloat
    @Environment(ProfileManager.self) private var manager

    var body: some View {
        Group {
            if let photo = manager.photo(of: profile) {
                Image(nsImage: photo).resizable().interpolation(.high)
            } else if profile.initials.isEmpty {
                Image(systemName: "person.crop.circle.fill").resizable()
            } else {
                // Araç çubuğu da profil renginde olduğu için bir ton ayrı.
                let base = profile.color ?? Color(hex: "#4B5563")!, isDark = base.needsLightText
                Text(profile.initials).font(.system(size: size * (profile.initials.count > 1 ? 0.42 : 0.52), weight: .semibold, design: .rounded))
                    .foregroundStyle(isDark ? .white : .black)
                    .frame(width: size, height: size)
                    .background(base.mix(with: isDark ? .white : .black, by: 0.2))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

/// Ayarlar'da fotoğraf seçimi.
struct ProfilePhotoRow: View {
    let profile: Profile
    @Environment(ProfileManager.self) private var manager
    @State private var showsStock = false
    @State private var failed = false

    var body: some View {
        HStack(spacing: 14) {
            ProfileAvatar(profile: profile, size: 56)
            VStack(alignment: .leading, spacing: 8) {
                Text("Fotoğraf")
                HStack {
                    Button("Hazır Fotoğraflar…") { showsStock = true }.disabled(ProfilePhoto.stock.isEmpty)
                        .popover(isPresented: $showsStock, arrowEdge: .bottom) {
                            StockPhotoPicker { use($0); showsStock = false }
                        }
                    Button("Yükle…", action: upload)
                    Button("Baş Harfler") { manager.setPhoto(nil, for: profile.id) }.disabled(profile.photo == nil)
                }
            }
        }
        .padding(.vertical, 4)
        .alert("Bu resim açılamadı", isPresented: $failed) { Button("Tamam") {} }
    }

    private func use(_ file: URL) {
        guard let data = try? Data(contentsOf: file), manager.setPhoto(data, for: profile.id) else { return failed = true }
    }

    private func upload() {
        let panel = NSOpenPanel()
        panel.title = "Profil Fotoğrafı"
        panel.prompt = "Seç"
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let file = panel.url { use(file) }
    }
}

struct StockPhotoPicker: View {
    let pick: (URL) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 12), count: 6), spacing: 12) {
                ForEach(ProfilePhoto.stock, id: \.self) { file in
                    Button { pick(file) } label: { StockPhoto(file: file) }
                        .buttonStyle(.plain).accessibilityLabel(file.deletingPathExtension().lastPathComponent)
                }
            }
            .padding(18)
        }
        .frame(width: 440, height: 330)
    }
}

private struct StockPhoto: View {
    let file: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable() } else { Color.gray.opacity(0.2) }
        }
        .frame(width: 56, height: 56).clipShape(.circle).contentShape(.circle)
        .task { image = await Self.load(file).map { NSImage(cgImage: $0, size: NSSize(width: 56, height: 56)) } }
    }

    @concurrent nonisolated private static func load(_ file: URL) async -> CGImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 112] as CFDictionary
        return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
    }
}
