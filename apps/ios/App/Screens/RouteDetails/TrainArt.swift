import BetterRailKit
import SwiftUI

/// The trains' parts, by the names of their pictures on the server, all to one scale, so they line up into a whole
/// train. The Android app's is `ui/traininfo/TrainArt.kt`.
enum CarArt: String, CaseIterable {
    case desiroFront = "desiro-hc-front"
    case desiroMiddle = "desiro-hc-middle"
    case desiroRear = "desiro-hc-rear"
    /// The way through from the car ahead, over the front end of a car that `hasBellows`
    case desiroBellows = "desiro-hc-bellows"
    // The push-pull trains' sides differ, so a turned car isn't the same one from its other end
    case cabCar = "double-deck-cab"
    case cabCarTurned = "double-deck-cab-turned"
    case coach = "double-deck-coach"
    case coachTurned = "double-deck-coach-turned"
    case accessibleCoach = "double-deck-accessible"
    case accessibleCoachTurned = "double-deck-accessible-turned"
    case bicycleCoach = "double-deck-bicycle"
    case bicycleCoachTurned = "double-deck-bicycle-turned"
    case singleDeckCab = "single-deck-cab"
    case singleDeckCabTurned = "single-deck-cab-turned"
    case singleDeckCoach = "single-deck-coach"
    case singleDeckCoachTurned = "single-deck-coach-turned"
    case traxx
    case jt42bw
    case euro3200 = "euro-3200"
    case euro4000 = "euro-4000"

    /// The pictures this build draws
    static let pictures = Set(allCases.map(\.rawValue))

    /// In metres, from the top of every picture to the rails, and to its bottom
    static let top: CGFloat = 4.856
    static let height: CGFloat = 4.945

    init(_ car: TrainCar) {
        self =
            switch car.shape {
            case .desiroCab: car.turned ? .desiroRear : .desiroFront
            case .desiroMiddle: .desiroMiddle
            case .cabCar: car.turned ? .cabCarTurned : .cabCar
            case .coach: car.turned ? .coachTurned : .coach
            case .accessibleCoach: car.turned ? .accessibleCoachTurned : .accessibleCoach
            case .bicycleCoach: car.turned ? .bicycleCoachTurned : .bicycleCoach
            case .singleDeckCab: car.turned ? .singleDeckCabTurned : .singleDeckCab
            case .singleDeckCoach: car.turned ? .singleDeckCoachTurned : .singleDeckCoach
            case .traxx: .traxx
            case .jt42bw: .jt42bw
            case .euro3200: .euro3200
            case .euro4000: .euro4000
            }
    }

    var hasBellows: Bool { self == .desiroMiddle || self == .desiroRear }

    /// What the station's row has room for, in metres: the longest picture of its train, or of the double-decker for all
    /// the push-pull ones
    var cardWidth: CGFloat {
        switch self {
        case .desiroFront, .desiroMiddle, .desiroRear, .desiroBellows: 27.081
        default: 27.899
        }
    }
}

extension [TrainCar] {
    /// The parts of the cars' picture
    var art: Set<CarArt> {
        let arts = Set(map(CarArt.init))
        return arts.contains(where: \.hasBellows) ? arts.union([.desiroBellows]) : arts
    }

    /// Whether there are cars, and all of their picture is among the downloaded `pictures`
    func isIn(_ pictures: [String: TrainPicture]) -> Bool {
        !isEmpty && art.allSatisfy { pictures[$0.rawValue] != nil }
    }
}

/// The pictures' images, kept while there's memory for them
@MainActor
enum TrainImages {
    private static let cache = NSCache<NSURL, UIImage>()

    /// Only if it was read already
    static func cached(_ picture: TrainPicture) -> UIImage? {
        cache.object(forKey: picture.file as NSURL)
    }

    /// Read now if it wasn't yet
    static func image(_ picture: TrainPicture) -> UIImage? {
        if let image = cached(picture) { return image }
        let image = UIImage(contentsOfFile: picture.file.path)?.preparingForDisplay()
        if let image { cache.setObject(image, forKey: picture.file as NSURL) }
        return image
    }

    /// Read off the main thread if it wasn't yet
    static func load(_ picture: TrainPicture) async -> UIImage? {
        if let image = cached(picture) { return image }
        let image = await UIImage(contentsOfFile: picture.file.path)?.byPreparingForDisplay()
        if let image { cache.setObject(image, forKey: picture.file as NSURL) }
        return image
    }
}

/// Where a train stands: `scale` points to the metre, its front end at `front` and the rails at `rails`.
struct TrainPlace {
    var scale: CGFloat
    var front: CGFloat
    var rails: CGFloat

    func towards(_ other: TrainPlace, _ fraction: CGFloat) -> TrainPlace {
        TrainPlace(
            scale: scale + (other.scale - scale) * fraction, front: front + (other.front - front) * fraction,
            rails: rails + (other.rails - rails) * fraction)
    }

    /// The place of a train with one of its cars on a station's row, `start` metres behind its front: the car's back is
    /// at the end of `bounds`, which a car with a cab fills
    static func onCard(_ bounds: CGRect, art: CarArt, picture: TrainPicture, start: CGFloat, runsLeft: Bool) -> TrainPlace {
        let scale = bounds.width / art.cardWidth
        let back = (start - picture.ahead + picture.width) * scale
        return TrainPlace(
            scale: scale, front: runsLeft ? bounds.maxX - back : bounds.minX + back,
            rails: bounds.minY + CarArt.top * scale)
    }

    /// Where a car's picture goes, its front end `start` metres behind the train's
    func rect(of picture: TrainPicture, start: CGFloat, runsLeft: Bool) -> CGRect {
        let width = picture.width * scale
        let ahead = (start - picture.ahead) * scale
        return CGRect(
            x: runsLeft ? front + ahead : front - ahead - width, y: rails - CarArt.top * scale, width: width,
            height: CarArt.height * scale)
    }
}
