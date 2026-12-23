import SwiftUI

/// The sizes of the Settings window, from Kika's design manual: the same
/// window in every one of her apps (23 Dec 2026).
enum SettingsMetrics {
    static let width: CGFloat = 480
    static let height: CGFloat = 540
    /// With an empty unified toolbar macOS puts the traffic lights here, from
    /// the top and from the side; the page's name is level with them.
    static let lights: CGFloat = 26
    /// The band that holds the page's name and the tabs.
    static let stripHeight: CGFloat = 100
    static let tabsTop: CGFloat = 48
    static let tabWidth: CGFloat = 72
    static let tabHeight: CGFloat = 44
    static let paneHeight: CGFloat = height - stripHeight

    /// From the window's side to the page's content, left and right.
    static let edge: CGFloat = 28
    /// Over the first row.
    static let top: CGFloat = 14
    static let rowHeight: CGFloat = 44
    /// The wide controls on General (Appearance, Menu bar, Check servers), so
    /// they start on one line; the one with half as many choices is half.
    static let control: CGFloat = 240
    /// Between two groups of rows. Space makes the group, no box.
    static let group: CGFloat = 32
    /// An agent's logo is drawn 15 in a box of 20, as in the panel.
    static let badge: CGFloat = 20
    static var badgeInset: CGFloat { (badge - Tokens.iconRow) / 2 }

    static let aboutIcon: CGFloat = 96
    static let linkMark: CGFloat = 18
    static let linkSquare: CGFloat = 40
    static let linkRadius: CGFloat = 10
    static let linkGap: CGFloat = 12
    static let updatesOver: CGFloat = 22
    static let updatesGap: CGFloat = 14
    static let updatesUnder: CGFloat = 28
}

/// One page of Settings: its rows on the page's two edges. It scrolls only
/// when it is longer than the window, which never changes size.
struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, SettingsMetrics.edge)
                .padding(.top, SettingsMetrics.top)
                .padding(.bottom, Tokens.edge)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .panelScrollIndicators()
    }
}

/// Rows with a line between two of them, never over the first or under the
/// last. The line lies on the row's own bottom edge, so a row is 44 from line
/// to line.
struct SettingsGroup<Content: View>: View {
    let theme: ThemeColors
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row.overlay(alignment: .bottom) {
                        if row.id != rows.last?.id {
                            Rectangle().fill(theme.divider).frame(height: Tokens.hairline)
                        }
                    }
                }
            }
        }
    }
}

/// One setting: its name on the left edge, its control on the right one.
struct SettingsRow<Control: View>: View {
    let title: String
    /// One short line under the name, when the name is not enough.
    var note: String?
    let theme: ThemeColors
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Tokens.rowFont)
                    .foregroundStyle(theme.textPrimary)
                if let note {
                    Text(note)
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            control
        }
        .frame(height: SettingsMetrics.rowHeight)
    }
}

/// A setting that is on or off, with the card's own ink switch.
struct SettingsSwitchRow: View {
    let title: String
    var note: String?
    let theme: ThemeColors
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, note: note, theme: theme) {
            MiniSwitch(isOn: isOn, theme: theme) {
                withAnimation(.easeOut(duration: Tokens.hoverIn)) { isOn.toggle() }
            }
            .accessibilityLabel(title)
        }
    }
}

/// A group's name: the panel's and the card's own headings.
struct SettingsHeading: View {
    let title: String
    var value: String?
    let theme: ThemeColors

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(Tokens.labelFont)
                .tracking(0.6)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let value {
                Text(value).font(Tokens.noteFont)
            }
        }
        .foregroundStyle(theme.textSecondary)
        .lineLimit(1)
    }
}

/// Words under a group.
struct SettingsNote: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(Tokens.noteFont)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
