import SwiftUI
import AppKit

/// Settings > About: icon, name, version, one line of what mcpock does, the
/// update controls, "Made by Kika", three icon-only links and the copyright.
/// Every size and gap is the design manual's, the same in all of Kika's apps.
struct SettingsAboutPane: View {
    let theme: ThemeColors
    /// The app's Sparkle updater (round 10); nil in tests and while hosting
    /// them, in which case the update controls don't show at all.
    var updateController: UpdateController?

    static let tagline = "Checks the MCP servers your agents use."
    static let checkForUpdatesTitle = "Check for Updates"
    static let automaticUpdatesTitle = "Automatically check for updates"
    static let madeBy = "Made by Kika"
    static let copyright = "\u{00A9} 2026 AKAKIKA.COM"

    struct Link: Identifiable, Equatable {
        let name: String
        let asset: String
        let url: String
        var id: String { asset }
    }

    /// Icon-only; the name is the tooltip and the accessibility label.
    static let links: [Link] = [
        Link(name: "akakika.com", asset: "social-globe", url: "https://akakika.com"),
        Link(name: "X (@akakikaaa)", asset: "social-x", url: "https://x.com/akakikaaa"),
        Link(name: "GitHub (aka-kika)", asset: "social-github", url: "https://github.com/aka-kika"),
    ]

    /// "Version 1.5.0 (8)".
    static func versionLine(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "Version \(version)" : "Version \(version) (\(build))"
    }

    var body: some View {
        VStack(spacing: 0) {
            // The app's own picture of its icon, light or dark with the
            // window (22 Nov): the system's copy follows the Mac's icon
            // style setting, so a dark window showed the light icon.
            Image(WhatsNew.iconAsset)
                .resizable()
                .interpolation(.high)
                .frame(width: SettingsMetrics.aboutIcon, height: SettingsMetrics.aboutIcon)
                .accessibilityHidden(true)
            Text("mcpock")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(theme.textHeading)
                .padding(.top, 10)
            Text(Self.versionLine())
                .font(Tokens.valueFont)
                .foregroundStyle(theme.textFaint)
                .textSelection(.enabled)
                .padding(.top, 3)
            Text(Self.tagline)
                .font(Tokens.rowFont)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .padding(.top, 10)

            if let updateController {
                UpdateControls(updateController: updateController, theme: theme)
                    .padding(.top, SettingsMetrics.updatesOver)
            }

            Text(Self.madeBy)
                .font(.system(size: Tokens.typeNote, weight: .semibold))
                .tracking(0.6)
                .textCase(.uppercase)
                .foregroundStyle(theme.textSecondary)
                .padding(.top, updateController == nil ? SettingsMetrics.updatesOver : SettingsMetrics.updatesUnder)
            HStack(spacing: SettingsMetrics.linkGap) {
                ForEach(Self.links) { link in
                    AboutLinkButton(link: link, theme: theme)
                }
            }
            .padding(.top, 10)
            Text(Self.copyright)
                .font(.system(size: Tokens.typeCode))
                .tracking(0.4)
                .foregroundStyle(theme.textFaint)
                .padding(.top, 18)
        }
        .padding(.horizontal, SettingsMetrics.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One icon-only link: the mono mark on a quiet rounded square, a touch
/// brighter on hover.
private struct AboutLinkButton: View {
    let link: SettingsAboutPane.Link
    let theme: ThemeColors
    @State private var isHovered = false

    var body: some View {
        Button {
            if let url = URL(string: link.url) { NSWorkspace.shared.open(url) }
        } label: {
            Image(link.asset)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: SettingsMetrics.linkMark, height: SettingsMetrics.linkMark)
                .foregroundStyle(isHovered ? theme.textHeading : theme.textSecondary)
                .frame(width: SettingsMetrics.linkSquare, height: SettingsMetrics.linkSquare)
                .background {
                    RoundedRectangle(cornerRadius: SettingsMetrics.linkRadius, style: .continuous)
                        .fill(isHovered ? theme.squareHover : theme.elevated)
                }
                .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.linkRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .tokenHover($isHovered)
        .help(link.name)
        .accessibilityLabel(link.name)
    }
}

/// "Check for Updates…" and the automatic-checks toggle (round 10). Sparkle
/// owns the toggle's real state (`automaticallyChecksForUpdates`); this view
/// just reflects and drives it, the same shape as `LaunchAtLogin` in the
/// General pane. The button always taps through to Sparkle, which shows its
/// own progress window and disables re-entry on its own — kept minimal here.
private struct UpdateControls: View {
    let updateController: UpdateController
    let theme: ThemeColors
    @State private var automaticChecks: Bool

    init(updateController: UpdateController, theme: ThemeColors) {
        self.updateController = updateController
        self.theme = theme
        _automaticChecks = State(initialValue: updateController.automaticallyChecksForUpdates)
    }

    var body: some View {
        VStack(spacing: SettingsMetrics.updatesGap) {
            Button(SettingsAboutPane.checkForUpdatesTitle) {
                updateController.checkForUpdates()
            }
            Toggle(SettingsAboutPane.automaticUpdatesTitle, isOn: Binding(
                get: { automaticChecks },
                set: { newValue in
                    automaticChecks = newValue
                    updateController.automaticallyChecksForUpdates = newValue
                }
            ))
            .toggleStyle(TickToggleStyle(theme: theme))
        }
    }
}

/// A tick box with its words, both pressed as one: the manual's box (15, corner
/// 4, a 1.5 line) in mcpock's ink, like the ticks on its tools sheet.
private struct TickToggleStyle: ToggleStyle {
    let theme: ThemeColors

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? theme.textSecondary : .clear)
                    .strokeBorder(configuration.isOn ? .clear : theme.textFaint, lineWidth: 1.5)
                    .frame(width: 15, height: 15)
                    .overlay {
                        if configuration.isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(theme.background)
                        }
                    }
                configuration.label
                    .font(.system(size: Tokens.typeValue))
                    .foregroundStyle(theme.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "on" : "off")
    }
}
