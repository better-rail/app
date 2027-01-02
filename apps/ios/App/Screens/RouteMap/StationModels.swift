import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

/// A well-known station's buildings, which are its mark once the map is close enough for them to be made out: its `halls`, from
/// pictures of their 3D models (`stations/` in the train-models repo). They stand on their own footprint, as large as they are, by day
/// or, on a dark map, with their lights on.
struct StationModel: Sendable {
    let stationId: String
    let halls: [StationHall]
    /// Which way the halls are looked at from the side they were pictured from
    let heading: Double
    /// A way in that is away from the buildings
    var outlying: StationHall.Door?
    /// What they cover of the ground: around where, and how far from side to side and from north to south
    let center: CLLocationCoordinate2D
    let meters: CGSize
    /// How many times as much as they cover the map shows: a small station's would be nearer than the others'
    var view = 1.0
    /// How wide its entrances' labels may be, for two that are side by side to both be on a phone: the long ones in Russian take a line more
    var widestLabel: CGFloat?

    static let all = [
        StationModel(
            stationId: "2300", halls: StationHall.hofHaKarmel, heading: 146, center: CLLocationCoordinate2D(latitude: 32.793256, longitude: 34.957379),
            meters: CGSize(width: 159, height: 170)),
        StationModel(
            stationId: "2200", halls: StationHall.batGalim, heading: 247, center: CLLocationCoordinate2D(latitude: 32.830313, longitude: 34.981696),
            meters: CGSize(width: 198, height: 182)),
        StationModel(
            stationId: "2100", halls: StationHall.haShmona, heading: 20, center: CLLocationCoordinate2D(latitude: 32.822272, longitude: 34.997244),
            meters: CGSize(width: 181, height: 145)),
        StationModel(
            stationId: "1220", halls: StationHall.haMifrats, heading: 325, center: CLLocationCoordinate2D(latitude: 32.793667, longitude: 35.034907),
            meters: CGSize(width: 488, height: 314)),
        StationModel(
            stationId: "1300", halls: StationHall.hutzotHaMifrats, heading: 300, center: CLLocationCoordinate2D(latitude: 32.809484, longitude: 35.054354),
            meters: CGSize(width: 113, height: 123)),
        StationModel(
            stationId: "3600", halls: StationHall.university, heading: 253, center: CLLocationCoordinate2D(latitude: 32.103937, longitude: 34.804536),
            meters: CGSize(width: 144, height: 183)),
        StationModel(
            stationId: "3700", halls: StationHall.savidor, heading: 50, center: CLLocationCoordinate2D(latitude: 32.083765, longitude: 34.798488),
            meters: CGSize(width: 305, height: 205)),
        StationModel(
            stationId: "4600", halls: StationHall.haShalom, heading: 298,
            outlying: StationHall.Door(
                entrance: StationEntrance.azrieliGateId, coordinate: CLLocationCoordinate2D(latitude: 32.074036, longitude: 34.792538), label: .aboveLeft),
            center: CLLocationCoordinate2D(latitude: 32.07288, longitude: 34.79315), meters: CGSize(width: 34, height: 206)),
        StationModel(
            stationId: "4900", halls: StationHall.haHagana, heading: 215, center: CLLocationCoordinate2D(latitude: 32.053796, longitude: 34.784634),
            meters: CGSize(width: 51, height: 115)),
        StationModel(
            stationId: "3100", halls: StationHall.haderaWest, heading: 355, center: CLLocationCoordinate2D(latitude: 32.438326, longitude: 34.899241),
            meters: CGSize(width: 135, height: 109)),
        StationModel(
            stationId: "3900", halls: StationHall.haderaEast, heading: 5, center: CLLocationCoordinate2D(latitude: 32.444722, longitude: 34.950613),
            meters: CGSize(width: 116, height: 179)),
        StationModel(
            stationId: "3300", halls: StationHall.netanya, heading: 345, center: CLLocationCoordinate2D(latitude: 32.3199, longitude: 34.869365),
            meters: CGSize(width: 117, height: 134), widestLabel: 170),
        StationModel(
            stationId: "3310", halls: StationHall.netanyaSapir, heading: 65, center: CLLocationCoordinate2D(latitude: 32.279588, longitude: 34.865302),
            meters: CGSize(width: 183, height: 163)),
        StationModel(
            stationId: "3400", halls: StationHall.betYehoshua, heading: 335, center: CLLocationCoordinate2D(latitude: 32.262450, longitude: 34.860187),
            meters: CGSize(width: 113, height: 118), view: 1.4, widestLabel: 170),
        StationModel(
            stationId: "3500", halls: StationHall.herzliya, heading: 345, center: CLLocationCoordinate2D(latitude: 32.164171, longitude: 34.817938),
            meters: CGSize(width: 160, height: 208)),
        StationModel(
            stationId: "680", halls: StationHall.navon, heading: 250, center: CLLocationCoordinate2D(latitude: 31.788134, longitude: 35.202693),
            meters: CGSize(width: 88, height: 47)),
    ]

    /// Unless its pictures aren't here yet
    static subscript(stationId: String) -> StationModel? { all.first { $0.stationId == stationId && $0.isHere } }

    /// What all of them are drawn from, by their names in `StationPictures`
    static let pictures = Set(all.flatMap(\.pictures))

    private var pictures: [String] {
        halls.flatMap { [$0.image(isClosed: false), $0.image(isClosed: true)] }
            .flatMap { [GroundPicture.name($0, isDark: false), GroundPicture.name($0, isDark: true)] }
    }

    fileprivate var isHere: Bool {
        let downloaded = StationPictures.shared.current
        return pictures.allSatisfy { downloaded[$0] != nil }
    }

    private var length: Double { max(meters.width, meters.height) }

    func door(of mark: EntranceMark) -> StationHall.Door? {
        if let outlying, outlying.entrance == mark.id { return outlying }
        return halls.lazy.compactMap(\.door).first { $0.entrance == mark.id }
    }

    /// How far from above the halls were pictured
    static let hallsPitch = 55.0
    /// As far as MapKit lets a map lean from far away
    static let leastPitch = 35.0

    /// Large enough to be the station's mark, and for the labels of its halls' entrances to have their places
    fileprivate func stands(metersPerPoint: Double) -> Bool { length / metersPerPoint >= 150 }

    /// The map is turned the way they were pictured
    fileprivate func isFaced(by camera: MapCamera) -> Bool {
        let turn = abs((camera.heading - heading).remainder(dividingBy: 360))
        return turn < 5 && abs(camera.pitch - Self.hallsPitch) < 5
    }

    /// The buildings and what is around them
    var surroundings: MKMapRect {
        let reach = max(0.8 * length, 110) * MKMapPointsPerMeterAtLatitude(center.latitude)
        return MKMapRect(origin: MKMapPoint(center), size: MKMapSize()).insetBy(dx: -reach, dy: -reach)
    }

    /// The corners of its halls' pictures
    fileprivate var outline: [SIMD2<Double>] { halls.flatMap(\.corners).map(place) }

    /// Meters east and north of the middle
    func place(_ coordinate: CLLocationCoordinate2D) -> SIMD2<Double> {
        let (from, to) = (MKMapPoint(center), MKMapPoint(coordinate))
        return SIMD2(to.x - from.x, from.y - to.y) / MKMapPointsPerMeterAtLatitude(center.latitude)
    }

    fileprivate func coordinate(_ place: SIMD2<Double>) -> CLLocationCoordinate2D {
        let (from, scale) = (MKMapPoint(center), MKMapPointsPerMeterAtLatitude(center.latitude))
        return MKMapPoint(x: from.x + place.x * scale, y: from.y - place.y * scale).coordinate
    }
}

/// A hall of a station: its 3D model as a map turned to the station's `heading` and tilted has it, lying on the ground it covers in
/// the view from there, so that it stands where the hall does. It is lit while its own entrance is open, and grey while that is closed;
/// one between the entrances, while any of them is.
struct StationHall: Sendable, Identifiable {
    struct Door: Sendable {
        /// Israel Railways' number for it
        let entrance: Int
        /// The page of the station has some of them elsewhere
        let coordinate: CLLocationCoordinate2D
        /// Where its label is clear of the halls
        let label: EntranceLabel.Side
    }

    let image: String
    var door: Door?
    /// Of the picture on the ground: far left, far right, near right, near left
    let corners: [CLLocationCoordinate2D]

    var id: String { image }

    fileprivate func image(isClosed: Bool) -> String { isClosed ? image + "-closed" : image }

    func isClosed(_ entrances: [EntranceMark]) -> Bool {
        let ways = door.map { door in entrances.filter { $0.id == door.entrance } } ?? entrances
        return !ways.isEmpty && ways.allSatisfy { $0.badge == .closed }
    }

    /// Tel Aviv HaShalom's, either side of the road bridge. The corners are from the models' `pictures.json`: the pictures are cut to them.
    static let haShalom = [
        StationHall(
            image: "hashalom-north",
            door: Door(entrance: 638, coordinate: CLLocationCoordinate2D(latitude: 32.073082, longitude: 34.793165), label: .aboveLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.0733569, longitude: 34.7923163),
                CLLocationCoordinate2D(latitude: 32.0741109, longitude: 34.7927876),
                CLLocationCoordinate2D(latitude: 32.0736935, longitude: 34.7937105),
                CLLocationCoordinate2D(latitude: 32.0729395, longitude: 34.7932392),
            ]),
        StationHall(
            image: "hashalom-south",
            door: Door(entrance: 707, coordinate: CLLocationCoordinate2D(latitude: 32.072789, longitude: 34.79313), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.0722833, longitude: 34.7922424),
                CLLocationCoordinate2D(latitude: 32.0730405, longitude: 34.7927157),
                CLLocationCoordinate2D(latitude: 32.0726256, longitude: 34.7936331),
                CLLocationCoordinate2D(latitude: 32.0718685, longitude: 34.7931597),
            ]),
    ]

    /// Tel Aviv University's: the platforms' vault, and the ways in over the tracks from the campus and from the fairgrounds.
    static let university = [
        StationHall(
            image: "university-vault",
            corners: [
                CLLocationCoordinate2D(latitude: 32.102976, longitude: 34.8040826),
                CLLocationCoordinate2D(latitude: 32.1037083, longitude: 34.8038193),
                CLLocationCoordinate2D(latitude: 32.1039583, longitude: 34.804781),
                CLLocationCoordinate2D(latitude: 32.1032261, longitude: 34.8050443),
            ]),
        StationHall(
            image: "university-west",
            door: Door(entrance: 724, coordinate: CLLocationCoordinate2D(latitude: 32.104614, longitude: 34.804208), label: .belowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.1041688, longitude: 34.8039203),
                CLLocationCoordinate2D(latitude: 32.1045822, longitude: 34.8037716),
                CLLocationCoordinate2D(latitude: 32.1047098, longitude: 34.8042624),
                CLLocationCoordinate2D(latitude: 32.1042964, longitude: 34.8044111),
            ]),
        StationHall(
            image: "university-expo",
            door: Door(entrance: 725, coordinate: CLLocationCoordinate2D(latitude: 32.103627, longitude: 34.805316), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.1034874, longitude: 34.8051946),
                CLLocationCoordinate2D(latitude: 32.1036797, longitude: 34.8051254),
                CLLocationCoordinate2D(latitude: 32.1037514, longitude: 34.8054013),
                CLLocationCoordinate2D(latitude: 32.1035591, longitude: 34.8054704),
            ]),
    ]

    /// Tel Aviv Savidor Center's: the bridges to Modai and to the Bursa, the platforms, and the old hall.
    static let savidor = [
        StationHall(
            image: "savidor-modai",
            door: Door(entrance: 703, coordinate: CLLocationCoordinate2D(latitude: 32.084976, longitude: 34.798463), label: .aboveRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.0853522, longitude: 34.7987562),
                CLLocationCoordinate2D(latitude: 32.0848917, longitude: 34.7992105),
                CLLocationCoordinate2D(latitude: 32.0844014, longitude: 34.7985234),
                CLLocationCoordinate2D(latitude: 32.0848618, longitude: 34.7980691),
            ]),
        StationHall(
            image: "savidor-bursa",
            door: Door(entrance: 736, coordinate: CLLocationCoordinate2D(latitude: 32.083745, longitude: 34.799963), label: .highLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.084529, longitude: 34.7995233),
                CLLocationCoordinate2D(latitude: 32.0836953, longitude: 34.8003459),
                CLLocationCoordinate2D(latitude: 32.0829478, longitude: 34.7992985),
                CLLocationCoordinate2D(latitude: 32.0837815, longitude: 34.7984759),
            ]),
        StationHall(
            image: "savidor-tracks",
            corners: [
                CLLocationCoordinate2D(latitude: 32.0851251, longitude: 34.798774),
                CLLocationCoordinate2D(latitude: 32.0840932, longitude: 34.799792),
                CLLocationCoordinate2D(latitude: 32.0830445, longitude: 34.7983225),
                CLLocationCoordinate2D(latitude: 32.0840764, longitude: 34.7973045),
            ]),
        StationHall(
            image: "savidor-west",
            door: Door(entrance: 642, coordinate: CLLocationCoordinate2D(latitude: 32.083599, longitude: 34.796926), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.0843762, longitude: 34.797706),
                CLLocationCoordinate2D(latitude: 32.0839191, longitude: 34.7981569),
                CLLocationCoordinate2D(latitude: 32.0832255, longitude: 34.797185),
                CLLocationCoordinate2D(latitude: 32.0836826, longitude: 34.7967341),
            ]),
    ]

    /// Haifa Hof HaKarmel's: the platforms, the way in from the beach, and the hall over the tracks.
    static let hofHaKarmel = [
        StationHall(
            image: "hofcarmel-tracks",
            corners: [
                CLLocationCoordinate2D(latitude: 32.7930028, longitude: 34.9582236),
                CLLocationCoordinate2D(latitude: 32.7924908, longitude: 34.957324),
                CLLocationCoordinate2D(latitude: 32.7934832, longitude: 34.9565307),
                CLLocationCoordinate2D(latitude: 32.7939952, longitude: 34.9574303),
            ]),
        StationHall(
            image: "hofcarmel-sea",
            door: Door(entrance: 662, coordinate: CLLocationCoordinate2D(latitude: 32.793039, longitude: 34.957176), label: .belowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.7927727, longitude: 34.9574615),
                CLLocationCoordinate2D(latitude: 32.7926258, longitude: 34.9572035),
                CLLocationCoordinate2D(latitude: 32.7930164, longitude: 34.9568913),
                CLLocationCoordinate2D(latitude: 32.7931633, longitude: 34.9571493),
            ]),
        StationHall(
            image: "hofcarmel-main",
            door: Door(entrance: 661, coordinate: CLLocationCoordinate2D(latitude: 32.793738, longitude: 34.957656), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.7933116, longitude: 34.9582266),
                CLLocationCoordinate2D(latitude: 32.7930076, longitude: 34.9576926),
                CLLocationCoordinate2D(latitude: 32.7937183, longitude: 34.9571245),
                CLLocationCoordinate2D(latitude: 32.7940222, longitude: 34.9576585),
            ]),
    ]

    /// Haifa Bat Galim's only one.
    static let batGalim = [
        StationHall(
            image: "batgalim-station",
            door: Door(entrance: 660, coordinate: CLLocationCoordinate2D(latitude: 32.830627, longitude: 34.982057), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.8294938, longitude: 34.981176),
                CLLocationCoordinate2D(latitude: 32.8305668, longitude: 34.980636),
                CLLocationCoordinate2D(latitude: 32.8311325, longitude: 34.9822161),
                CLLocationCoordinate2D(latitude: 32.8300595, longitude: 34.982756),
            ]),
    ]

    /// Haifa Center HaShmona's only one. Its hall is closed for works since February 2024: the door is the temporary one by the bridge to the port.
    static let haShmona = [
        StationHall(
            image: "hashmona-station",
            door: Door(entrance: 663, coordinate: CLLocationCoordinate2D(latitude: 32.821866, longitude: 34.99737), label: .belowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.8229239, longitude: 34.9966271),
                CLLocationCoordinate2D(latitude: 32.8224366, longitude: 34.9982142),
                CLLocationCoordinate2D(latitude: 32.8216193, longitude: 34.9978615),
                CLLocationCoordinate2D(latitude: 32.8221065, longitude: 34.9962745),
            ]),
    ]

    /// HaMifrats Central's: the coast's platforms and the Valley's, the ways in from the cable car and from the mall, and the hall over the buses.
    static let haMifrats = [
        StationHall(
            image: "hamifrats-tracks",
            corners: [
                CLLocationCoordinate2D(latitude: 32.7937065, longitude: 35.0342343),
                CLLocationCoordinate2D(latitude: 32.7950848, longitude: 35.0365671),
                CLLocationCoordinate2D(latitude: 32.7939455, longitude: 35.0375125),
                CLLocationCoordinate2D(latitude: 32.7925672, longitude: 35.0351798),
            ]),
        StationHall(
            image: "hamifrats-cable",
            door: Door(entrance: 772, coordinate: CLLocationCoordinate2D(latitude: 32.793211, longitude: 35.033218), label: .aboveRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.7933497, longitude: 35.0326505),
                CLLocationCoordinate2D(latitude: 32.7935892, longitude: 35.0330559),
                CLLocationCoordinate2D(latitude: 32.7930662, longitude: 35.0334899),
                CLLocationCoordinate2D(latitude: 32.7928266, longitude: 35.0330845),
            ]),
        StationHall(
            image: "hamifrats-emek",
            corners: [
                CLLocationCoordinate2D(latitude: 32.7933028, longitude: 35.0323015),
                CLLocationCoordinate2D(latitude: 32.7942139, longitude: 35.0338437),
                CLLocationCoordinate2D(latitude: 32.7931613, longitude: 35.0347171),
                CLLocationCoordinate2D(latitude: 32.7922501, longitude: 35.033175),
            ]),
        StationHall(
            image: "hamifrats-main",
            door: Door(entrance: 740, coordinate: CLLocationCoordinate2D(latitude: 32.793093, longitude: 35.035254), label: .belowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.7933096, longitude: 35.034423),
                CLLocationCoordinate2D(latitude: 32.7937196, longitude: 35.0351169),
                CLLocationCoordinate2D(latitude: 32.793047, longitude: 35.0356751),
                CLLocationCoordinate2D(latitude: 32.792637, longitude: 35.0349812),
            ]),
        StationHall(
            image: "hamifrats-mall",
            door: Door(entrance: 769, coordinate: CLLocationCoordinate2D(latitude: 32.793695, longitude: 35.037203), label: .lowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.7938867, longitude: 35.0368421),
                CLLocationCoordinate2D(latitude: 32.7940107, longitude: 35.037052),
                CLLocationCoordinate2D(latitude: 32.7936424, longitude: 35.0373576),
                CLLocationCoordinate2D(latitude: 32.7935184, longitude: 35.0371477),
            ]),
    ]

    /// Hutzot HaMifrats' only one.
    static let hutzotHaMifrats = [
        StationHall(
            image: "hutzot-station",
            door: Door(entrance: 659, coordinate: CLLocationCoordinate2D(latitude: 32.80933, longitude: 35.054491), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.8092576, longitude: 35.0537509),
                CLLocationCoordinate2D(latitude: 32.8100383, longitude: 35.0542852),
                CLLocationCoordinate2D(latitude: 32.8097111, longitude: 35.054957),
                CLLocationCoordinate2D(latitude: 32.8089304, longitude: 35.0544227),
            ]),
    ]

    /// Tel Aviv HaHagana's only one.
    static let haHagana = [
        StationHall(
            image: "hahagana",
            door: Door(entrance: 643, coordinate: CLLocationCoordinate2D(latitude: 32.054307, longitude: 34.784811), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.0530098, longitude: 34.784646),
                CLLocationCoordinate2D(latitude: 32.0535369, longitude: 34.7837611),
                CLLocationCoordinate2D(latitude: 32.054582, longitude: 34.7846213),
                CLLocationCoordinate2D(latitude: 32.0540549, longitude: 34.7855061),
            ]),
    ]

    /// Jerusalem Yitzhak Navon's: the hall, and the roofs over the eastern way down.
    static let navon = [
        StationHall(
            image: "navon-hall",
            door: Door(entrance: 669, coordinate: CLLocationCoordinate2D(latitude: 31.788333, longitude: 35.202439), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 31.7876953, longitude: 35.2021246),
                CLLocationCoordinate2D(latitude: 31.7882966, longitude: 35.2018681),
                CLLocationCoordinate2D(latitude: 31.7885887, longitude: 35.2028088),
                CLLocationCoordinate2D(latitude: 31.7879874, longitude: 35.2030653),
            ]),
        StationHall(
            image: "navon-east",
            door: Door(entrance: 782, coordinate: CLLocationCoordinate2D(latitude: 31.787949, longitude: 35.203105), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 31.7878569, longitude: 35.2029401),
                CLLocationCoordinate2D(latitude: 31.7881694, longitude: 35.2028068),
                CLLocationCoordinate2D(latitude: 31.7882713, longitude: 35.203135),
                CLLocationCoordinate2D(latitude: 31.7879588, longitude: 35.2032683),
            ]),
    ]

    /// Bet Yehoshua's: the platforms, the village's hall, and the one by the car park. Israel Railways has each entrance on the other's
    /// side of the tracks. Both are entered from the north, behind the halls as they are seen, so the marks are just outside the doors.
    static let betYehoshua = [
        StationHall(
            image: "yehoshua-tracks",
            corners: [
                CLLocationCoordinate2D(latitude: 32.262671, longitude: 34.8595867),
                CLLocationCoordinate2D(latitude: 32.2629822, longitude: 34.860373),
                CLLocationCoordinate2D(latitude: 32.2622286, longitude: 34.860787),
                CLLocationCoordinate2D(latitude: 32.2619174, longitude: 34.8600007),
            ]),
        StationHall(
            image: "yehoshua-east",
            door: Door(entrance: 602, coordinate: CLLocationCoordinate2D(latitude: 32.262489, longitude: 34.860370), label: .aboveAndRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.2625762, longitude: 34.8600192),
                CLLocationCoordinate2D(latitude: 32.262714, longitude: 34.8603673),
                CLLocationCoordinate2D(latitude: 32.2623054, longitude: 34.8605918),
                CLLocationCoordinate2D(latitude: 32.2621676, longitude: 34.8602437),
            ]),
        StationHall(
            image: "yehoshua-west",
            door: Door(entrance: 603, coordinate: CLLocationCoordinate2D(latitude: 32.262613, longitude: 34.860056), label: .aboveLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.2626269, longitude: 34.8597781),
                CLLocationCoordinate2D(latitude: 32.262772, longitude: 34.8601445),
                CLLocationCoordinate2D(latitude: 32.2624129, longitude: 34.8603417),
                CLLocationCoordinate2D(latitude: 32.2622679, longitude: 34.8599753),
            ]),
    ]

    /// Netanya's: the platforms with the bridge between them, the hall by the bus stops, and the one across the tracks with the rest of the
    /// bridge, which is only its way in. Israel Railways has the entrances some 15 and 20 meters to the north. Both are behind their roofs as
    /// they are seen, so the marks are just outside the doors.
    static let netanya = [
        StationHall(
            image: "netanya-tracks",
            corners: [
                CLLocationCoordinate2D(latitude: 32.3203449, longitude: 34.8687865),
                CLLocationCoordinate2D(latitude: 32.3205007, longitude: 34.869472),
                CLLocationCoordinate2D(latitude: 32.3194542, longitude: 34.8698025),
                CLLocationCoordinate2D(latitude: 32.3192984, longitude: 34.8691171),
            ]),
        StationHall(
            image: "netanya-west",
            door: Door(entrance: 610, coordinate: CLLocationCoordinate2D(latitude: 32.319920, longitude: 34.868916), label: .high),
            corners: [
                CLLocationCoordinate2D(latitude: 32.3202563, longitude: 34.868742),
                CLLocationCoordinate2D(latitude: 32.3203537, longitude: 34.8691704),
                CLLocationCoordinate2D(latitude: 32.3197323, longitude: 34.8693666),
                CLLocationCoordinate2D(latitude: 32.3196349, longitude: 34.8689383),
            ]),
        StationHall(
            image: "netanya-east",
            door: Door(entrance: 609, coordinate: CLLocationCoordinate2D(latitude: 32.319861, longitude: 34.869787), label: .above),
            corners: [
                CLLocationCoordinate2D(latitude: 32.3198906, longitude: 34.8691855),
                CLLocationCoordinate2D(latitude: 32.3200316, longitude: 34.869806),
                CLLocationCoordinate2D(latitude: 32.319453, longitude: 34.8699888),
                CLLocationCoordinate2D(latitude: 32.319312, longitude: 34.8693683),
            ]),
    ]

    /// Netanya Sapir's: the hall on the street, and the bridge from it to the platforms it is the only way in to. Israel Railways has the
    /// entrance some 10 meters to the north, at the corner of its roof.
    static let netanyaSapir = [
        StationHall(
            image: "netanyasapir-station",
            door: Door(entrance: 611, coordinate: CLLocationCoordinate2D(latitude: 32.279664, longitude: 34.864649), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.2803226, longitude: 34.865783),
                CLLocationCoordinate2D(latitude: 32.2794292, longitude: 34.8662739),
                CLLocationCoordinate2D(latitude: 32.2788541, longitude: 34.8648208),
                CLLocationCoordinate2D(latitude: 32.2797476, longitude: 34.8643299),
            ])
    ]

    /// Hadera West's: the hall with the rolled roofs behind it, and the platforms it is the only way in to. Israel Railways has the entrance
    /// some 25 meters to the south-west, past the way out.
    static let haderaWest = [
        StationHall(
            image: "haderawest-station",
            door: Door(entrance: 657, coordinate: CLLocationCoordinate2D(latitude: 32.438131, longitude: 34.899474), label: .belowRight),
            corners: [
                CLLocationCoordinate2D(latitude: 32.4387625, longitude: 34.898435),
                CLLocationCoordinate2D(latitude: 32.4388754, longitude: 34.8999595),
                CLLocationCoordinate2D(latitude: 32.4379101, longitude: 34.9000592),
                CLLocationCoordinate2D(latitude: 32.4377972, longitude: 34.8985347),
            ])
    ]

    /// Hadera East's: the hall and the platforms it is the only way in to, by a subway. Israel Railways has the entrance some 100 meters to
    /// the south-east, on the platforms.
    static let haderaEast = [
        StationHall(
            image: "haderaeast-station",
            door: Door(entrance: 779, coordinate: CLLocationCoordinate2D(latitude: 32.444403, longitude: 34.95042), label: .belowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.4456265, longitude: 34.9500727),
                CLLocationCoordinate2D(latitude: 32.4455274, longitude: 34.95141),
                CLLocationCoordinate2D(latitude: 32.4438843, longitude: 34.9512403),
                CLLocationCoordinate2D(latitude: 32.4439834, longitude: 34.949903),
            ])
    ]

    /// Herzliya's: the round hall across the motorway from its platforms, and what it is the only way in to. The stairs to the footbridge
    /// only lead out. Israel Railways has the entrance at the north of the hall, and it is at the south-east.
    static let herzliya = [
        StationHall(
            image: "herzliya-station",
            door: Door(entrance: 656, coordinate: CLLocationCoordinate2D(latitude: 32.163669, longitude: 34.818517), label: .belowLeft),
            corners: [
                CLLocationCoordinate2D(latitude: 32.1650593, longitude: 34.8165401),
                CLLocationCoordinate2D(latitude: 32.1655367, longitude: 34.8186368),
                CLLocationCoordinate2D(latitude: 32.1635883, longitude: 34.8192512),
                CLLocationCoordinate2D(latitude: 32.1631109, longitude: 34.8171545),
            ])
    ]
}

/// A map turned and tilted to a station's halls, close enough for them and its other entrances to fill a part of it
struct StationHallsView {
    private let model: StationModel
    private let view: TiltedView

    /// - Parameters:
    ///   - room: what of the map nothing covers
    ///   - size: all of the map's
    ///   - language: the labels'
    init?(of model: StationModel?, in room: CGRect, of size: CGSize, language: AppLanguage) {
        guard let model else { return nil }
        let doors = model.halls.compactMap(\.door) + [model.outlying].compactMap(\.self)
        let room = CGRect(x: room.minX + 24, y: room.minY + 6, width: room.width - 48, height: room.height - 12)
        func view(margin: CGFloat) -> TiltedView? {
            let marks = model.outline.map { TiltedView.Mark($0 * model.view, above: 12, below: 24) }
                + doors.map { $0.label.mark(at: model.place($0.coordinate), in: language, widest: model.widestLabel, margin: margin) }
            return TiltedView(fitting: marks, in: room, of: size, heading: model.heading, pitch: StationModel.hallsPitch)
        }
        // Two labels may be too wide for a narrow map from any distance: then only their height counts
        guard room.width > 60, room.height > 60, let view = view(margin: 16) ?? view(margin: .infinity) else { return nil }
        self.model = model
        self.view = view
    }

    /// - Parameters:
    ///   - clear: what of the map its safe area leaves, in whose middle MapKit has its camera's center
    ///   - farther: how much farther away than that; MapKit doesn't move for a camera equal to the one it has
    func camera(clear: CGRect, farther: Double = 1) -> MapCamera {
        MapCamera(
            centerCoordinate: model.coordinate(view.place(at: CGPoint(x: clear.midX, y: clear.midY)) ?? view.center),
            distance: view.distance * farther, heading: view.heading, pitch: view.pitch)
    }

    /// The same to the eye
    func isAbout(_ other: StationHallsView) -> Bool {
        let off = view.center - other.view.center
        return model.stationId == other.model.stationId && abs(view.distance / other.view.distance - 1) < 0.01
            && (off * off).sum().squareRoot() < view.distance / 100
    }
}

extension MapCamera {
    /// The same to the eye
    func isAbout(_ other: MapCamera) -> Bool {
        abs(distance / other.distance - 1) < 0.01 && abs((heading - other.heading).remainder(dividingBy: 360)) < 1
            && abs(pitch - other.pitch) < 1
            && MKMapPoint(centerCoordinate).distance(to: MKMapPoint(other.centerCoordinate)) < other.distance / 100
    }
}

/// How a map is seen, for the buildings on it to keep to their footprint as it moves, and what they are to show
@MainActor @Observable final class StationModelCamera {
    /// Where the ground around a station is on screen, from its middle. The map has the middle itself in its place.
    fileprivate struct Ground {
        private let perspective: Perspective
        private let middle: CGPoint

        /// - Parameter corners: where those of a part of the ground are on screen
        init?(_ area: CGRect, at corners: [CGPoint]) {
            guard let perspective = Perspective(area, to: corners) else { return nil }
            self.perspective = perspective
            middle = perspective.point(.zero)
        }

        func point(_ place: SIMD2<Double>) -> CGPoint {
            let point = perspective.point(CGPoint(x: place.x, y: place.y))
            return CGPoint(x: point.x - middle.x, y: point.y - middle.y)
        }
    }

    /// By station, as the map says it is. Read by the buildings alone: a map has no business drawing itself again with its every move.
    private var grounds: [String: Ground] = [:]
    /// The map moved a moment ago and may still be gliding to where it was sent
    fileprivate private(set) var isFollowing = false
    @ObservationIgnored private var lastMove = ContinuousClock.now
    @ObservationIgnored fileprivate let anchors = MapAnchors<StationModel.Anchor.ID>()
    /// The stations whose buildings are large enough to be their mark
    private(set) var standing = Set<String>()
    /// Of the station the map is on, when it has a model
    var entrances: [EntranceMark] = []

    @ObservationIgnored private var current: MapCamera?
    /// What is left of the way to where the map was sent, once it is close
    @ObservationIgnored private var rest: (camera: MapCamera, go: (MapCameraPosition) -> Void)?
    @ObservationIgnored private var leaving: Task<Void, Never>?

    /// Sends the map to a station's halls, or away from them. MapKit straightens one that leans more than it may from far away, and is
    /// done with it only once the map is where it was going: so it goes leaning that much and leans the rest of the way when it is
    /// there, and straightens up before it leaves.
    /// - Parameter go: puts the map somewhere, unless a finger has taken it when it isn't the first time
    func send(to goal: MapCameraPosition, go: @escaping (_ next: MapCameraPosition, _ isFirst: Bool) -> Void) {
        leaving?.cancel()
        leaving = nil
        rest = nil
        guard let current else { return go(goal, true) }
        let (leans, isLeaning) = ((goal.camera?.pitch ?? 0) > StationModel.leastPitch + 1, current.pitch > StationModel.leastPitch + 1)
        if var camera = goal.camera {
            guard leans, !isLeaning else { return go(goal, true) }
            rest = (camera, { go($0, false) })
            camera.pitch = StationModel.leastPitch
            go(.camera(camera), true)
        } else {
            guard isLeaning else { return go(goal, true) }
            var upright = current
            upright.pitch = 0
            go(.camera(upright), true)
            leaving = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { go(goal, false) }
            }
        }
    }

    /// It has farther to go than where it was last put
    var isUnderway: Bool { rest != nil || leaving != nil }

    /// - Parameter proxy: only good for the call it comes with
    func moved(to camera: MapCamera, proxy: MapProxy) {
        current = camera
        if let rest, abs(camera.distance / rest.camera.distance - 1) < 0.01 {
            self.rest = nil
            Task { rest.go(.camera(rest.camera)) }
        }
        var standing = Set<String>()
        for model in StationModel.all where model.isFaced(by: camera) && model.isHere {
            guard let ground = Self.ground(of: model, on: proxy) else {
                // Up close a part of the ground around it is behind the camera, and the map can't say where. Its own views still do.
                if camera.distance < 1000, self.standing.contains(model.stationId) { standing.insert(model.stationId) }
                continue
            }
            // Across the view, which a tilt doesn't foreshorten
            let turn = camera.heading * .pi / 180
            let across = ground.point(SIMD2(cos(turn), -sin(turn)) * 50)
            guard model.stands(metersPerPoint: 50 / max(hypot(across.x, across.y), 0.001)) else { continue }
            standing.insert(model.stationId)
            grounds[model.stationId] = ground
        }
        if standing != self.standing { self.standing = standing }
        if !standing.isEmpty { follow() }
    }

    private func follow() {
        lastMove = .now
        guard !isFollowing else { return }
        isFollowing = true
        Task {
            while case let rest = lastMove + .seconds(1.5), rest > .now { try? await Task.sleep(until: rest) }
            isFollowing = false
        }
    }

    /// Where the map is showing the ground this frame, by its own views there. What it says is of the camera it is about to draw, a
    /// frame ahead of the picture on screen: buildings placed by that shake against the map as it zooms.
    fileprivate func ground(of model: StationModel) -> Ground? {
        // Read also when it isn't needed: the first frame of a move comes with the map's word of it
        let said = grounds[model.stationId]
        let shown = Dictionary(
            StationModel.Anchor.spots.compactMap { spot in
                anchors.point(of: .init(stationId: model.stationId, spot: spot)).map { (spot, $0) }
            }, uniquingKeysWith: { $1 })
        for area in StationModel.Anchor.areas {
            let corners = area.compactMap { shown[$0] }
            guard corners.count == 4 else { continue }
            let (from, to) = (area[0].place(in: model), area[2].place(in: model))
            if let ground = Ground(CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y), at: corners) { return ground }
        }
        return said
    }

    private static func ground(of model: StationModel, on proxy: MapProxy) -> Ground? {
        let area = CGRect(x: -100, y: -100, width: 200, height: 200)
        let corners = [SIMD2<Double>(-100, -100), [100, -100], [100, 100], [-100, 100]].compactMap {
            proxy.convert(model.coordinate($0), to: .global)
        }
        // Too far away to tell the corners apart, or behind the camera
        return Ground(area, at: corners)
    }
}

extension StationModel {
    /// A place around the buildings where the map has a view of its own, which it moves along with its picture
    fileprivate struct Anchor: Identifiable {
        /// Up to `reach` steps from the middle, to the east and to the north
        struct Spot: Hashable {
            let east: Int
            let north: Int

            static let reach = 2

            /// In meters, the last step as far out as the buildings are
            func place(in model: StationModel) -> SIMD2<Double> { SIMD2(Double(east), Double(north)) * model.length / 2 / Double(Self.reach) }
        }

        struct ID: Hashable {
            let stationId: String
            let spot: Spot
        }

        let id: ID
        let coordinate: CLLocationCoordinate2D

        static let spots: [Spot] = {
            let steps = -Spot.reach...Spot.reach
            return steps.flatMap { east in steps.map { Spot(east: east, north: $0) } }
        }()

        /// Rectangles of them by their corners, the largest first: up close the map has only the ones it shows and some around them
        static let areas: [[Spot]] = {
            let steps = -Spot.reach...Spot.reach
            let sides = steps.flatMap { from in steps.filter { $0 > from }.map { from...$0 } }
            let areas = sides.flatMap { x in sides.map { (x: x, y: $0) } }
            return areas.sorted { $0.x.count * $0.y.count > $1.x.count * $1.y.count }.map { area in
                [
                    Spot(east: area.x.lowerBound, north: area.y.lowerBound), Spot(east: area.x.upperBound, north: area.y.lowerBound),
                    Spot(east: area.x.upperBound, north: area.y.upperBound), Spot(east: area.x.lowerBound, north: area.y.upperBound),
                ]
            }
        }()
    }

    fileprivate var anchors: [Anchor] {
        Anchor.spots.map { Anchor(id: .init(stationId: stationId, spot: $0), coordinate: coordinate($0.place(in: self))) }
    }
}

/// A station's buildings, with its entrances on them or its name under them
struct StationModelMark: MapContent {
    let model: StationModel
    let name: String
    let camera: StationModelCamera

    var body: some MapContent {
        ForEach(model.anchors) { anchor in
            Annotation("", coordinate: anchor.coordinate, anchor: .center) {
                MapAnchorView(id: anchor.id, coordinate: anchor.coordinate, anchors: camera.anchors).frame(width: 2, height: 2)
            }
            .annotationTitles(.hidden)
        }
        Annotation("", coordinate: model.center, anchor: .center) {
            StationModelView(model: model, name: name, camera: camera)
        }
        .annotationTitles(.hidden)
    }
}

private struct StationModelView: View {
    let model: StationModel
    let name: String
    let camera: StationModelCamera
    @Environment(\.colorScheme) private var colorScheme
    @State private var isShown = false

    var body: some View {
        // For every frame while the map moves: it says where it is going, not when it is there
        TimelineView(.animation(paused: !camera.isFollowing)) { _ in buildings }
            // Its own title is left where it was by the map as the buildings grow, and what is drawn is mostly beyond the frame
            .frame(width: 1, height: 1)
            .environment(\.layoutDirection, .leftToRight)
            .opacity(isShown ? 1 : 0)
            .onAppear { withAnimation(.easeOut(duration: 0.3)) { isShown = true } }
            // The map reads the touches itself, by the nearest station
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var buildings: some View {
        ZStack {
            if let ground = camera.ground(of: model) {
                let entrances = camera.entrances
                // The farther one first, which the nearer one stands before
                ForEach(model.halls) { hall in
                    GroundPicture(
                        image: hall.image(isClosed: hall.isClosed(entrances)),
                        corners: hall.corners.map { ground.point(model.place($0)) })
                }
                ForEach(entrances) { mark in
                    EntranceDoor(badge: mark.badge).offset(offset(of: mark, on: ground))
                }
                ForEach(entrances) { mark in
                    EntranceLabel(mark: mark, side: side(of: mark), widest: model.widestLabel).offset(offset(of: mark, on: ground))
                }
                if entrances.isEmpty {
                    stationName.offset(y: model.outline.map { ground.point($0).y }.max() ?? 0)
                }
            }
        }
        .frame(width: 1, height: 1)
    }

    private var stationName: some View {
        let halo: Color = colorScheme == .dark ? .black : .white
        return Text(name)
            .font(.caption.weight(.semibold))
            .shadow(color: halo, radius: 1.5)
            .shadow(color: halo, radius: 1.5)
            .fixedSize()
            .dynamicTypeSize(.large)
            .alignmentGuide(VerticalAlignment.center) { $0[.top] - 4 }
    }

    private func offset(of mark: EntranceMark, on ground: StationModelCamera.Ground) -> CGSize {
        let point = ground.point(model.place(model.door(of: mark)?.coordinate ?? mark.coordinate))
        return CGSize(width: point.x, height: point.y)
    }

    private func side(of mark: EntranceMark) -> EntranceLabel.Side { model.door(of: mark)?.label ?? .above }
}

/// A picture that lies on the ground, by where its corners are on screen from the middle of the view it is in
private struct GroundPicture: View {
    let image: String
    /// Top left, top right, bottom right, bottom left
    let corners: [CGPoint]
    @Environment(\.colorScheme) private var colorScheme

    /// Decoded, as they are drawn again with every move of the map
    private static let decoded = NSCache<NSURL, UIImage>()

    /// By day or, on a dark map, with its lights on
    nonisolated static func name(_ image: String, isDark: Bool) -> String { isDark ? image + "-night" : image }

    private var picture: UIImage? {
        guard let file = StationPictures.shared.current[Self.name(image, isDark: colorScheme == .dark)] else { return nil }
        if let picture = Self.decoded.object(forKey: file as NSURL) { return picture }
        guard let picture = UIImage(contentsOfFile: file.path)?.preparingForDisplay() else { return nil }
        Self.decoded.setObject(picture, forKey: file as NSURL)
        return picture
    }

    var body: some View {
        // About as large as it comes out, for as little as possible to be scaled by the projection, which does it coarsely
        let size = CGSize(
            width: max(1, hypot(corners[1].x - corners[0].x, corners[1].y - corners[0].y), hypot(corners[2].x - corners[3].x, corners[2].y - corners[3].y)),
            height: max(1, hypot(corners[3].x - corners[0].x, corners[3].y - corners[0].y), hypot(corners[2].x - corners[1].x, corners[2].y - corners[1].y)))
        let local = corners.map { CGPoint(x: $0.x + size.width / 2, y: $0.y + size.height / 2) }
        if let perspective = Perspective(CGRect(origin: .zero, size: size), to: local), let picture {
            Image(uiImage: picture)
                .resizable()
                .interpolation(.high)
                .frame(width: size.width, height: size.height)
                .projectionEffect(ProjectionTransform(perspective))
        }
    }
}

extension ProjectionTransform {
    fileprivate init(_ perspective: Perspective) {
        self.init()
        (m11, m21, m31) = (perspective.a, perspective.b, perspective.c)
        (m12, m22, m32) = (perspective.d, perspective.e, perspective.f)
        (m13, m23, m33) = (perspective.g, perspective.h, 1)
    }
}
