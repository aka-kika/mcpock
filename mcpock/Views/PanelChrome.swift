import AppKit
import SwiftUI

/// A segmented control drawn with neutral fills only: a `fieldFill` track and
/// the selected segment on `selectedFill`, never the accent colour. The panel's
/// `Servers | Agents` switch and Preferences' `Pinned | Shown | Hidden` both use
/// it (a system segmented picker painted 40 rows of accent blue down the
/// Servers pane; the mockup has neutral segments).
struct NeutralSegments<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    let theme: ThemeColors
    var height: CGFloat = 24
    var fontSize: CGFloat = 12
    var accessibilityLabel = ""
    /// Round 8: one SF Symbol per option, shown instead of the title; the
    /// title becomes the segment's tooltip and accessibility label.
    var symbols: [String]? = nil
    /// The track behind the segments. nil is `fieldFill`, which in Dark is the
    /// panel surface and vanishes on a grouped form's section; the Settings
    /// forms pass `rowHighlight` (round 8).
    var trackFill: Color? = nil
    /// One tooltip per option, for short titles that need a sentence ("7 d").
    var tooltips: [String]? = nil

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let (value, title) = options[index]
                let selected = value == selection
                Button {
                    selection = value
                } label: {
                    segmentLabel(index: index, title: title, selected: selected)
                        .foregroundStyle(selected ? theme.textPrimary : theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(theme.selectedFill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tooltips.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? (symbols == nil ? "" : title))
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(trackFill ?? theme.fieldFill)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

extension NeutralSegments {
    @ViewBuilder
    fileprivate func segmentLabel(index: Int, title: String, selected: Bool) -> some View {
        if let symbols, symbols.indices.contains(index) {
            Image(systemName: symbols[index])
                .font(.system(size: fontSize, weight: selected ? .semibold : .regular))
                .accessibilityHidden(true)
        } else {
            Text(title)
                .font(.system(size: fontSize, weight: selected ? .medium : .regular))
                .lineLimit(1)
        }
    }
}

/// One footer glyph: search, refresh, settings, copy. As big and as strong as
/// the words it shares the row with, in a 24 x 24 target. `selected` puts the
/// neutral selected fill behind it (never the accent).
struct FooterGlyphButton: View {
    let systemImage: String
    let title: String
    let theme: ThemeColors
    var selected = false
    var spinning = false
    var disabled = false
    let action: () -> Void
    @State private var isHovered = false

    nonisolated static let size: CGFloat = 24
    /// From the window's side to the last glyph's box, so its drawing ends on
    /// the right edge.
    nonisolated static let trailingInset: CGFloat = Tokens.edge - (size - Tokens.iconFooter) / 2

    var body: some View {
        Button(action: action) {
            SpinnableIcon(systemName: systemImage, spinning: spinning)
                .font(.system(size: Tokens.iconFooter, weight: .regular))
                .foregroundStyle(isHovered || selected ? theme.glyphHover : theme.glyphRest)
                .frame(width: Self.size, height: Self.size)
                .background {
                    RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                        .fill(background)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .tokenHover($isHovered)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// No frame under the pointer (the glyph's own ink answers); a pressed
    /// toggle keeps its fill, since that is a state, not a hover.
    private var background: Color {
        selected ? theme.selectedFill : .clear
    }
}

/// A plain text button for the footer ("Undo hide").
struct FooterTextButton: View {
    let title: String
    let theme: ThemeColors
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Tokens.noteFont)
                .foregroundStyle(isHovered ? theme.textPrimary : theme.textSecondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tokenHover($isHovered)
    }
}

/// Small uppercase section header with its count beside it ("NEEDS YOU 3"),
/// and room on the right for one quiet control (the list's sort). The count
/// left the right edge in 1.19: the rows' value columns end there now, and a
/// lone number over them read as a column's total.
struct SectionHeader<Trailing: View>: View {
    let title: String
    let count: Int?
    let theme: ThemeColors
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title.uppercased())
                .foregroundStyle(theme.textSecondary)
            if let count {
                Text("\(count)").monospacedDigit()
                    .foregroundStyle(theme.textTertiary)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .font(Tokens.labelFont)
        .tracking(0.6)
        .lineLimit(1)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, count: Int?, theme: ThemeColors) {
        self.init(title: title, count: count, theme: theme) { EmptyView() }
    }
}

/// A heading that opens what is under it: "NOT USED IN 30 DAYS >    4", "TURNED
/// OFF >    3". The same capitals as every other heading, so it reads as a
/// group and never as one more tool or server (Kika, 22 Dec 2026: "the not used
/// tools look like one of the tools"). The whole line up to `trailing` opens it.
struct FoldHeading<Trailing: View>: View {
    let title: String
    let isOpen: Bool
    let help: String
    let spoken: String
    let theme: ThemeColors
    let toggle: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    @State private var isHovered = false

    /// As tall as a row, so it is easy to press; the words are in its middle.
    static var height: CGFloat { Tokens.heightRow }
    /// Over it, for the same room between the groups as over any heading.
    static var over: CGFloat { Tokens.spaceBlock - (height - 14) / 2 }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Text(title.uppercased())
                        .font(Tokens.labelFont)
                        .tracking(0.6)
                        .foregroundStyle(isHovered ? theme.textHeading : theme.textSecondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(isHovered ? theme.textHeading : theme.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .frame(height: Self.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tokenHover($isHovered)
            .help(help)
            .accessibilityLabel(spoken)
            .accessibilityValue(isOpen ? "open" : "closed")
            trailing()
        }
        .frame(height: Self.height)
    }
}

/// Hands the hosting view's window to `onWindow` once it is in one. The
/// MenuBarExtra window has no SwiftUI handle, and the keyboard handler and the
/// detail card both need it.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}

/// Every list mcpock draws scrolls with no bar, until "Show scroll bars" is on
/// in Settings > General. `.never`, not `.hidden`: `.hidden` still shows them
/// on macOS whenever a mouse is connected. Trackpad and wheel scroll as always.
private struct QuietScrollBars: ViewModifier {
    @AppStorage(AppPreferences.showScrollBarsKey, store: AppPreferences.store) private var shows = false

    func body(content: Content) -> some View {
        content.scrollIndicators(shows ? .automatic : .never)
    }
}

extension View {
    func panelScrollIndicators() -> some View { modifier(QuietScrollBars()) }
}
