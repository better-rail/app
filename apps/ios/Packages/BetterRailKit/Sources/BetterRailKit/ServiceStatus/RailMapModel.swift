import Foundation

// The Service Status network map as `packages/rail-lines` exports it to `rail-lines.json` (`maps`, `mapLayout`,
// `mapPalette`): the model `map-model.ts` builds per day type, which the app draws. Everything is in map units.

/// A point on the map (`Point`)
public struct MapPoint: Codable, Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A box on the map (`Box`)
public struct MapBox: Codable, Sendable, Hashable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Double { right - left }
    public var height: Double { bottom - top }

    /// The box grown by `by` on every side (`grow`)
    public func grown(by amount: Double) -> MapBox {
        MapBox(left: left - amount, top: top - amount, right: right + amount, bottom: bottom + amount)
    }

    /// Whether the boxes overlap; touching edges don't (`boxesOverlap`)
    public func overlaps(_ other: MapBox) -> Bool {
        left < other.right && other.left < right && top < other.bottom && other.top < bottom
    }
}

/// A size in map units (`TextSize`)
public struct MapSize: Codable, Sendable, Hashable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// Which side of its marker a station's name goes (`LabelSide`)
public enum LabelSide: String, Codable, Sendable, Hashable, CaseIterable {
    case left, right, above, below

    public var opposite: LabelSide {
        switch self {
        case .left: .right
        case .right: .left
        case .above: .below
        case .below: .above
        }
    }

    /// A unit step away from the marker (`LABEL_DIRECTIONS`)
    public var direction: MapPoint {
        switch self {
        case .left: MapPoint(x: -1, y: 0)
        case .right: MapPoint(x: 1, y: 0)
        case .above: MapPoint(x: 0, y: -1)
        case .below: MapPoint(x: 0, y: 1)
        }
    }

    /// Beside the marker rather than above or below it
    public var isBeside: Bool { self == .left || self == .right }
}

/// How a line's lane is marked at a station (`MarkerKind`)
public enum MarkerKind: String, Codable, Sendable, Hashable {
    /// A calling point
    case stop
    /// Trains may pass without stopping: a disc with a grey ring
    case irregular
    /// Trains of the line end here: a dot in the capsule
    case terminal
}

/// A line's lane, with its bends unrounded (`LinePath`)
public struct MapLinePath: Codable, Sendable, Hashable {
    public var lineId: String
    /// The lane's polyline, bends unrounded (for hit tests and cutting stretches out)
    public var vertices: [MapPoint]
    /// The lane offset each vertex was drawn at, for rounding a stretch's bends the same way
    public var offsets: [Double]
    /// SVG path data of the lane with its bends rounded, as the TS reference draws it
    public var d: String
    /// Index into `vertices` of the point on the lane where the line meets each station
    public var stationIndex: [String: Int]

    public init(lineId: String, vertices: [MapPoint], offsets: [Double], d: String, stationIndex: [String: Int]) {
        self.lineId = lineId
        self.vertices = vertices
        self.offsets = offsets
        self.d = d
        self.stationIndex = stationIndex
    }

    /// The stations the lane passes, in its order
    public var stationOrder: [String] {
        stationIndex.sorted { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key }.map(\.key)
    }
}

/// One line's lane through a station (`StationLane`)
public struct StationLane: Codable, Sendable, Hashable {
    public var lineId: String
    public var point: MapPoint
    /// Whether the line calls there on the day's timetable; if not, it only runs through
    public var calls: Bool
    public var kind: MarkerKind

    public init(lineId: String, point: MapPoint, calls: Bool, kind: MarkerKind) {
        self.lineId = lineId
        self.point = point
        self.calls = calls
        self.kind = kind
    }
}

/// A station's marker (`StationMark`)
public struct StationMark: Codable, Sendable, Hashable {
    public struct Capsule: Codable, Sendable, Hashable {
        public var from: MapPoint
        public var to: MapPoint

        public init(from: MapPoint, to: MapPoint) {
            self.from = from
            self.to = to
        }
    }

    public var stationId: String
    /// The station's grid position
    public var node: MapPoint
    /// The middle of its calling lanes: where the view centres on it
    public var centre: MapPoint
    /// Every served line through the station, west to east (or south to north), with where it runs
    public var lanes: [StationLane]
    /// White capsules over runs of neighbouring calling lanes (a run of one is a disc)
    public var capsules: [Capsule]
    /// Lanes trains may pass: a disc of their own, ringed in grey
    public var irregular: [MapPoint]
    /// Lanes with a terminal dot
    public var terminals: [MapPoint]
    /// A lone line's plain stop: drawn as a tick beside the line (see `tick(for:side:)`) instead of a capsule
    public var lone: Bool
    /// The marker's ink, for taps and the selection halo
    public var box: MapBox
    /// The marker with every lane through the station, calling or not: what its name keeps clear of
    public var clear: MapBox

    public init(
        stationId: String, node: MapPoint, centre: MapPoint, lanes: [StationLane], capsules: [Capsule] = [],
        irregular: [MapPoint] = [], terminals: [MapPoint] = [], lone: Bool = false, box: MapBox, clear: MapBox
    ) {
        self.stationId = stationId
        self.node = node
        self.centre = centre
        self.lanes = lanes
        self.capsules = capsules
        self.irregular = irregular
        self.terminals = terminals
        self.lone = lone
        self.box = box
        self.clear = clear
    }
}

/// A station's name, before it is placed: which side it should go on if it fits (`StationLabel`)
public struct StationLabel: Codable, Sendable, Hashable {
    public var stationId: String
    public var preferred: LabelSide
    /// Inside a city frame: the name drops the city
    public var stationNameOnly: Bool

    public init(stationId: String, preferred: LabelSide, stationNameOnly: Bool) {
        self.stationId = stationId
        self.preferred = preferred
        self.stationNameOnly = stationNameOnly
    }
}

/// The numbers the map is drawn and laid out with (`mapLayout.constants`)
public struct RailMapConstants: Codable, Sendable, Hashable {
    public struct Margin: Codable, Sendable, Hashable {
        public var left: Double
        public var right: Double
        public var top: Double
        public var bottom: Double
    }

    /// How far a name may slide along its marker to find room, nearest first (`LABEL_SLIDES`)
    public struct Slides: Codable, Sendable, Hashable {
        public var left: [Double]
        public var right: [Double]
        public var above: [Double]
        public var below: [Double]

        public subscript(side: LabelSide) -> [Double] {
            switch side {
            case .left: left
            case .right: right
            case .above: above
            case .below: below
            }
        }
    }

    /// The score of a candidate place for a name, lower is better (`LABEL_COSTS`)
    public struct LabelCosts: Codable, Sendable, Hashable {
        public var outOfBounds: Double
        public var line: Double
        public var marker: Double
        public var label: Double
        public var frame: Double
        public var side: Double
        public var slideBeside: Double
        public var slideStacked: Double
        public var narrow: Double
        public var goodEnough: Double
    }

    /// The city's name in its frame, roughly measured (`CITY_CAPTION`)
    public struct CityCaption: Codable, Sendable, Hashable {
        public var rtlCharWidth: Double
        public var latinCharWidth: Double
        public var lineHeight: Double
    }

    public var cell: Double
    public var margin: Margin
    public var lineStroke: Double
    public var lineCasing: Double
    public var laneGap: Double
    public var cornerRadius: Double
    public var capsuleWidth: Double
    public var capsuleRing: Double
    public var badgeRadius: Double
    public var terminalDotRadius: Double
    public var tickLength: Double
    public var tickWidth: Double
    public var labelFontSize: Double
    public var latinScale: Double
    public var labelLineHeight: Double
    public var labelGap: Double
    public var labelMaxWidth: Double
    public var labelMaxWidthStacked: Double
    public var labelNarrowFactor: Double
    public var labelReach: Double
    public var labelClearance: Double
    public var labelSoftMargin: Double
    public var labelLineHardMargin: Double
    public var labelSlides: Slides
    public var labelCosts: LabelCosts
    public var cityFontSize: Double
    public var cityCaption: CityCaption
    public var framePadding: Double
    public var frameRadius: Double
    public var frameStroke: Double
    public var endStationRoom: Double
    public var nightUntilMinutes: Int

    enum CodingKeys: String, CodingKey {
        case cell = "CELL"
        case margin = "MARGIN"
        case lineStroke = "LINE_STROKE"
        case lineCasing = "LINE_CASING"
        case laneGap = "LANE_GAP"
        case cornerRadius = "CORNER_RADIUS"
        case capsuleWidth = "CAPSULE_WIDTH"
        case capsuleRing = "CAPSULE_RING"
        case badgeRadius = "BADGE_RADIUS"
        case terminalDotRadius = "TERMINAL_DOT_RADIUS"
        case tickLength = "TICK_LENGTH"
        case tickWidth = "TICK_WIDTH"
        case labelFontSize = "LABEL_FONT_SIZE"
        case latinScale = "LATIN_SCALE"
        case labelLineHeight = "LABEL_LINE_HEIGHT"
        case labelGap = "LABEL_GAP"
        case labelMaxWidth = "LABEL_MAX_WIDTH"
        case labelMaxWidthStacked = "LABEL_MAX_WIDTH_STACKED"
        case labelNarrowFactor = "LABEL_NARROW_FACTOR"
        case labelReach = "LABEL_REACH"
        case labelClearance = "LABEL_CLEARANCE"
        case labelSoftMargin = "LABEL_SOFT_MARGIN"
        case labelLineHardMargin = "LABEL_LINE_HARD_MARGIN"
        case labelSlides = "LABEL_SLIDES"
        case labelCosts = "LABEL_COSTS"
        case cityFontSize = "CITY_FONT_SIZE"
        case cityCaption = "CITY_CAPTION"
        case framePadding = "FRAME_PADDING"
        case frameRadius = "FRAME_RADIUS"
        case frameStroke = "FRAME_STROKE"
        case endStationRoom = "END_STATION_ROOM"
        case nightUntilMinutes = "NIGHT_UNTIL_MINUTES"
    }
}

/// A frame around a big city's stations (`CityFrame`)
public struct RailMapCityFrame: Codable, Sendable, Hashable {
    public var id: String
    public var stations: [String]
    public var name: RailLine.Names
}

/// What every day type's map shares (`mapLayout`)
public struct RailMapLayout: Codable, Sendable, Hashable {
    public var constants: RailMapConstants
    public var cityFrames: [RailMapCityFrame]
    /// Names the map shortens, by station id (the airport's)
    public var mapNameOverrides: [String: RailLine.Names]
    public var junctions: [String]

    /// The order of the lanes where lines share a hop, west to east (`LANE_RANK` in `map-layout.ts`): the map draws
    /// the lines in it, so a line crossing its neighbours goes over the ones it leaves behind.
    // TODO(rail-lines.json): export LANE_RANK in mapLayout and read it from there instead of this copy
    public static let laneRank: [String: Double] = [
        "9": -3, "6": -2, "5": -1, "25": -1, "2": 0, "4": 0.5, "3X": 1, "3": 2, "1": 3, "7": 4, "10": 7, "11": 8,
        "12": 8, "8": 9,
    ]
}

/// The map's colours for one appearance, as "#RRGGBB" (`RailMapPalette`)
public struct RailMapPalette: Codable, Sendable, Hashable {
    /// Solid ground
    public var background: String
    /// Station names
    public var ink: String
    /// The ring of a station capsule and the ticks beside lone lines
    public var marker: String
    /// The fill of a station capsule
    public var markerFill: String
    /// Lines, names and markers that are not the selected line's
    public var dimLine: String
    public var dimInk: String
    /// The frames around the big cities and their names
    public var frame: String
    public var cityInk: String
    /// Disruption badge on affected stations ("!" on a disc)
    public var badge: String
    public var badgeInk: String
    /// The halo around the selected station
    public var selection: String

    /// The three 0–255 channels of a "#rgb" or "#rrggbb" colour (`parseHex`)
    public static func channels(_ hex: String) -> [Int] {
        var clean = hex.replacingOccurrences(of: "#", with: "")
        if clean.count == 3 { clean = clean.map { "\($0)\($0)" }.joined() }
        let value = Int(clean, radix: 16) ?? 0
        return [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
    }

    /// Mixes a hex colour towards the map's background: the pale rendering of a suspended stretch (`paleColor`)
    public static func paleColor(_ hex: String, background: String, amount: Double = 0.6) -> String {
        let from = channels(hex)
        let to = channels(background)
        // JS's Math.round: halves up
        let mixed = zip(from, to).map { a, b in Int((Double(a) + Double(b - a) * amount + 0.5).rounded(.down)) }
        return "#" + mixed.map { String(format: "%02x", $0) }.joined()
    }
}

/// A day type's map (`RailMapModel`), with the layout it was built on.
public struct RailMapModel: Sendable, Hashable {
    public var dayType: DayType
    public var bounds: MapSize
    public var lines: [MapLinePath]
    public var marks: [StationMark]
    /// The names to place: see `placeLabels`
    public var labels: [StationLabel]
    /// The station the aeroplane goes beside, and the aeroplane's height
    public var airport: Airport
    public var layout: RailMapLayout

    public struct Airport: Codable, Sendable, Hashable {
        public var stationId: String
        public var height: Double
    }

    public init(
        dayType: DayType, bounds: MapSize, lines: [MapLinePath], marks: [StationMark], labels: [StationLabel],
        airport: Airport, layout: RailMapLayout
    ) {
        self.dayType = dayType
        self.bounds = bounds
        self.lines = lines
        self.marks = marks
        self.labels = labels
        self.airport = airport
        self.layout = layout
    }

    public var constants: RailMapConstants { layout.constants }

    public func line(_ lineId: String) -> MapLinePath? { lines.first { $0.lineId == lineId } }
    public func mark(_ stationId: String) -> StationMark? { marks.first { $0.stationId == stationId } }
}

/// The map from the kit's bundled `rail-lines.json`: every day type's model, and the palettes.
public struct RailMap: Sendable {
    public let layout: RailMapLayout
    public let light: RailMapPalette
    public let dark: RailMapPalette
    public let models: [DayType: RailMapModel]

    public func model(_ dayType: DayType) -> RailMapModel? { models[dayType] }

    /// Decoded once; nil when the file can't be read
    public static let bundled: RailMap? = {
        guard let url = Bundle.module.url(forResource: "rail-lines", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? decode(data)
    }()

    public static func decode(_ data: Data) throws -> RailMap {
        struct Map: Decodable {
            var bounds: MapSize
            var lines: [MapLinePath]
            var marks: [StationMark]
            var labels: [StationLabel]
            var airport: RailMapModel.Airport
        }
        struct File: Decodable {
            var mapLayout: RailMapLayout
            var mapPalette: [String: RailMapPalette]
            var maps: [String: Map]
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        guard let light = file.mapPalette["light"], let dark = file.mapPalette["dark"] else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "mapPalette needs light and dark"))
        }
        var models: [DayType: RailMapModel] = [:]
        for (key, map) in file.maps {
            guard let dayType = DayType(rawValue: key) else { continue }
            models[dayType] = RailMapModel(
                dayType: dayType, bounds: map.bounds, lines: map.lines, marks: map.marks, labels: map.labels,
                airport: map.airport, layout: file.mapLayout)
        }
        return RailMap(layout: file.mapLayout, light: light, dark: dark, models: models)
    }
}
