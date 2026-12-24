import AppKit
import UserNotifications

/// Whether macOS shows mcpock's notifications (25 Dec 2026). With them off an
/// agent's ask only shows in the menu bar and the panel, and nothing said so:
/// Settings > General does now, with the way to macOS's own switch.
enum NotificationAccess {
    static let offText = "Notifications are off for mcpock."
    static let offHelp = "An agent's ask ends after a day. With notifications off, it only shows in the menu bar and the panel."
    static let buttonTitle = "Open System Settings"

    /// Off: she said no, or both places they could show in are switched off.
    /// Not asked yet is not off: mcpock asks when the first ask comes. Pure.
    nonisolated static func isOff(status: UNAuthorizationStatus, banners: UNNotificationSetting, list: UNNotificationSetting) -> Bool {
        switch status {
        case .denied: return true
        case .notDetermined: return false
        default: return banners != .enabled && list != .enabled
        }
    }

    /// What macOS says now.
    static func isOff() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return isOff(status: settings.authorizationStatus, banners: settings.alertSetting, list: settings.notificationCenterSetting)
    }

    /// mcpock's own page under System Settings > Notifications.
    nonisolated static func settingsURL(bundleID: String?) -> URL? {
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension" + (bundleID.map { "?id=\($0)" } ?? ""))
    }

    @MainActor
    static func openSettings() {
        if let url = settingsURL(bundleID: Bundle.main.bundleIdentifier) { NSWorkspace.shared.open(url) }
    }
}
