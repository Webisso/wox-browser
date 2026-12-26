import AppKit
import WebKit

/// Yazarken metni kendiliğinden değiştiren macOS özellikleri: otomatik düzeltme, büyük harf, akıllı tırnak, kısaltmalar…
/// Kapalıyken yalnızca bu uygulamada kapanır; açıkken Sistem Ayarları › Klavye'deki seçimler geçerlidir.
enum TypingAid {
    private static let appKeys = ["NSAutomaticSpellingCorrectionEnabled", "NSAutomaticCapitalizationEnabled", "NSAutomaticPeriodSubstitutionEnabled",
                                  "NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled", "NSAutomaticTextReplacementEnabled",
                                  "NSAutomaticTextCompletionEnabled", "NSAutomaticInlinePredictionEnabled"]

    /// WebKit kendi anahtarlarına bakar; `toggle` açık sayfalarda da değiştirir.
    private static let web: [(key: String, toggle: Selector, system: () -> Bool)] = [
        ("WebAutomaticSpellingCorrectionEnabled", #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)), { NSSpellChecker.isAutomaticSpellingCorrectionEnabled }),
        ("WebAutomaticQuoteSubstitutionEnabled", #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)), { NSSpellChecker.isAutomaticQuoteSubstitutionEnabled }),
        ("WebAutomaticDashSubstitutionEnabled", #selector(NSTextView.toggleAutomaticDashSubstitution(_:)), { NSSpellChecker.isAutomaticDashSubstitutionEnabled }),
        ("WebAutomaticTextReplacementEnabled", #selector(NSTextView.toggleAutomaticTextReplacement(_:)), { NSSpellChecker.isAutomaticTextReplacementEnabled }),
    ]

    /// Açılışta sayfalar oluşmadan önce ve ayar her değiştiğinde çağrılır.
    static func apply(_ on: Bool, to pages: [WKWebView] = [], defaults: UserDefaults = .standard) {
        for key in appKeys { if on { defaults.removeObject(forKey: key) } else { defaults.set(false, forKey: key) } }
        for w in web {
            let wanted = on && w.system()
            for page in pages where page.responds(to: w.toggle) {
                // Durum bütün sayfalarda ortaktır ama her sayfanın süreci ancak kendisinde değişince haber alır.
                if isOn(w.toggle, in: page) == wanted { page.perform(w.toggle, with: nil) }
                page.perform(w.toggle, with: nil)
            }
            defaults.set(wanted, forKey: w.key)
        }
    }

    static func isOn(_ toggle: Selector, in page: WKWebView) -> Bool {
        let item = NSMenuItem(title: "", action: toggle, keyEquivalent: "")
        _ = (page as NSUserInterfaceValidations).validateUserInterfaceItem(item)
        return item.state == .on
    }
}
