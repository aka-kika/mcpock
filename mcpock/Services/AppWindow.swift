import AppKit
import SwiftUI

/// A real window of mcpock's (Settings, What's New), the same one each time, from
/// Kika's design manual (23 Dec 2026): 480 x 540, its traffic lights 26 from the
/// side and the top, no title drawn, the content under the title bar.
@MainActor
enum AppWindow {
    /// Both sides are fixed and stay fixed: a window that sizes from its content
    /// is the crash loop told in `SettingsLauncher.open()`.
    static func make(title: String, toolbar: String, root: some View) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: SettingsMetrics.width, height: SettingsMetrics.height)

        // The hosting view is a *subview* of a plain container, never the window's
        // own content view. As the content view, an NSHostingView sizes the
        // window's layout rect (the part below the title bar) to its root — even
        // with `sizingOptions = []` — and then AppKit adds the title bar on top,
        // so a 552pt root opened a 584pt window with the root floating 16pt off
        // both edges. A plain NSView asks the window for nothing.
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        // The title bar is transparent and the content runs under it (the page's
        // name is drawn there, like a Preferences toolbar), so the
        // title bar must not count as a safe-area inset — otherwise SwiftUI pushes
        // the fixed-height content down and clips the bottom of it.
        hosting.safeAreaRegions = []
        hosting.frame = frame
        hosting.autoresizingMask = [.width, .height]
        let container = NSView(frame: frame)
        container.addSubview(hosting)

        // Not resizable: the content is a fixed frame, so a bigger window would
        // only add empty margin around it. With `.fullSizeContentView` the content
        // rect is the whole frame, title bar included.
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentView = container
        // The title stays set (Mission Control, the Window menu, tests) but is not
        // drawn: the content shows a name in its place.
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // An empty unified toolbar, there for one thing: macOS then puts the
        // traffic lights 26 from the top and the side, as in Kika's other apps.
        window.toolbar = NSToolbar(identifier: toolbar)
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        // The toolbar's band is part of the 540, never added to it.
        window.setFrame(NSRect(origin: window.frame.origin, size: frame.size), display: false)
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .default
        window.center()
        // A normal window: .floating kept Settings above every other app for
        // as long as it was open (r3 e78a).
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // Apply the user's theme choice directly (NSApp.appearance is deliberately
        // left nil so the menu-bar icon follows the system — see AppearanceApplier).
        let themeRaw = AppPreferences.store.string(forKey: AppPreferences.themeKey)
        window.appearance = (themeRaw.flatMap(AppTheme.init(rawValue:)) ?? AppPreferences.defaultTheme).nsAppearance
        return window
    }
}
