import SwiftUI
import Observation

/// The Settings pages, as in every app of Kika's: General first, About last.
/// General is the app's own settings; Agents is every agent on this Mac, its
/// config file, whether it has mcpock, and what is online (one page since
/// 23 Dec 2026: Agents and Connect listed the same agents twice).
enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case agents
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .agents: return "Agents"
        case .about: return "About"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .agents: return "point.3.connected.trianglepath.dotted"
        case .about: return "info.circle"
        }
    }
}

/// Which pane Settings shows. Owned by `SettingsLauncher` (one per app), so
/// Settings can open straight onto a pane and a reopened window remembers
/// where it was. Observable, so the view follows a
/// change made from outside while the window is already open.
@MainActor
@Observable
final class SettingsSelection {
    var tab: SettingsTab = .general
}

/// The band across the top of the Settings window: the open page's name level
/// with the traffic lights, then one icon-over-name button per page, the open
/// one on a soft grey fill (never the accent), then a line.
struct SettingsTabStrip: View {
    @Binding var selection: SettingsTab
    let theme: ThemeColors

    /// Between two tabs.
    static let gap: CGFloat = 4

    var body: some View {
        VStack(spacing: 0) {
            Text(selection.title)
                .font(.system(size: Tokens.typeRow, weight: .semibold))
                .foregroundStyle(theme.textHeading)
                .frame(height: SettingsMetrics.lights * 2)
            // The tabs start a little inside the name's row, so the band is
            // not tall.
            HStack(spacing: Self.gap) {
                ForEach(SettingsTab.allCases) { tab in
                    SettingsTabButton(tab: tab, isOpen: tab == selection, theme: theme) { selection = tab }
                }
            }
            .padding(.top, SettingsMetrics.tabsTop - SettingsMetrics.lights * 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: SettingsMetrics.stripHeight)
        .background(theme.chromeFill)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
        }
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let isOpen: Bool
    let theme: ThemeColors
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 3) {
                // One step thicker than a row's icon: a tab is a control.
                Image(systemName: tab.systemImage)
                    .font(.system(size: 16, weight: .regular))
                    .frame(height: 18)
                Text(tab.title)
                    .font(Tokens.noteFont)
            }
            .foregroundStyle(isOpen || isHovered ? theme.textHeading : theme.textSecondary)
            .frame(width: SettingsMetrics.tabWidth, height: SettingsMetrics.tabHeight)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOpen ? theme.elevated : .clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .tokenHover($isHovered)
        .accessibilityAddTraits(isOpen ? [.isSelected] : [])
        .help(tab.title)
    }
}
