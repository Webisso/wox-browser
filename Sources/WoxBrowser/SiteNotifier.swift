import AppKit
import UserNotifications

/// Sitelerin bildirimlerini macOS bildirimi olarak gösterir; tıklanınca sekmesini öne getirir.
/// İlk bildirimde macOS, WoxBrowser'ın bildirim göndermesine izin verilip verilmeyeceğini sorar.
final class SiteNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SiteNotifier()

    private var tabs: [String: WeakTab] = [:]
    private struct WeakTab { weak var tab: Tab? }
    private static let category = "site"

    /// Paketsiz çalışırken (testler) bildirim merkezi yoktur.
    private lazy var center: UNUserNotificationCenter? = {
        guard Bundle.main.bundleIdentifier != nil else { return nil }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        // Kapatılan bildirim de haber versin: sayfadaki `onclose` çalışır.
        c.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [], intentIdentifiers: [], options: .customDismissAction)])
        return c
    }()

    func authorize() async -> Bool {
        guard let center else { return false }
        do {
            if try await center.requestAuthorization(options: [.alert, .sound]) { return true }
            NSLog("macOS bildirim izni vermedi (durum \(await center.notificationSettings().authorizationStatus.rawValue))")
        } catch { NSLog("Bildirim izni alınamadı: \(error)") }
        return false
    }

    func show(_ notice: SiteNotice, from tab: Tab) async -> Bool {
        guard let center, await authorize() else { return false }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.subtitle = notice.site
        content.body = notice.body
        content.categoryIdentifier = Self.category
        if !notice.isSilent { content.sound = .default }
        tabs[notice.id] = WeakTab(tab: tab)
        do {
            try await center.add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
            return true
        } catch {
            NSLog("Bildirim gösterilemedi: \(error)")
            tabs[notice.id] = nil
            return false
        }
    }

    func remove(_ id: String) {
        tabs[id] = nil
        center?.removeDeliveredNotifications(withIdentifiers: [id])
    }

    // Uygulama öndeyken de gösterilir.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier, action = response.actionIdentifier
        await MainActor.run {
            let tab = tabs.removeValue(forKey: id)?.tab
            if action == UNNotificationDismissActionIdentifier { tab?.access.noticeClosed(id) } else if let tab { tab.access.noticeClicked(id) } else { NSApp.activate() }
        }
    }
}
