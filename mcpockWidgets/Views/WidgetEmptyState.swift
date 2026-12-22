import SwiftUI

/// Nothing to show yet — first install, or the app hasn't finished its first
/// check. Every widget falls back to this instead of a blank or crashed view.
struct WidgetEmptyState: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 4) {
            Text("mcpock")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WidgetColors.grey(colorScheme))
            Text("Open mcpock to start checking.")
                .font(.system(size: 11))
                .foregroundStyle(WidgetColors.grey(colorScheme))
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Grey out a widget whose snapshot is stale (r3 7183).
    func widgetStale(_ stale: Bool) -> some View {
        saturation(stale ? 0 : 1).opacity(stale ? 0.7 : 1)
    }
}
