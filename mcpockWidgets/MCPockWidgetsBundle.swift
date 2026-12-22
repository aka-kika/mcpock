import WidgetKit
import SwiftUI

/// mcpock's desktop widget in three sizes (22 Dec 2026, Kika's pick; it
/// replaces the Status, Problems and Agents widgets of round 8). It reads the
/// App Group snapshot the app writes and probes nothing itself: a widget
/// extension is sandboxed and read-only by design here.
@main
struct MCPockWidgetsBundle: WidgetBundle {
    var body: some Widget {
        MCPockStatusWidget()
    }
}
