import SwiftUI

// The top both windows share (22 Dec 2026, Kika: the texts on top "feel
// random"; "i like the number in the corner"). The panel is every server and
// the card is one, so they open the same way: the state's dot and a name, one
// line under it, one big number in the corner, then 30 days of dots. Everything
// starts on the one left edge and ends on the one right edge, and what stands
// side by side in the two windows is on one line (Kika's marks, 22 Dec 2026):
// the name, the line under it, the first row of dots, then SERVERS and the last
// of the card's facts.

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
    var openHelp = "Open its card"
    let line: String
    var lineHelp = ""
    /// The line names a problem, so it is read before the rest.
    var lineStands = false
    var number: TopNumber? = nil
    let theme: ThemeColors
    @ViewBuilder var strip: () -> Strip

    /// The title's row, the gap and the line.
    static var headHeight: CGFloat { titleHeight + 4 + lineHeight }
    /// Where a strip's first row of dots starts, from the window's top.
    static var stripTop: CGFloat { Tokens.edge + headHeight + Tokens.spaceBlock }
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
                                    .foregroundStyle(theme.textFaint)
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
                        .foregroundStyle(lineStands ? theme.textPrimary : theme.textFaint)
                        .truncationMode(.tail)
                        .help(lineHelp)
                    Spacer(minLength: 8)
                    if let number {
                        Text(number.label)
                            .foregroundStyle(theme.textFaint)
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
            // The line is 19 pt high: 2 more to press, nothing moves.
            Button(action: openTitle) { text.padding(.vertical, 1).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .padding(.vertical, -1)
                .help(openHelp)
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

/// Where a strip's days are: the first one's dots on the left edge, today's on
/// the right one, the others evenly between them.
enum StripDays {
    /// The day under the pointer; nil with no days.
    static func day(at x: CGFloat, width: CGFloat, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let run = width - StripDot.size
        guard count > 1, run > 0 else { return 0 }
        let step = (x - StripDot.size / 2) / run * CGFloat(count - 1)
        return min(max(Int(step.rounded()), 0), count - 1)
    }

    /// The middle of a day's dots.
    static func middle(of day: Int, width: CGFloat, count: Int) -> CGFloat {
        guard count > 1 else { return StripDot.size / 2 }
        return StripDot.size / 2 + (width - StripDot.size) * CGFloat(day) / CGFloat(count - 1)
    }

    /// Where the day's words start: under its dots, never past an edge.
    static func wordsStart(middle: CGFloat, words: CGFloat, width: CGFloat) -> CGFloat {
        max(0, min(middle - words / 2, width - words))
    }
}

/// Nothing is written under a strip at rest. Point at a day: its dots turn to
/// full ink and its date and what it was stand under it, at once (Kika, 22 Dec
/// 2026: "move the date to hover on the lines"). It takes no room of its own:
/// the space under the strip is there anyway.
private struct DayWords: ViewModifier {
    let count: Int
    let theme: ThemeColors
    @Binding var day: Int?
    let words: (Int) -> String

    /// The pointer counts this far over and under the dots too.
    static let reach: CGFloat = 8

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { strip in
                let width = strip.size.width
                Color.clear
                    .contentShape(Rectangle().inset(by: -Self.reach))
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let place): point(StripDays.day(at: place.x, width: width, count: count))
                        case .ended: point(nil)
                        }
                    }
                if let day, day < count {
                    Text(words(day))
                        .font(Tokens.noteFont.monospacedDigit())
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .alignmentGuide(.leading) { words in
                            -StripDays.wordsStart(middle: StripDays.middle(of: day, width: width, count: count),
                                                  words: words.width, width: width)
                        }
                        .frame(width: width, alignment: .leading)
                        .offset(y: strip.size.height + 3)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
        }
    }

    /// The words fade in and out; from one day to the next they are just there.
    private func point(_ next: Int?) {
        guard next != day else { return }
        if day != nil && next != nil { day = next; return }
        withAnimation(.easeOut(duration: next == nil ? Tokens.hoverOut : Tokens.hoverIn)) { day = next }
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
    @State private var pointed: Int?
    static let dots = 6
    static let height = CGFloat(dots) * StripDot.size + CGFloat(dots - 1) * StripDot.gap

    static func lit(_ value: Int, max: Int) -> Int {
        guard max > 0, value > 0 else { return 0 }
        return Swift.max(1, Int((Double(value) / Double(max) * Double(dots)).rounded()))
    }

    /// A day's words: "3 Dec: 412 calls".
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
                            .fill(Self.dots - row > on ? (index == pointed ? theme.dotOffPointed : theme.dotOff)
                                  : (today || index == pointed ? theme.textHeading : theme.dotOn))
                            .frame(width: StripDot.size, height: StripDot.size)
                    }
                }
                if !today { Spacer(minLength: 0) }
            }
        }
        .frame(height: Self.height)
        .modifier(DayWords(count: days.count, theme: theme, day: $pointed) { day in
            Self.help(daysAgo: days.count - 1 - day, calls: days[day], now: now)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calls per day, the last \(days.count) days")
    }
}

/// How it did: one dot per day in a single row, green for a fine day, not lit
/// for a day with no check. The row is on the first row of the calls strip
/// beside it. A day with trouble is a tall mark in its colour that hangs from
/// that line, so it is seen by its shape too. Point at a day for what went wrong.
struct HealthStrip: View {
    let marks: [HealthHistory.Mark]
    let theme: ThemeColors
    var now = Date()

    @State private var pointed: Int?
    static let troubleHeight: CGFloat = 14

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(marks.enumerated()), id: \.element.id) { index, mark in
                Capsule()
                    .fill(index == pointed ? (mark.level == nil ? theme.dotOffPointed : theme.textHeading) : color(mark.level))
                    .frame(width: StripDot.size, height: (mark.level ?? .fine) > .fine ? Self.troubleHeight : StripDot.size)
                if index < marks.count - 1 { Spacer(minLength: 0) }
            }
        }
        // The same height with and without a bad day, so nothing under it
        // moves from card to card.
        .frame(height: Self.troubleHeight, alignment: .top)
        .modifier(DayWords(count: marks.count, theme: theme, day: $pointed) { HealthHistoryText.help(marks[$0], now: now) })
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

    static var height: CGFloat { 22 }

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
        .frame(height: Self.height)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}
