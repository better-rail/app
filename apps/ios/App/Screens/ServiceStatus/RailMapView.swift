import BetterRailKit
import BetterRailUI
import SwiftUI

/// `rail-map.tsx`'s `RailMap`: the Service Status network map.
///
/// Wave 1 stub: the inputs are RN's props, so the drawing (wave 2, from the map model in `rail-lines.json`) fills in
/// `body` and `sectionHeight` without touching the callers. Until then it shows a quiet placeholder.
// TODO(rail-map): draw the map from the exported map model
struct RailMapView: View {
    /// A line's disruptions, as the map flags them (RN's `Pick<LineStatus, "lineId" | "disruptions">`)
    struct LineDisruptions: Hashable {
        var lineId: String
        var disruptions: [Disruption]
    }

    /// A stretch of a line between two of its stations, for the map to frame (`RailMapSection`)
    typealias Section = DisruptionSection

    /// Edges of the view covered by other UI (a translucent header, a sheet) (`RailMapInsets`)
    struct Insets: Hashable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
    }

    /// Live status: flags the stations of every disrupted stretch on the map
    var status: [LineDisruptions]?
    /// Whose timetable to draw (which lines run, where they call and end); nil is today's
    var dayType: DayType?
    /// Draw this line in colour and everything else in grey, and scroll and zoom the view to it
    var selectedLineId: String?
    /// Called with the tapped line, or nil when tapping empty ground
    var onSelectLine: ((String?) -> Void)?
    /// With `selectedLineId`: frame this stretch of the line and a station past each end, as a picture of a disruption
    var focusSection: Section?
    /// With `focusSection`: the name for an arrow where the line goes on past the frame, from the stations past that
    /// end (nearest first) and those in the frame; no arrow for nil
    var sectionExitLabel: ((_ beyond: [String], _ framed: [String]) -> String?)?
    /// Ring this station's marker, and scroll and zoom the view to it
    var selectedStationId: String?
    /// Called with the tapped station: its marker, or its name
    var onSelectStation: ((String) -> Void)?
    var insets = Insets()
    /// False for a still picture: no panning, zooming or tapping
    var interactive = true

    @Environment(\.appTheme) private var theme

    var body: some View {
        // Placeholder: the line in its colour across the frame, so the card's layout reads as it will
        let color = selectedLineId.flatMap { RailLines.bundled[$0]?.color }.map(DynamicColor.hex) ?? theme.colors.dim
        ZStack {
            theme.colors.secondaryBackground
            Capsule().fill(color).frame(height: 6).padding(.horizontal, Spacing[5])
        }
        .accessibilityHidden(true)
    }

    /// How tall a picture of a disruption's stretch should be at `width` points to show it at the zoom it's framed
    /// at, within `range`; `insets` is the room kept above and below it (`railMapSectionHeight`). The stub keeps the
    /// smallest height.
    static func sectionHeight(
        dayType: DayType, lineId: String, section: Section, width: CGFloat, range: ClosedRange<CGFloat>,
        insets: CGFloat = 0
    ) -> CGFloat {
        range.lowerBound
    }
}
