import Security
import WebKit

/// Geçiş anahtarları (passkey). WebKit bunları yalnızca Apple'ın tarayıcı izni verdiği uygulamalarda çalıştırır;
/// izinsizken her isteği hemen reddeder, siteler de bunu "Bluetooth'u aç" gibi yanıltıcı yazılarla gösterir.
/// O durumda desteği sayfalardan gizliyoruz ki parola gibi çalışan yolları önersinler.
enum Passkeys {
    static let entitlement = "com.apple.developer.web-browser.public-key-credential"

    /// Uygulama bu izinle imzalanmış mı?
    static let isAllowed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) as? Bool == true
    }()

    static var userScript: WKUserScript? {
        isAllowed ? nil : WKUserScript(source: "delete window.PublicKeyCredential;", injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
    }
}
