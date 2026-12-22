import Foundation

/// The colour of what needs her but is not broken: a sign-in, a wait, a
/// setup that differs (22 Dec 2026, Kika on the yellow: "make it look bad
/// ... Have few option to choose in settings. They all nice"). Red stays for
/// broken, green for fine. Shared with the widgets, so they wear the same.
enum AttentionColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case lavender
    case peach
    case blue
    case grey
    /// The amber of 1.20 and before.
    case amber

    static let `default`: AttentionColor = .lavender

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lavender: return "Lavender"
        case .peach: return "Peach"
        case .blue: return "Blue"
        case .grey: return "Grey"
        case .amber: return "Amber"
        }
    }

    /// Deeper on a light panel, pastel on a dark one.
    var lightHex: UInt32 {
        switch self {
        case .lavender: return 0x7B77E0
        case .peach: return 0xD9876A
        case .blue: return 0x5F93BD
        case .grey: return 0x8A8A90
        case .amber: return 0xB8860B
        }
    }

    var darkHex: UInt32 {
        switch self {
        case .lavender: return 0xB3B0F2
        case .peach: return 0xE8A98C
        case .blue: return 0x9CC1DC
        case .grey: return 0xA6A6AE
        case .amber: return 0xDCC27A
        }
    }

    static func from(_ raw: String?) -> AttentionColor {
        raw.flatMap(AttentionColor.init(rawValue:)) ?? .default
    }
}
