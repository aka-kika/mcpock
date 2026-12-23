import AppKit
import SwiftUI

/// Presents Settings as a real NSWindow.
/// Menu-bar (LSUIElement) apps often fail to surface SwiftUI's `Settings` scene via
/// `showSettingsWindow:` / `openSettings` — owning the window is reliable.
@MainActor
enum SettingsLauncher {
    private static var window: NSWindow?

    /// The app's single health monitor, set once at launch so Settings' Export can
    /// read the current errors regardless of which entry point opened the window.
    static weak var monitor: HealthMonitor?

    /// The app's Sparkle updater (round 10), set once at launch, same pattern as
    /// `monitor`. Settings > About reads it for the "Check for Updates…" button
    /// and the automatic-checks toggle; `StatusItemRightClick`'s menu reuses it
    /// too rather than holding a second weak reference to the same object.
    static weak var updateController: UpdateController?

    /// The usage counter, so turning Usage on in Settings reads at once.
    static weak var usageStore: UsageStore?

    /// The agents' asks: General's menu bar preview shows their dot too.
    static weak var asks: AskCenter?

    /// Which pane the window shows. Kept here, not in the view, so `open(tab:)`
    /// can switch a window that is already open and a reopened window keeps
    /// its last pane.
    static let selection = SettingsSelection()

    /// Open (or bring forward) Settings. `tab` switches the pane; `nil` keeps
    /// whatever the window showed last.
    static func open(tab: SettingsTab? = nil) {
        if let tab { selection.tab = tab }

        // Agent apps need activation or the window appears behind everything / not at all.
        NSApp.activate(ignoringOtherApps: true)

        if let window {
            window.makeKeyAndOrderFront(nil)
            // Re-center only if somehow off-screen
            if !isOnScreen(window) {
                window.center()
            }
            return
        }

        // Fixed frame + scrolling content. The old `SettingsView` pinned its width
        // and used `.fixedSize(vertical: true)`, so its HEIGHT was intrinsic and
        // grew when the hidden-servers list populated a few seconds after open.
        //
        // That variable height fed back through
        // `sizingOptions = [.intrinsicContentSize, .preferredContentSize]`, so every
        // content change resized the window, which re-laid out the content, which
        // resized the window… AppKit's loop guard then threw "marked as needing
        // another Update Constraints in Window pass, but it has already had more …
        // passes than there are views in the window" and the app aborted every time
        // Settings opened (2026-08-03). Pinning the width alone did NOT fix it, and
        // neither did `safeAreaRegions = []` — the height was the live edge.
        //
        // A fixed window with scrolling content removes the feedback path entirely:
        // nothing the content does can resize the window, and anything taller than
        // the window scrolls instead of clipping. `SettingsView` pins both
        // dimensions itself; each pane scrolls its own overflow. `AppWindow` holds
        // the window to it.
        let root = SettingsView(monitor: monitor, updateController: updateController, selection: selection)

        let window = AppWindow.make(title: "mcpock Settings", toolbar: "mcpock.settings", root: root)
        window.delegate = WindowCloser.shared

        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static func isOnScreen(_ window: NSWindow) -> Bool {
        let frame = window.frame
        return NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
    }
}

/// Keeps a strong target for NSWindowDelegate without tying lifetime to SettingsLauncher cases.
private final class WindowCloser: NSObject, NSWindowDelegate {
    static let shared = WindowCloser()

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Hide instead of destroying so AppStorage state in the hosting view is preserved.
        sender.orderOut(nil)
        return false
    }
}
