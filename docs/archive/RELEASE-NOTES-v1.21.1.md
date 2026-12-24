mcpock 1.21.1. For macOS 26 or newer on Apple Silicon. Update from the app, or download it from mcpock.com.

New in 1.21.1
- **Asks come first:** when an agent asks to hide a tool or turn a server off, the ask is on top of the panel, before every server, with the agent, its reason, how long it has left, and Yes and No. The top line says "1 agent asks you", never "All fine", while one waits. Yes still opens the same sheet that shows every change first. An ask for a server you hid is there too.
- **A reminder:** an ask ends after 24 hours. In its last hour you get one more notification, in place of the first, never two.
- **Notifications off:** if macOS shows no notifications for mcpock, Settings > General says so, with a button that opens mcpock's page in System Settings. macOS can leave them off when its first question is ignored.

Fixes in 1.21.1
- **No stuck asks:** an ask for a server that is no longer in any agent's config ends by itself, its notification goes, and the agent reads why. Before, the menu bar kept its dot for up to a day with nothing to answer.
- **The shortcut works again:** on macOS 27.3, Control-Option-M did nothing in the Dark, Light and System looks. It opens the panel in every look now. So do the first launch, which shows where mcpock lives, and a click on a notification.
- **A click on the icon** closes a panel you opened with the shortcut. Before, it closed it and opened it again.
- **Better advice for a refused connection:** when a server stops because the program it connects to refused it (ECONNREFUSED), the card says that program is not answering and asks if it is running. Before, it said "usually a missing key or package".
