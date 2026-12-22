import SwiftUI
import XCTest
@testable import mcpock

/// 1.8: the fourth Appearance theme, Glass (Apple's own Liquid Glass). Its
/// raw value is what `AppPreferences` persists, so that stays pinned; the
/// rest of these check it behaves like System for light/dark (it isn't a
/// light/dark choice, glass is a surface layered on top) while its colors
/// still keep the chrome bars from painting an opaque fill over the glass.
final class ThemeTests: XCTestCase {
    /// The picker's order (`AppTheme.allCases`, read left to right in
    /// `SettingsGeneralPane`'s segmented control): Glass is added after the
    /// first three, not slotted between them, so an existing saved index
    /// keeps meaning what it meant before.
    func testPickerOrderAddsGlassLast() {
        XCTAssertEqual(AppTheme.allCases, [.system, .dark, .light, .glass])
    }

    /// The stored raw value is what travels through `AppPreferences` and the
    /// 1.6.0 settings migration — it must never change once saved.
    func testGlassRawValueIsStable() {
        XCTAssertEqual(AppTheme.glass.rawValue, "glass")
        XCTAssertEqual(AppTheme(rawValue: "glass"), .glass)
    }

    func testGlassTitleIsGlass() {
        XCTAssertEqual(AppTheme.glass.title, "Glass")
    }

    /// Glass isn't a light/dark choice — it's a surface treatment, and the
    /// system's own Liquid Glass already adapts to light/dark (and to
    /// Clear/Tinted) on its own. So, like System, Glass leaves both the
    /// SwiftUI color scheme and the AppKit window appearance on "follow
    /// system" rather than forcing one.
    func testGlassFollowsSystemLikeSystemTheme() {
        XCTAssertNil(AppTheme.glass.preferredColorScheme)
        XCTAssertNil(AppTheme.glass.nsAppearance)
        XCTAssertEqual(AppTheme.glass.resolvedScheme(systemFallback: .dark), .dark)
        XCTAssertEqual(AppTheme.glass.resolvedScheme(systemFallback: .light), .light)
    }

    /// Dark and Light keep painting the header/footer chrome exactly as
    /// before — `forGlass` defaults to false, so every existing
    /// `ThemeColors.resolve(.dark)` / `.resolve(.light)` call (including the
    /// ones other test files already pin) is untouched.
    func testNonGlassChromeFillUnchanged() {
        XCTAssertEqual(ThemeColors.resolve(.light).chromeFill, .clear)
        XCTAssertNotEqual(ThemeColors.resolve(.dark).chromeFill, .clear)
    }

    /// Glass paints its own surface (`PanelBackdrop`'s `.glassEffect`), so the
    /// chrome bars must stop laying a second, opaque fill on top of it — in
    /// both looks, not just Light.
    func testGlassChromeFillIsClearInBothSchemes() {
        XCTAssertEqual(ThemeColors.resolve(.light, forGlass: true).chromeFill, .clear)
        XCTAssertEqual(ThemeColors.resolve(.dark, forGlass: true).chromeFill, .clear)
    }

    /// Text, divider and status colors are untouched by `forGlass`: Glass
    /// reads exactly as strong as System/Dark/Light, per "readability
    /// over bright windows" rule — nothing here ever dims or tints them.
    func testGlassTextAndStatusColorsMatchTheSameScheme() {
        let plainDark = ThemeColors.resolve(.dark)
        let glassDark = ThemeColors.resolve(.dark, forGlass: true)
        XCTAssertEqual(plainDark.textPrimary, glassDark.textPrimary)
        XCTAssertEqual(plainDark.textSecondary, glassDark.textSecondary)
        XCTAssertEqual(plainDark.divider, glassDark.divider)
        XCTAssertEqual(plainDark.statusHealthy, glassDark.statusHealthy)
        XCTAssertEqual(plainDark.statusDegraded, glassDark.statusDegraded)
        XCTAssertEqual(plainDark.statusBroken, glassDark.statusBroken)

        let plainLight = ThemeColors.resolve(.light)
        let glassLight = ThemeColors.resolve(.light, forGlass: true)
        XCTAssertEqual(plainLight.textPrimary, glassLight.textPrimary)
        XCTAssertEqual(plainLight.statusHealthy, glassLight.statusHealthy)
    }

    /// `AppTheme.resolvedColors(systemFallback:)` is what the panel, card and
    /// Settings actually call — check it wires `forGlass` through on its own
    /// rather than each view site having to remember to.
    func testResolvedColorsPassesForGlassThrough() {
        XCTAssertEqual(
            AppTheme.glass.resolvedColors(systemFallback: .dark).chromeFill,
            ThemeColors.resolve(.dark, forGlass: true).chromeFill
        )
        XCTAssertEqual(
            AppTheme.system.resolvedColors(systemFallback: .dark).chromeFill,
            ThemeColors.resolve(.dark).chromeFill
        )
    }

    /// Fields and tracks are the ink at a strength, so on glass the veiled
    /// paper shows through them, in every theme (Linen & Ink, 22 Dec 2026).
    func testFieldsAreInkOverThePaper() {
        for scheme in [ColorScheme.light, .dark] {
            let ink = Color(hex: scheme == .light ? ThemeColors.inkHex.light : ThemeColors.inkHex.dark)
            let theme = ThemeColors.resolve(scheme, increaseContrast: false)
            XCTAssertEqual(theme.fieldFill, ink.opacity(0.06))
            XCTAssertEqual(theme.selectedFill, ink.opacity(0.16))
            XCTAssertEqual(ThemeColors.resolve(scheme, forGlass: true, increaseContrast: false).fieldFill, theme.fieldFill)
        }
    }

    /// One reason per text colour (22 Dec 2026): a window's own name, the name
    /// of a thing, what is said about it. Nothing under 0.74.
    func testTextHasThreeStrengthsAndNoneUnderTheFloor() {
        for scheme in [ColorScheme.light, .dark] {
            let ink = Color(hex: scheme == .light ? ThemeColors.inkHex.light : ThemeColors.inkHex.dark)
            let theme = ThemeColors.resolve(scheme, increaseContrast: false)
            XCTAssertEqual(theme.textHeading, ink)
            XCTAssertEqual(theme.textPrimary, ink.opacity(0.85))
            XCTAssertEqual(theme.textSecondary, ink.opacity(0.74))
            XCTAssertEqual(theme.textTertiary, theme.textSecondary, "the third grey was too weak on glass")
            let strong = ThemeColors.resolve(scheme, increaseContrast: true)
            XCTAssertEqual(strong.textPrimary, ink.opacity(1))
            XCTAssertEqual(strong.textSecondary, ink.opacity(0.9), "Increase Contrast is on")
        }
    }

    /// The words on the solid paper read 4.5:1 or better in both looks.
    func testTheQuietestTextReadsOnThePaper() {
        func luminance(_ hex: UInt32, over paper: UInt32, alpha: Double) -> Double {
            func channel(_ shift: UInt32) -> Double {
                let mixed = (Double((hex >> shift) & 0xFF) * alpha + Double((paper >> shift) & 0xFF) * (1 - alpha)) / 255
                return mixed <= 0.03928 ? mixed / 12.92 : pow((mixed + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        for (ink, paper) in [(ThemeColors.inkHex.light, ThemeColors.paperHex.light), (ThemeColors.inkHex.dark, ThemeColors.paperHex.dark)] {
            let text = luminance(ink, over: paper, alpha: 0.74), back = luminance(paper, over: paper, alpha: 1)
            XCTAssertGreaterThanOrEqual((max(text, back) + 0.05) / (min(text, back) + 0.05), 4.5)
        }
    }

    /// 1.16.1 (Kika's pick, 10 Nov): in Light, words that warn are the
    /// darker grey; the dots and bars keep their colours. Dark keeps pastels.
    func testStatusWordsAreGreyInLightAndPastelInDark() {
        let light = ThemeColors.resolve(.light, forGlass: true)
        XCTAssertEqual(light.warnText, light.textSecondary)
        XCTAssertEqual(light.badText, light.textSecondary)
        XCTAssertEqual(light.goodText, light.textSecondary)
        let dark = ThemeColors.resolve(.dark)
        XCTAssertEqual(dark.warnText, dark.statusDegraded)
        XCTAssertEqual(dark.badText, dark.statusBroken)
    }

    /// 22 Dec 2026: what needs her is one blue. For a day it was a choice of
    /// five in Settings; Kika kept the blue and took the choice out. Red and
    /// green stay.
    func testWhatNeedsYouIsOneBlue() {
        let light = ThemeColors.resolve(.light), dark = ThemeColors.resolve(.dark)
        XCTAssertEqual(light.statusDegraded, Color(hex: 0x4A7CA6))
        XCTAssertEqual(dark.statusDegraded, Color(hex: 0x9CC1DC))
        XCTAssertEqual(light.statusBroken, Color(hex: 0xB54545))
        XCTAssertEqual(light.statusHealthy, Color(hex: 0x38824F))
    }
}
