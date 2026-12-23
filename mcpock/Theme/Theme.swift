import AppKit
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case dark
    case light
    /// Apple's own Liquid Glass (macOS 26.1+), added after the first three.
    /// Its raw value is stored in `AppPreferences`, so "glass" must never
    /// change once someone has it saved.
    case glass

    /// The order in Settings: the manual's three, then mcpock's own Glass.
    static let choices: [AppTheme] = [.dark, .light, .system, .glass]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        case .glass: return "Glass"
        }
    }

    /// Glyph for the segmented Appearance picker. The names still travel as the
    /// accessibility label and tooltip — a segmented control of three icons is only
    /// readable because these are the conventional macOS ones.
    var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .dark: return "moon.fill"
        case .light: return "sun.max.fill"
        case .glass: return "cube.transparent"
        }
    }

    /// `nil` means follow system. Glass follows it too — it's a surface
    /// treatment, not a light/dark choice, and the system's own Liquid Glass
    /// already adapts to light/dark and to the person's Clear/Tinted setting
    /// on its own.
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system, .glass: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    /// Concrete scheme for painting custom colors.
    func resolvedScheme(systemFallback: ColorScheme) -> ColorScheme {
        preferredColorScheme ?? systemFallback
    }

    func resolvedColors(systemFallback: ColorScheme) -> ThemeColors {
        ThemeColors.resolve(resolvedScheme(systemFallback: systemFallback), forGlass: self == .glass)
    }

    /// AppKit appearance for MenuBarExtra / NSWindow (preferredColorScheme alone is ignored there).
    var nsAppearance: NSAppearance? {
        switch self {
        case .system, .glass: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

struct ThemeColors: Equatable {
    /// The paper: both windows and Settings.
    let background: Color
    let elevated: Color
    let divider: Color
    let textHeading: Color
    let textPrimary: Color
    let textSecondary: Color
    /// The same strength as `textSecondary` since 22 Dec 2026 (a third grey
    /// read too weak on glass); Settings still asks for it by this name.
    let textTertiary: Color
    /// What stands under a name and in a footer: there when she looks for it.
    let textFaint: Color
    let statusHealthy: Color
    let statusDegraded: Color
    let statusBroken: Color
    /// Status words (1.16.1, Kika: "the colors still not good"): the dots
    /// keep `status*`; words use these.
    let warnText: Color
    let badText: Color
    let goodText: Color
    /// Under the pointer. Neutral, not accent: a tinted block reads as a selection.
    let rowHighlight: Color
    /// About's link squares under the pointer (at rest they are `elevated`).
    let squareHover: Color
    /// The Settings strip's own fill; clear in Light and on Glass.
    let chromeFill: Color
    /// The row whose card is open: the one accent in the two windows.
    let rowSelected: Color
    /// The search field, the boxes, a segment track.
    let fieldFill: Color
    /// The selected segment and a pressed footer glyph.
    let selectedFill: Color
    /// Outline of an unselected control.
    let controlStroke: Color
    /// The knob of a switch that is off.
    let knobOff: Color
    /// A bare glyph button at rest and under the pointer.
    let glyphRest: Color
    let glyphHover: Color
    /// The dots of a strip: not lit, not lit under the pointer, and lit.
    /// Today's, and a lit day under the pointer, are `textHeading`.
    let dotOff: Color
    let dotOffPointed: Color
    let dotOn: Color

    /// Linen & Ink, one paper and one ink per look (22 Dec 2026, from Kika's
    /// design manual); everything else is the ink at a strength over the
    /// paper, so it also works on glass. Each text colour has one reason:
    ///
    /// - `textHeading`, the full ink: a window's own name and its number.
    /// - `textPrimary`, 0.85: the name of a thing (a server, an agent, a tool).
    /// - `textSecondary`, 0.74: what is said about it (its calls, its path,
    ///   the headings), and the name of a thing that is off.
    /// - `textFaint`, 0.54 in light and 0.46 in dark (the manual's faint, the
    ///   same as a resting glyph): the line under each window's name, the words
    ///   under its number, both footers (Kika, 22 Dec 2026: "more dimmed"),
    ///   and in Settings the version, the copyright and an empty field's hint.
    ///   A line that names a problem is `textPrimary`, never faint.
    /// - Green, the needs-you colour and red mean health and nothing else;
    ///   the pale blue is the open row. A switch is ink.
    ///
    /// No other text goes under 0.74: that is where it still reads 4.5:1 and
    /// more on glass over a dark window.
    ///
    /// `forGlass`: `PanelBackdrop` paints the surface, so the Settings strip
    /// lays no second fill on it.
    static func resolve(_ scheme: ColorScheme, forGlass: Bool = false,
                        increaseContrast: Bool = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast) -> ThemeColors {
        let light = scheme == .light
        let paper = Color(hex: light ? paperHex.light : paperHex.dark)
        let ink = Color(hex: light ? inkHex.light : inkHex.dark)
        let accent = Color(hex: light ? 0x7FA8C9 : 0x9CC1DC)
        // Pastel, not saturated: the dots are the only colour in the two
        // windows, so they are the first thing to shout if they're loud.
        let statusHealthy = Color(hex: light ? 0x38824F : 0x93C9A6)
        let statusDegraded = Color(hex: light ? NeedsYouColor.lightHex : NeedsYouColor.darkHex)
        let statusBroken = Color(hex: light ? 0xB54545 : 0xDF9C9C)

        let muted = ink.opacity(increaseContrast ? 0.9 : 0.74)
        let faint = ink.opacity(increaseContrast ? 0.9 : (light ? 0.54 : 0.46))
        // Words that warn are grey in Light (Kika's pick, 10 Nov): the dot
        // carries the colour. Dark keeps the pastels, which read well there.
        let warnText = light ? muted : statusDegraded
        let badText = light ? muted : statusBroken
        let goodText = light ? muted : statusHealthy
        return ThemeColors(
            background: paper,
            elevated: ink.opacity(0.085),
            divider: ink.opacity(increaseContrast ? 0.4 : 0.14),
            textHeading: ink,
            textPrimary: ink.opacity(increaseContrast ? 1 : 0.85),
            textSecondary: muted,
            textTertiary: muted,
            textFaint: faint,
            statusHealthy: statusHealthy,
            statusDegraded: statusDegraded,
            statusBroken: statusBroken,
            warnText: warnText,
            badText: badText,
            goodText: goodText,
            rowHighlight: ink.opacity(0.05),
            squareHover: ink.opacity(0.13),
            chromeFill: light || forGlass ? .clear : ink.opacity(0.04),
            rowSelected: accent.opacity(0.3),
            fieldFill: ink.opacity(0.06),
            selectedFill: ink.opacity(0.16),
            controlStroke: ink.opacity(increaseContrast ? 0.5 : 0.14),
            knobOff: light ? paper : muted,
            glyphRest: faint,
            glyphHover: ink.opacity(increaseContrast ? 1 : 0.72),
            dotOff: ink.opacity(0.14),
            dotOffPointed: ink.opacity(0.3),
            dotOn: ink.opacity(light ? 0.54 : 0.46)
        )
    }

    /// Linen & Ink's paper and ink, light and dark.
    static let paperHex: (light: UInt32, dark: UInt32) = (0xF0EEE9, 0x1E1F22)
    static let inkHex: (light: UInt32, dark: UInt32) = (0x2B2B2E, 0xE6E4DF)
}

enum Theme {
    static let mono = Font.system(size: 11, weight: .regular, design: .monospaced)
    /// Row text uses the **menu font**, not the generic system font — it's what
    /// AppKit menus beside us draw with, and the mismatch was a big part of why
    /// the panel read as "not quite a macOS menu". There is deliberately **no
    /// semibold variant**: system menus set item titles in regular, and bold rows
    /// were a large part of why the panel read as a document popup.
    static let body = Font(NSFont.menuFont(ofSize: 13))
    static let caption = Font(NSFont.menuFont(ofSize: 11))
    /// Counts and other digits, so they don't jitter as values change.
    static let numeric = Font.system(size: 11, weight: .medium, design: .rounded).monospacedDigit()

    /// Claude orange for the "Copied" state of Copy for Claude (round 9).
    /// Brand #D97757 gives white text only 3.1:1, so this is the same hue and
    /// chroma (OKLCH) with the lightness lowered until white reads 4.5:1.
    static let claudeOrangeHex: UInt32 = 0xBA5B3C
    static let claudeOrange = Color(hex: claudeOrangeHex)
}

/// Applies the chosen appearance to mcpock's own windows (panel + settings) —
/// and ONLY those. Never force `NSApp.appearance` or the status-item window:
/// that freezes the menu-bar icon in the theme's color instead of the system's
/// (a Light theme on a dark menu bar rendered the icon black the moment the
/// panel first opened). The icon always follows the system menu bar.
@MainActor
enum AppearanceApplier {
    static func apply(_ theme: AppTheme) {
        NSApp.appearance = nil
        for window in NSApp.windows where shouldStamp(windowClassName: window.className) {
            window.appearance = theme.nsAppearance
        }
    }

    /// Every app window except the status item's own window (the menu-bar icon).
    nonisolated static func shouldStamp(windowClassName: String) -> Bool {
        !windowClassName.contains("NSStatusBarWindow")
    }
}

extension View {
    /// Force the chosen color scheme (SwiftUI + AppKit). Palette colors travel as a
    /// plain `ThemeColors` value passed to child views — no environment indirection.
    func applyAppTheme(_ theme: AppTheme, systemFallback: ColorScheme) -> some View {
        self
            .preferredColorScheme(theme.preferredColorScheme)
            .onAppear { AppearanceApplier.apply(theme) }
            .onChange(of: theme) { _, newValue in
                AppearanceApplier.apply(newValue)
            }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
