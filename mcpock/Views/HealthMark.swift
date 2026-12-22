import SwiftUI

/// A server's health as a dot (v1.5 spec; circles only since 22 Dec 2026,
/// Kika: "In mocks it's circle but you kept the diamond. I like the circle"):
/// a filled circle in green, the needs-you colour or red; a grey ring while
/// not checked yet; a dash when mcpock does not check it at all. The word
/// beside it always says the state too, so colour is never the only signal. One view for the panel, the
/// detail card and Preferences, so the three can't drift apart.
///
/// | State | Mark |
/// | --- | --- |
/// | healthy | filled circle, 8pt |
/// | degraded | filled circle, 8pt, the needs-you colour |
/// | broken | filled circle, 8pt, red |
/// | unknown | ring in `textTertiary` |
/// | selfManaged / paused | small dash in `textTertiary` |
///
/// A row that only differs keeps the healthy circle; its note carries the
/// degraded color instead (see `ShortReason`).
struct HealthMark: View {
    let state: HealthState
    let theme: ThemeColors
    /// Being re-checked on its own (1.5.3): a small spinning arc takes the
    /// mark's place, in the same box, so nothing in the row moves.
    var checking = false
    /// The accessibility word, when the row's own wording differs from the
    /// state's ("Not checked", "Needs sign-in").
    var word: String? = nil

    /// Every mark sits in the same box, so names line up whatever the shape.
    static let boxSize: CGFloat = 10
    static let dotSize: CGFloat = 8
    static let ringStroke: CGFloat = 2
    static let diamondSide: CGFloat = 7

    var body: some View {
        Group {
            if checking {
                CheckingArc(color: theme.textSecondary)
            } else {
                mark
            }
        }
        .frame(width: Self.boxSize, height: Self.boxSize)
        .accessibilityElement()
        .accessibilityLabel(checking ? "Checking again" : word ?? Self.word(for: state))
    }

    @ViewBuilder
    private var mark: some View {
        switch state {
        case .healthy:
            Circle()
                .fill(theme.statusHealthy)
                .frame(width: Self.dotSize, height: Self.dotSize)
        case .degraded:
            Circle()
                .fill(theme.statusDegraded)
                .frame(width: Self.dotSize, height: Self.dotSize)
        case .unknown:
            ring(theme.textTertiary)
        case .broken:
            Circle()
                .fill(theme.statusBroken)
                .frame(width: Self.dotSize, height: Self.dotSize)
        case .selfManaged, .paused, .off:
            Capsule()
                .fill(theme.textTertiary)
                .frame(width: 7, height: 2)
        case .needsApp:
            // Waiting, not failing: the calm dash, a shade stronger than paused.
            Capsule()
                .fill(theme.textSecondary)
                .frame(width: 7, height: 2)
        }
    }

    /// The stroke is inset so the ring's outer edge matches the dot's 8pt.
    private func ring(_ color: Color) -> some View {
        Circle()
            .strokeBorder(color, lineWidth: Self.ringStroke)
            .frame(width: Self.dotSize, height: Self.dotSize)
    }

    /// The word the UI uses for a state (the spec's table). Row-level nuance
    /// ("Needs sign-in", "Set up differently") comes from `word(for group:)`.
    static func word(for state: HealthState) -> String {
        switch state {
        case .healthy: return "Healthy"
        case .degraded: return "Slow"
        case .broken: return "Broken"
        case .unknown: return "Checking"
        case .selfManaged: return "Runs inside its app"
        case .paused: return "Paused"
        case .needsApp: return "Needs its app open"
        case .off: return "Turned off"
        }
    }

    /// The mark a row wears: a Not checked row (a `${VAR}` to fill) gets the
    /// calm dash of a row waiting on something outside, not the amber ring
    /// (r3 b964).
    static func markState(for group: ServerGroup) -> HealthState {
        group.notCheckedHere ? .needsApp : group.state
    }

    /// The word for a whole row: an auth failure reads "Needs sign-in" rather than
    /// "Slow", and a healthy row that differs reads "Set up differently".
    static func word(for group: ServerGroup) -> String {
        if group.signedInByAgent { return "Signed in by the agent" }
        if group.needsVariable { return "Not checked" }
        if group.waitsForFileOK { return "Waiting for your OK" }
        if group.incompleteConfig { return "Bad config" }
        if group.state == .degraded,
           group.issues.contains(where: { $0.reason.hasPrefix("Needs authentication") }) {
            return "Needs sign-in"
        }
        if group.state == .needsApp, let app = group.needsAppName {
            return "Needs \(app) open"
        }
        if group.droppedInSession { return "Lost in a session" }
        if group.state == .healthy && group.differsNeedsAttention {
            return "Set up differently"
        }
        return word(for: group.state)
    }
}

/// The health mark while one server is re-checked: a quarter-open arc the size
/// of the dot, turning once a second. Driven by `TimelineView` like
/// `SpinnableIcon`, so when checking ends the arc is simply gone (a
/// `.repeatForever` animation would keep running).
struct CheckingArc: View {
    let color: Color

    private let period: Double = 0.9

    var body: some View {
        TimelineView(.animation) { context in
            let seconds = context.date.timeIntervalSinceReferenceDate
            let turn = seconds.truncatingRemainder(dividingBy: period) / period
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: HealthMark.dotSize, height: HealthMark.dotSize)
                .rotationEffect(.degrees(turn * 360))
        }
    }
}
