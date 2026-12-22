import SwiftUI

// The top both windows share (22 Dec 2026, Kika: the texts on top "feel
// random"; "i like the number in the corner"). The panel is every server and
// the card is one, so they open the same way: the state's dot and a name, one
// line under it, one big number in the corner, then 30 days of dots with what
// they are written between their first day and today. Everything starts on the
// one left edge and ends on the one right edge.

extension View {
    /// A row's first icon: its drawing starts on the one left edge, and the
    /// text after it stays where it was.
    func onLeftEdge() -> some View {
        padding(.leading, -Tokens.iconInset).padding(.trailing, Tokens.iconInset)
    }
}

/// The search field of both windows. Its frame goes out to where a row's fill
/// does, so what is typed keeps the one left edge.
struct SearchBox: ViewModifier {
    let theme: ThemeColors
    static let height: CGFloat = 28

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Tokens.rowPadding)
            .frame(height: Self.height)
            .background {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous).fill(theme.fieldFill)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Tokens.radiusRow, style: .continuous)
                    .strokeBorder(theme.controlStroke, lineWidth: Tokens.hairline)
            }
            .padding(.horizontal, -Tokens.rowPadding)
    }
}

/// The big number in a window's corner and the words under it.
struct TopNumber: Equatable {
    let value: String
    let label: String
    /// An estimate: a small "about" stands before it.
    var isAbout = false
    var help = ""
}

struct WindowTop<Strip: View>: View {
    /// The dot's state.
    let mark: HealthState
    var checking = false
    let title: String
    /// Set when the title opens something (the server that needs her).
    var openTitle: (() -> Void)? = nil
    let line: String
    var lineHelp = ""
    /// The line names a problem, so it is read before the rest.
    var lineStands = false
    var number: TopNumber? = nil
    let theme: ThemeColors
    @ViewBuilder var strip: () -> Strip

    /// The title's row, the gap and the line.
    static var headHeight: CGFloat { titleHeight + 4 + lineHeight }
    static var titleHeight: CGFloat { 20 }
    static var lineHeight: CGFloat { 14 }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.spaceBlock) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    HealthMark(state: mark, theme: theme, checking: checking, word: line)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
                    titleView
                    Spacer(minLength: 8)
                    // Keeps every window's name on the same line, number or not.
                    Text("0")
                        .font(.system(size: Tokens.typeNumber, weight: .semibold))
                        .frame(width: 0)
                        .hidden()
                    if let number {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if number.isAbout {
                                Text("about")
                                    .font(Tokens.rowFont)
                                    .foregroundStyle(theme.textSecondary)
                            }
                            Text(number.value)
                                .font(.system(size: Tokens.typeNumber, weight: .semibold).monospacedDigit())
                                .foregroundStyle(theme.textHeading)
                        }
                        .fixedSize()
                        .help(number.help)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(number.isAbout ? "about " : "")\(number.value) \(number.label)")
                    }
                }
                .frame(height: Self.titleHeight)
                HStack(spacing: 8) {
                    Text(line)
                        .foregroundStyle(lineStands ? theme.textPrimary : theme.textSecondary)
                        .truncationMode(.tail)
                        .help(lineHelp)
                    Spacer(minLength: 8)
                    if let number {
                        Text(number.label)
                            .foregroundStyle(theme.textSecondary)
                            .fixedSize()
                            .help(number.help)
                            .accessibilityHidden(true)
                    }
                }
                .font(Tokens.noteFont)
                .lineLimit(1)
                .frame(height: Self.lineHeight)
            }
            strip()
        }
    }

    @ViewBuilder
    private var titleView: some View {
        let text = Text(title)
            .font(.system(size: Tokens.typeField, weight: .semibold))
            .foregroundStyle(theme.textHeading)
            .lineLimit(1)
            .truncationMode(.middle)
        if let openTitle {
            Button(action: openTitle) { text }
                .buttonStyle(.plain)
                .help("Open its card")
        } else {
            text
        }
    }
}

extension WindowTop where Strip == EmptyView {
    init(mark: HealthState, title: String, line: String, lineStands: Bool, theme: ThemeColors) {
        self.init(mark: mark, title: title, line: line, lineStands: lineStands, theme: theme) { EmptyView() }
    }
}

/// A strip and the words under it: its first day, what the dots are, today.
struct DayStrip<Dots: View>: View {
    let firstDay: String
    let name: String
    let theme: ThemeColors
    @ViewBuilder var dots: () -> Dots

    static var gap: CGFloat { 8 }
    static var axisHeight: CGFloat { 14 }

    var body: some View {
        VStack(spacing: Self.gap) {
            dots()
            ZStack {
                Text(name).foregroundStyle(theme.textPrimary)
                HStack {
                    Text(firstDay)
                    Spacer()
                    Text(HealthHistoryText.lastDayText)
                }
                .foregroundStyle(theme.textSecondary)
            }
            .font(Tokens.noteFont.monospacedDigit())
            .lineLimit(1)
            .frame(height: Self.axisHeight)
            .accessibilityHidden(true)
        }
    }
}

/// The one dot both strips are made of.
enum StripDot {
    static let size: CGFloat = 5
    static let gap: CGFloat = 2
}

/// How many: the calls of each day as a column of dots, oldest on the left,
/// today's in full ink. A day with no call lights none (until 22 Dec 2026 it
/// lit one, like a day with a few).
struct CallsStrip: View {
    let days: [Int]
    let theme: ThemeColors
    var now = Date()
    static let dots = 6
    static let height = CGFloat(dots) * StripDot.size + CGFloat(dots - 1) * StripDot.gap

    static func lit(_ value: Int, max: Int) -> Int {
        guard max > 0, value > 0 else { return 0 }
        return Swift.max(1, Int((Double(value) / Double(max) * Double(dots)).rounded()))
    }

    /// The hover text of a column: "3 Dec: 412 calls".
    static func help(daysAgo: Int, calls: Int, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = UsageStore.dayIndex(for: now, calendar: calendar) - daysAgo
        let count = calls == 0 ? "no calls" : "\(calls.formatted()) call\(calls == 1 ? "" : "s")"
        return "\(HealthHistoryText.dayText(day, now: now, calendar: calendar, capital: true)): \(count)"
    }

    var body: some View {
        let top = days.max() ?? 0
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, value in
                let on = Self.lit(value, max: top)
                let today = index == days.count - 1
                VStack(spacing: StripDot.gap) {
                    ForEach(0..<Self.dots, id: \.self) { row in
                        Circle()
                            .fill(Self.dots - row > on ? theme.dotOff : (today ? theme.textHeading : theme.dotOn))
                            .frame(width: StripDot.size, height: StripDot.size)
                    }
                }
                .contentShape(Rectangle())
                .help(Self.help(daysAgo: days.count - 1 - index, calls: value, now: now))
                if !today { Spacer(minLength: 0) }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calls per day, the last \(days.count) days")
    }
}

/// How it did: one dot per day in a single row, green for a fine day, not lit
/// for a day with no check. A day with trouble is a tall mark in its colour, so
/// it is seen by its shape too. Point at a day for what went wrong.
struct HealthStrip: View {
    let marks: [HealthHistory.Mark]
    let theme: ThemeColors
    var now = Date()

    static let troubleHeight: CGFloat = 14

    var body: some View {
        HStack(spacing: 0) {
            ForEach(marks) { mark in
                Capsule()
                    .fill(color(mark.level))
                    .frame(width: StripDot.size, height: (mark.level ?? .fine) > .fine ? Self.troubleHeight : StripDot.size)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .help(HealthHistoryText.help(mark, now: now))
                if mark.id != marks.last?.id { Spacer(minLength: 0) }
            }
        }
        // The same height with and without a bad day, so nothing under it
        // moves from card to card.
        .frame(height: Self.troubleHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(HealthHistoryText.spoken(marks, now: now))
    }

    private func color(_ level: HealthHistory.Level?) -> Color {
        switch level {
        case nil: return theme.dotOff
        case .fine?: return theme.statusHealthy
        case .degraded?: return theme.statusDegraded
        case .broken?: return theme.statusBroken
        }
    }
}

/// One line of facts on the card: the words on the left edge, the number on
/// the right one.
struct FactRow<Value: View>: View {
    let label: String
    var help = ""
    let theme: ThemeColors
    @ViewBuilder var value: () -> Value

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(theme.textSecondary)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            value()
                .foregroundStyle(theme.textPrimary)
                .fixedSize()
        }
        .font(Tokens.valueFont)
        .lineLimit(1)
        .frame(height: 22)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}
