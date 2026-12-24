import AppKit
import SwiftUI

/// One agent's ask (1.16, Kika's design): who asks, what, its reason, and
/// Yes / No. Yes opens the usual sheet; nothing is written until she confirms
/// there. The same box on the server's card, in the window that lists every
/// ask, and on top of the panel.
struct AskRow: View {
    let ask: AgentAsk
    let theme: ThemeColors
    /// Shows the server's name too: everywhere but on its card.
    var namesServer = false
    /// On top of the panel the servers wait under it: its time and its
    /// buttons share one line, and a long reason is cut (whole on the card).
    var isCompact = false
    let answer: (Bool) -> Void

    var body: some View {
        if isCompact { compact } else { full }
    }

    private var badge: some View {
        AgentBadgeView(badge: AgentBadge.forLabel(CardText.agentLabel(forDisplay: ask.agent)), theme: theme, size: Tokens.iconBox)
            .onLeftEdge()
            // The words beside it name the agent.
            .accessibilityHidden(true)
    }

    private var title: some View {
        Text(AskText.title(ask, namesServer: namesServer))
            .font(Tokens.rowFont)
            .foregroundStyle(theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            CardButton(title: "Yes", help: "See what changes first: nothing is written until you confirm", theme: theme) {
                answer(true)
            }
            .accessibilityLabel("Yes, \(AskText.what(ask, namesServer: true))")
            CardButton(title: "No", help: "Nothing changes; the agent reads that you said no", theme: theme) {
                answer(false)
            }
            .accessibilityLabel("No, don't \(AskText.what(ask, namesServer: true))")
        }
    }

    private var compact: some View {
        HStack(alignment: .top, spacing: Tokens.iconGap) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                title
                Text(AskText.reason(ask))
                    .font(Tokens.noteFont)
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(2)
                    .help(AskText.reason(ask))
                HStack(spacing: 8) {
                    Text(AskText.endsIn(ask, now: Date()))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                        .help(AskText.when(ask, now: Date()))
                    Spacer(minLength: 8)
                    buttons
                }
                .padding(.top, 4)
            }
        }
        .modifier(CardBox(theme: theme))
        .accessibilityElement(children: .contain)
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: Tokens.iconGap) {
                badge
                VStack(alignment: .leading, spacing: 2) {
                    title
                    Text(AskText.reason(ask))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AskText.when(ask, now: Date()))
                        .font(Tokens.noteFont)
                        .foregroundStyle(theme.textSecondary)
                }
            }
            buttons
                .padding(.leading, Tokens.iconBox + Tokens.iconGap)
        }
        .modifier(CardBox(theme: theme))
        .accessibilityElement(children: .contain)
    }
}

/// The asks on top of the panel, before every server (Kika, 25 Dec 2026: she
/// opened the servers one by one to find who asked). Under a heading like
/// SERVERS, which comes right after it.
struct PanelAsks: View {
    let asks: [AgentAsk]
    let theme: ThemeColors
    let answer: (AgentAsk, Bool) -> Void

    static let title = "Asks you"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: Self.title, count: nil, theme: theme) {
                // In the numbers' column, like a fold's count.
                Text(asks.count.formatted())
                    .monospacedDigit()
                    .padding(.trailing, -0.6)
                    .foregroundStyle(theme.textSecondary)
            }
            .padding(.bottom, 8)
            .frame(height: PanelListHeader.height, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(asks.count) ask\(asks.count == 1 ? "" : "s") for you")
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: 8) {
                ForEach(asks, id: \.id) { ask in
                    AskRow(ask: ask, theme: theme, namesServer: true, isCompact: true) { answer(ask, $0) }
                }
            }
        }
        .padding(.horizontal, Tokens.edge)
    }
}

/// The words of an ask, shared by the panel, the card, the window and the
/// notification.
enum AskText {
    /// "Claude Code asks to hide delete_repository" (on the card), or with
    /// "in github" where the server is not otherwise named.
    static func title(_ ask: AgentAsk, namesServer: Bool) -> String {
        "\(ask.agent) asks to \(what(ask, namesServer: namesServer))"
    }

    /// "hide delete_repository in github", "turn this server off".
    static func what(_ ask: AgentAsk, namesServer: Bool) -> String {
        switch ask.action {
        case .hideTool: return "hide \(ask.tool ?? "a tool")" + (namesServer ? " in \(ask.server)" : "")
        case .showTool: return "show \(ask.tool ?? "a tool") again" + (namesServer ? " in \(ask.server)" : "")
        case .turnOff: return "turn \(namesServer ? ask.server : "this server") off"
        case .turnOn: return "turn \(namesServer ? ask.server : "this server") on"
        }
    }

    /// The panel's top line while asks wait: "1 agent asks you". Nil with none.
    static func topLine(agents: Int) -> String? {
        switch agents {
        case ..<1: return nil
        case 1: return "1 agent asks you"
        default: return "\(agents) agents ask you"
        }
    }

    /// The agent's own words, quoted.
    static func reason(_ ask: AgentAsk) -> String {
        "\u{201C}\(ask.reason)\u{201D}"
    }

    /// "Asked 5 min ago · ends in 23 h if you don't answer".
    static func when(_ ask: AgentAsk, now: Date) -> String {
        "Asked \(RelativeAge.text(since: ask.asked, now: now)) \u{00B7} ends in \(left(ask, now: now)) if you don't answer"
    }

    /// "Ends in 23 h".
    static func endsIn(_ ask: AgentAsk, now: Date) -> String { "Ends in \(left(ask, now: now))" }

    /// "23 h", and in its last hour "45 min".
    private static func left(_ ask: AgentAsk, now: Date) -> String {
        let left = max(0, ask.ends.timeIntervalSince(now))
        let hours = Int(left / 3600)
        return hours >= 1 ? "\(hours) h" : "\(max(1, Int(left / 60))) min"
    }

    /// The notification's body.
    static func notification(_ ask: AgentAsk) -> String {
        title(ask, namesServer: true) + ": " + reason(ask)
    }

    /// The reminder's body, in the ask's last hour.
    static func reminder(_ ask: AgentAsk, now: Date) -> String {
        endsIn(ask, now: now) + ": " + title(ask, namesServer: true)
    }
}

/// When the menu bar icon can't open the panel (hidden from the menu bar),
/// a notification's click opens this small window instead: every waiting
/// ask with Yes / No, and the usual sheet after a Yes.
@MainActor
final class AskWindowController {
    static let shared = AskWindowController()
    private var window: NSWindow?

    func show(state: PanelState, asks: AskCenter) {
        if window == nil {
            let host = NSHostingController(rootView: AskWindowView(state: state, asks: asks) { [weak self] in self?.close() })
            let window = NSWindow(contentViewController: host)
            window.title = "mcpock asks you"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: DetailCardPresenter.width, height: 420))
            self.window = window
        }
        NSApp.activate()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }
}

private struct AskWindowView: View {
    @Bindable var state: PanelState
    let asks: AskCenter
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = ThemeColors.resolve(colorScheme)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let plan = state.pendingSwitch {
                        SwitchSheet(plan: plan, state: state, theme: theme)
                    } else if asks.waiting.isEmpty {
                        Text("Nothing is waiting for your answer.")
                            .font(Theme.caption)
                            .foregroundStyle(theme.textSecondary)
                    } else {
                        ForEach(asks.waiting, id: \.id) { ask in
                            AskRow(ask: ask, theme: theme, namesServer: true) { state.answerAsk(ask, yes: $0) }
                        }
                    }
                }
                .padding(Tokens.edge)
                .frame(width: DetailCardPresenter.width, alignment: .leading)
            }
            if let plan = state.pendingSwitch {
                SwitchSheetButtons(plan: plan, state: state, theme: theme)
            }
        }
        .background(theme.background)
        .onChange(of: asks.waiting.isEmpty) { _, empty in
            if empty, state.pendingSwitch == nil { close() }
        }
    }
}
