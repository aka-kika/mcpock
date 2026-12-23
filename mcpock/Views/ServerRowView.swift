import SwiftUI

/// What a row can ask the panel to do. One value instead of five closures;
/// `PanelState.rowActions(for:)` builds it.
struct ServerRowActions {
    let select: () -> Void
    let checkAgain: () -> Void
    let hide: () -> Void
    /// "Show in the list" on a hidden server (22 Dec 2026).
    var unhide: () -> Void = {}
    let togglePause: () -> Void
    /// "Allow this file" for a row waiting on a scan-only file's OK (r3 f9f2).
    let allowFile: () -> Void
    let togglePin: () -> Void
    /// "Mark as Intended" (true) / "Unmark as Intended" (false) (1.5.2).
    let setIntended: (Bool) -> Void
    /// "Ask an Agent" (1.5.3): a prompt that asks an agent to investigate and advise.
    /// True when the prompt went on the clipboard.
    let askAgent: () -> Bool
    /// Opens the card on "Compare setups" (1.21, the row's button).
    var compare: () -> Void = {}
}

/// A server's right-click menu, the same on its row and on the card's title.
/// Every item is always there, in its place; one this server has no use for is
/// grey (Kika, 23 Dec 2026). What is in it, and what is grey: `ServerMenu`.
struct ServerContextMenu: View {
    let group: ServerGroup
    let isPinned: Bool
    /// She hid it: the menu offers to show it again instead of Hide.
    var isHidden = false
    let actions: ServerRowActions

    var body: some View {
        let groups = ServerMenu.groups(for: group, isPinned: isPinned, isHidden: isHidden)
        ForEach(groups.indices, id: \.self) { index in
            if index > 0 { Divider() }
            ForEach(groups[index], id: \.item) { entry in
                Button { run(entry.item) } label: {
                    Label(entry.item.title, systemImage: entry.item.systemImage)
                }
                .disabled(!entry.isUsable)
            }
        }
    }

    private func run(_ item: ServerMenu.Item) {
        switch item {
        case .checkAgain: actions.checkAgain()
        case .pause, .resume: actions.togglePause()
        case .pin, .unpin: actions.togglePin()
        case .allowFile: actions.allowFile()
        case .markIntended: actions.setIntended(true)
        case .unmarkIntended: actions.setIntended(false)
        case .copyErrors: if let errors = MenuText.copyError(for: group) { PanelState.copyToPasteboard(errors) }
        case .askAgent: _ = actions.askAgent()
        case .hide: actions.hide()
        case .show: actions.unhide()
        }
    }
}
