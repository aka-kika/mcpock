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

/// One footer glyph (round 2, like 1.4.1): attention, search, refresh, settings.
/// All share one size, weight and colour so the row reads as one set of
/// controls; the tap target is 24×24 around a 13pt symbol. `selected` puts the
/// neutral selected fill behind it (never the accent); `tint` overrides the
/// colour, which only the attention toggle uses, to signal quietly.
struct FooterGlyphButton: View {
    let systemImage: String
    let title: String
    let theme: ThemeColors
    var selected = false
    var tint: Color? = nil
    var spinning = false
    var disabled = false
    let action: () -> Void
    @State private var isHovered = false

    nonisolated static let size: CGFloat = 24
    /// From the window's side to the last glyph's box, so its drawing ends on
    /// the right edge.
    nonisolated static let trailingInset: CGFloat = Tokens.edge - (size - Tokens.iconToggle) / 2

    var body: some View {
        Button(action: action) {
            SpinnableIcon(systemName: systemImage, spinning: spinning)
                .font(.system(size: Tokens.iconToggle, weight: .light))
                .foregroundStyle(tint ?? (isHovered || selected ? theme.glyphHover : theme.glyphRest))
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

/// Scroll indicators for every scroll view mcpock draws (round 6): hidden while
extension View {
    /// Lists scroll with no bars, in the panel, the card and Settings (round 6;
    /// the switch for it went in 1.13). `.never`, not `.hidden`: `.hidden` still
    /// shows them on macOS whenever a mouse is connected. Trackpad and wheel
    /// scrolling still work.
    func panelScrollIndicators() -> some View {
        scrollIndicators(.never)
    }
}
