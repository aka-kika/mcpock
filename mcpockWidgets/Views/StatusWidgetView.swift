import SwiftUI
import WidgetKit

/// mcpock's widget, as Kika picked it on 22 Dec 2026 from three looks drawn
/// with her own numbers: the small one from "Like the panel" (one line, the
/// calls of the last days as dot columns), the medium and large ones from
/// "Big numbers" (a large quiet number, the calls against the month before,
/// the most used servers). Ideas from RepoBar and Fanito (the strip), gklets
/// and app-meter (the numbers), all on her shelf; no code taken.
struct StatusWidgetView: View {
    let entry: MCPockWidgetEntry
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                content(snapshot)
                    .widgetStale(snapshot.isStale(now: entry.date))
            } else {
                WidgetEmptyState()
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder
    private func content(_ s: MCPockWidgetSnapshot) -> some View {
        switch family {
        case .systemMedium: medium(s)
        case .systemLarge: large(s)
        default: small(s)
        }
    }

    // MARK: - Words

    private var grey: Color { WidgetColors.grey(scheme) }

    private func tone(_ s: MCPockWidgetSnapshot) -> Color {
        guard s.problemCount > 0 else { return WidgetColors.healthy(scheme) }
        return s.markIsRed ? WidgetColors.broken(scheme) : WidgetColors.degraded(scheme)
    }

    private func servers(_ s: MCPockWidgetSnapshot) -> Int { s.inUse ?? s.totalServers }

    /// "Could not start in Goose". Codex goes by its first name: with the
    /// ChatGPT app beside it the line was cut on the medium size.
    private func problemLine(_ p: MCPockWidgetSnapshot.Problem) -> String {
        let word = p.status.prefix(1).uppercased() + p.status.dropFirst()
        guard let agent = p.agents?.first else { return word }
        return "\(word) in \(agent.components(separatedBy: " / ")[0])"
    }

    /// "1 server", "40 servers".
    static func count(_ n: Int, _ word: String) -> String {
        "\(n) \(word)\(n == 1 ? "" : "s")"
    }

    static func short(_ n: Int) -> String {
        switch n {
        case 10_000...: return "\(n / 1000)k"
        case 1000...: return String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k")
        default: return "\(n)"
        }
    }

    private func change(_ s: MCPockWidgetSnapshot) -> String? {
        guard let now = s.callsThisMonth, let before = s.callsMonthBefore, before > 0 else { return nil }
        let pct = Int((Double(now - before) / Double(before) * 100).rounded())
        return "\(pct > 0 ? "+" : "")\(pct)% vs the month before"
    }

    private func cap(_ text: String, _ color: Color? = nil) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(color ?? grey)
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }

    // MARK: - Small: like the panel

    private func small(_ s: MCPockWidgetSnapshot) -> some View {
        let first = s.problems.first
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                dot(tone(s))
                Text(first?.name ?? (s.firstCheckDone ? "All fine" : "Checking"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            Text(first != nil ? (s.problemCount == 1 ? "needs you" : "and \(s.problemCount - 1) more need you")
                 : Self.count(servers(s), "server"))
                .font(.system(size: 11))
                .foregroundStyle(grey)
                .padding(.leading, 14)
                .padding(.top, 2)
            Spacer(minLength: 0)
            if let days = s.callsPerDay, days.contains(where: { $0 > 0 }) {
                CallsDots(days: Array(days.suffix(22)), scheme: scheme)
                    .frame(height: 34)
                HStack {
                    (Text(Self.short(s.callsThisMonth ?? 0)).fontWeight(.semibold) + Text(s.callsThisMonth == 1 ? " call" : " calls").foregroundColor(grey))
                    Spacer()
                    Text("30 days").foregroundStyle(grey)
                }
                .font(.system(size: 11))
                .padding(.top, 5)
            } else {
                Text(s.isStale(now: entry.date) ? "Not checked lately"
                     : s.toolCount.map { Self.count($0, "tool") } ?? Self.count(servers(s), "server"))
                    .font(.system(size: 11))
                    .foregroundStyle(grey)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Medium and large: big numbers

    private func bigStatus(_ s: MCPockWidgetSnapshot) -> some View {
        let first = s.problems.first
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                dot(tone(s))
                cap(first != nil ? "Needs you" : (s.firstCheckDone ? "All fine" : "Checking"),
                    first != nil ? tone(s) : nil)
            }
            Text("\(first != nil ? s.problemCount : servers(s))")
                .font(.system(size: 44, weight: .light))
                .monospacedDigit()
                .padding(.top, 4)
            if let first {
                Text(first.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .padding(.top, 4)
                Text(problemLine(first))
                    .font(.system(size: 11))
                    .foregroundStyle(grey)
                    .lineLimit(1)
            } else {
                Text(!s.firstCheckDone ? (servers(s) == 1 ? "server" : "servers")
                     : servers(s) == 1 ? "server answers" : "servers answer")
                    .font(.system(size: 12))
                    .foregroundStyle(grey)
                    .padding(.top, 4)
            }
        }
    }

    private func countsLine(_ s: MCPockWidgetSnapshot) -> some View {
        Text([s.toolCount.map { Self.count($0, "tool") }, Self.count(s.agentCount ?? s.agents.count, "agent")]
                .compactMap { $0 }.joined(separator: " \u{00B7} "))
            .font(.system(size: 11))
            .foregroundStyle(grey)
            .lineLimit(1)
    }

    private func callsBlock(_ s: MCPockWidgetSnapshot, full: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cap("Calls \u{00B7} 30 days")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(full ? (s.callsThisMonth ?? 0).formatted() : Self.short(s.callsThisMonth ?? 0))
                    .font(.system(size: 30, weight: .light))
                    .monospacedDigit()
                if let change = change(s) {
                    Text(change)
                        .font(.system(size: 11))
                        .foregroundStyle(grey)
                        .lineLimit(2)
                }
            }
            .padding(.top, 2)
        }
    }

    private func medium(_ s: MCPockWidgetSnapshot) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                bigStatus(s)
                Spacer(minLength: 0)
                if s.problems.isEmpty { countsLine(s) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let days = s.callsPerDay, days.contains(where: { $0 > 0 }) {
                VStack(alignment: .leading, spacing: 0) {
                    callsBlock(s, full: false)
                    Spacer(minLength: 0)
                    CallsDots(days: Array(days.suffix(24)), scheme: scheme)
                        .frame(height: 40)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func large(_ s: MCPockWidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            bigStatus(s)
            if s.problems.isEmpty { countsLine(s).padding(.top, 6) }
            if let days = s.callsPerDay, days.contains(where: { $0 > 0 }) {
                Rectangle().fill(grey.opacity(0.2)).frame(height: 1).padding(.vertical, 12)
                callsBlock(s, full: true)
                CallsDots(days: days, scheme: scheme)
                    .frame(height: 40)
                    .padding(.top, 10)
                if let top = s.topServers, !top.isEmpty {
                    cap("Most used").padding(.top, 14)
                    HStack(spacing: 10) {
                        ForEach(top) { server in
                            HStack(spacing: 5) {
                                ServerLogo(name: server.logo).foregroundStyle(grey)
                                Text(server.name).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.9)
                                Text(Self.short(server.calls)).font(.system(size: 12)).foregroundStyle(grey)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The calls of each day as a column of up to five small dots, oldest on the
/// left; today's column in ink. The panel's strip, for a widget.
struct CallsDots: View {
    let days: [Int]
    let scheme: ColorScheme
    static let dots = 5

    /// The panel's rule: a day with no call lights none (`CallsStrip.lit`).
    static func lit(_ value: Int, max: Int) -> Int {
        guard max > 0, value > 0 else { return 0 }
        return Swift.max(1, Int((Double(value) / Double(max) * Double(dots)).rounded()))
    }

    var body: some View {
        let top = days.max() ?? 0
        let ink: Color = scheme == .dark ? .white : .black
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, value in
                let on = Self.lit(value, max: top)
                let today = index == days.count - 1
                VStack(spacing: 2) {
                    ForEach(0..<Self.dots, id: \.self) { row in
                        let isOn = Self.dots - row <= on
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(isOn ? ink.opacity(today ? 0.85 : 0.35) : ink.opacity(0.07))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// A server's logo from the app's assets, or an SF Symbol ("sf:name").
struct ServerLogo: View {
    let name: String?

    var body: some View {
        Group {
            if let name, name.hasPrefix("sf:") {
                Image(systemName: String(name.dropFirst(3))).resizable().scaledToFit()
            } else {
                Image(name ?? "server-glyph").renderingMode(.template).resizable().scaledToFit()
            }
        }
        .frame(width: 12, height: 12)
    }
}

struct MCPockStatusWidget: Widget {
    let kind = "MCPockStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MCPockTimelineProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("mcpock")
        .description("What needs you, and your calls of the last 30 days.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
