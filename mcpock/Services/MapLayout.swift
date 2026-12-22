import CoreGraphics
import Foundation

/// Where the map's parts stand in the panel (redesign, 22 Dec 2026). The
/// agents in one column on the left, their names ending at the badge; the
/// squares on the right in rows of six, the main block first, then the small
/// labeled blocks packed side by side when they fit. Pure, so `MapLayoutTests`
/// checks nothing overlaps and nothing leaves the panel.
struct MapLayout: Equatable, Sendable {
    struct Label: Equatable, Sendable {
        let group: String
        let title: String
        let origin: CGPoint
        let width: CGFloat
    }

    /// The badge's centre of each agent.
    var agents: [String: CGPoint]
    /// The centre of each square.
    var squares: [String: CGPoint]
    var labels: [Label]
    /// The map's own height: the taller of the two columns.
    var height: CGFloat

    // The panel is 380 wide; text keeps 16 from each side (`Tokens.edge`).
    static let agentX: CGFloat = 150
    static let agentBadge: CGFloat = 22
    static let agentPitchMax: CGFloat = 34
    static let agentPitchMin: CGFloat = 24
    static let gridX: CGFloat = 244
    static let columns = 6
    static let pitch: CGFloat = 22
    static let square: CGFloat = 18
    /// A block's title: its line's height, and the room it keeps over its squares.
    static let labelHeight: CGFloat = 14
    static let blockGap: CGFloat = 8
    /// Where the lines end: a little left of the first column.
    static var lineEndX: CGFloat { gridX - square / 2 - 9 }
    static let top: CGFloat = 12

    /// The width a title takes: its glyph and its letters at 10 pt.
    static func labelWidth(_ title: String) -> CGFloat { 13 + CGFloat(title.count) * 5.6 }

    static func compute(_ model: MapModel, minHeight: CGFloat) -> MapLayout {
        var squares: [String: CGPoint] = [:]
        var labels: [Label] = []
        var y = top + square / 2

        // The main block.
        let main = model.groups.first?.squares ?? []
        for (i, id) in main.enumerated() {
            squares[id] = CGPoint(x: gridX + CGFloat(i % columns) * pitch, y: y + CGFloat(i / columns) * pitch)
        }
        var bottom = main.isEmpty ? top : y + CGFloat((main.count - 1) / columns) * pitch + square / 2

        // The labeled blocks, packed on shelves: a block takes as many
        // columns as its squares or its title need, and a free column after it.
        var shelfTop = bottom + (main.isEmpty ? 0 : blockGap)
        var shelfHeight: CGFloat = 0
        var column = 0
        for group in model.groups.dropFirst() {
            guard let title = group.title else { continue }
            let titleColumns = Int(ceil((labelWidth(title) + 2) / pitch))
            let span = min(columns, max(min(group.squares.count, columns), titleColumns))
            if column > 0 && column + span > columns {
                shelfTop += shelfHeight + blockGap
                shelfHeight = 0
                column = 0
            }
            let x0 = gridX + CGFloat(column) * pitch
            labels.append(Label(group: group.id, title: title,
                                origin: CGPoint(x: x0 - square / 2, y: shelfTop), width: CGFloat(span) * pitch))
            let first = shelfTop + labelHeight + square / 2
            for (i, id) in group.squares.enumerated() {
                squares[id] = CGPoint(x: x0 + CGFloat(i % span) * pitch, y: first + CGFloat(i / span) * pitch)
            }
            let rows = max(1, Int(ceil(Double(group.squares.count) / Double(span))))
            shelfHeight = max(shelfHeight, labelHeight + CGFloat(rows) * pitch)
            column += span + 1
            if column >= columns {
                shelfTop += shelfHeight + blockGap
                shelfHeight = 0
                column = 0
            }
        }
        bottom = max(bottom, shelfTop + shelfHeight)

        // The agents, spread over the squares' height (or the room given),
        // never closer than one name's line allows.
        var agents: [String: CGPoint] = [:]
        let count = model.agents.count
        let span = max(bottom, minHeight) - top - agentBadge
        let pitch = count > 1 ? min(agentPitchMax, max(agentPitchMin, span / CGFloat(count - 1))) : 0
        let agentTop = top + agentBadge / 2
        for (i, agent) in model.agents.enumerated() {
            agents[agent.id] = CGPoint(x: agentX, y: agentTop + CGFloat(i) * pitch)
        }
        let agentsBottom = count == 0 ? top : agentTop + CGFloat(count - 1) * pitch + agentBadge / 2
        return MapLayout(agents: agents, squares: squares, labels: labels,
                         height: max(bottom, agentsBottom, minHeight) + top)
    }
}
