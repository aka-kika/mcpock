import Foundation

/// The colour of what needs her but is not broken: a sign-in, a wait, a
/// setup that differs. Red stays for broken, green for fine. One blue for
/// everyone since 22 Dec 2026: for a day it was a choice of five in Settings,
/// and Kika kept the blue and took the choice out. Shared with the widgets,
/// so they wear the same.
enum NeedsYouColor {
    /// Deeper on a light panel, pastel on a dark one. Deep enough to be seen
    /// (3:1) on Glass with a dark window behind it (measured 22 Dec 2026).
    static let lightHex: UInt32 = 0x4A7CA6
    static let darkHex: UInt32 = 0x9CC1DC
}
