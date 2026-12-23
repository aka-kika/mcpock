import SwiftUI

/// What's New, once after an update: the same window as Settings, with the app's
/// icon and version, the notes as short titles with a few words under each, and
/// one button (Kika, 23 Dec 2026; before, a white sheet with a blue one).
struct WhatsNewView: View {
    static let title = "What\u{2019}s New"
    static let closeTitle = "Continue"
    static let allTitle = "All Changes"

    let lines: [WhatsNew.Line]
    let onClose: () -> Void

    @AppStorage(AppPreferences.themeKey, store: AppPreferences.store) private var themeRaw = AppPreferences.defaultTheme.rawValue
    @Environment(\.colorScheme) private var systemColorScheme

    private var appTheme: AppTheme { AppTheme(rawValue: themeRaw) ?? .system }
    private var scheme: ColorScheme { appTheme.resolvedScheme(systemFallback: systemColorScheme) }
    private var theme: ThemeColors { ThemeColors.resolve(scheme, forGlass: appTheme == .glass) }

    private static let icon: CGFloat = 40
    private static let footer: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                // Level with the traffic lights, as on a Settings page.
                Text(Self.title)
                    .font(.system(size: Tokens.typeRow, weight: .semibold))
                    .foregroundStyle(theme.textHeading)
                    .frame(height: SettingsMetrics.lights * 2)
                HStack(spacing: 12) {
                    Image(WhatsNew.iconAsset)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: Self.icon, height: Self.icon)
                        .accessibilityHidden(true)
                    Text("mcpock \(WhatsNew.currentVersion)")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(theme.textHeading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SettingsMetrics.edge)
                Spacer(minLength: 0)
            }
            .frame(height: SettingsMetrics.stripHeight + 4)
            .background(theme.chromeFill)
            line
            SettingsPage {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    switch line {
                    case .heading(let text):
                        // The version is over the list already.
                        if text != "New in \(WhatsNew.currentVersion)" {
                            SettingsHeading(title: text, theme: theme)
                                .padding(.top, index == 0 ? 0 : 12)
                                .padding(.bottom, Tokens.spaceDivider)
                        }
                    case .bullet(let text):
                        note(text)
                    }
                }
            }
            line
            HStack {
                if let url = WhatsNew.allChanges() {
                    CardButton(title: Self.allTitle, help: "Opens this version on GitHub", theme: theme) { NSWorkspace.shared.open(url) }
                }
                Spacer(minLength: 0)
                CardButton(title: Self.closeTitle, theme: theme, prominent: true, action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, SettingsMetrics.edge)
            .frame(height: Self.footer)
            .background(theme.chromeFill)
        }
        .frame(width: SettingsMetrics.width, height: SettingsMetrics.height)
        .background { PanelBackdrop(scheme: scheme, isGlass: appTheme == .glass) }
        // Esc closes it too, whatever has the keyboard.
        .background {
            Button("", action: onClose)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .applyAppTheme(appTheme, systemFallback: systemColorScheme)
    }

    private var line: some View {
        Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
    }

    /// One piece of news: its name, then what it does.
    private func note(_ text: AttributedString) -> some View {
        let parts = WhatsNew.split(text)
        return VStack(alignment: .leading, spacing: 3) {
            if let title = parts.title {
                Text(title)
                    .font(.system(size: Tokens.typeRow, weight: .medium))
                    .foregroundStyle(theme.textHeading)
            }
            if !parts.text.characters.isEmpty {
                Text(parts.text)
                    .font(.system(size: Tokens.typeValue))
                    .foregroundStyle(theme.textSecondary)
                    .lineSpacing(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, Tokens.spaceDivider)
        .accessibilityElement(children: .combine)
    }
}
