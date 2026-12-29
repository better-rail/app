import Foundation

/// A train model the app has a picture of, drawn on the row of the station the rider boards it at. The Android app's is
/// `data/routes/TrainModel.kt`.
public enum TrainModel: Sendable, Hashable, CaseIterable {
    /// Siemens Desiro HC, Israel Railways' only electric multiple unit, in sets of four and six cars
    case desiroHC
    /// Bombardier and Alstom's double-deck coaches, with a driving cab at one end and a locomotive at the other
    case doubleDeck
    /// Siemens' single-deck Viaggio Light coaches, run the same way
    case singleDeck
}

/// The cars of the models, by how they look.
public enum CarShape: Sendable, Hashable, CaseIterable {
    /// A Desiro HC's single-deck cab car
    case desiroCab
    /// A Desiro HC's double-deck car
    case desiroMiddle
    /// A double-deck train's car with the driving cab
    case cabCar
    case coach
    case accessibleCoach
    case bicycleCoach
    /// A single-deck train's car with the driving cab
    case singleDeckCab
    case singleDeckCoach
    // The locomotives: Bombardier's electric, and the diesels of Alstom and Vossloh
    case traxx
    case jt42bw
    case euro3200
    case euro4000

    /// In metres
    public var length: Double {
        switch self {
        case .desiroCab: 25.9
        case .desiroMiddle: 25.2
        case .cabCar: 26.66
        case .coach, .accessibleCoach, .bicycleCoach: 26.4
        case .singleDeckCab: 25.6
        case .singleDeckCoach: 26.1
        case .traxx: 17.74
        case .jt42bw: 19.9
        case .euro3200: 20.18
        case .euro4000: 21.78
        }
    }

    public var isSingleDeck: Bool { self == .desiroCab || self == .singleDeckCab || self == .singleDeckCoach }

    /// By how far a locomotive's buffers stick out, in metres
    fileprivate var gapToCoaches: Double {
        switch self {
        case .jt42bw: 0.45
        case .euro3200: 0.59
        case .euro4000: 0.8
        default: 0.78
        }
    }
}

/// A car on the train's picture.
public struct TrainCar: Sendable, Hashable {
    /// Nil for a locomotive, as the rail API doesn't list it with the cars
    public var wagon: Wagon?
    public var shape: CarShape
    /// It faces back: its cab does, or the one its train is driven from at the other end
    public var turned: Bool
    /// Metres behind the train's front
    public var start: Double

    public var center: Double { start + shape.length / 2 }
    public var cabAhead: Bool { wagon == nil || hasCab && !turned }
    public var cabBehind: Bool { wagon == nil || hasCab && turned }
    private var hasCab: Bool { shape == .desiroCab || shape == .cabCar || shape == .singleDeckCab }
}

extension Train {
    /// Nil until the rail API lists the train's cars, usually in the hours before it leaves, and for other models
    public var model: TrainModel? {
        let wagons = visaWagonData?.wagons ?? []
        // Once in a while it lists the cars of two trains together, and there's no telling which one comes
        guard Set(wagons.map(\.position)).count == wagons.count else { return nil }
        switch wagons.first?.type {
        case "EMU": return .desiroHC
        case "DD": return .doubleDeck
        // There's no picture of the coaches without a place for wheelchairs, not seen in service lately
        case "SIM": return wagons.allSatisfy { $0.driving || $0.handicapped } ? .singleDeck : nil
        default: return nil
        }
    }

    /// The train's cars from the front, on their places; none for a train without a `model`
    public var cars: [TrainCar] {
        let wagons = (visaWagonData?.wagons ?? []).sorted { $0.position < $1.position }
        switch model {
        case .desiroHC:
            return Self.desiroCars(wagons)
        case .doubleDeck:
            return Self.pushPullCars(wagons, locomotive: locomotive, gap: 0.4, cab: .cabCar) {
                $0.bicycle ? .bicycleCoach : $0.handicapped ? .accessibleCoach : .coach
            }
        case .singleDeck:
            return Self.pushPullCars(wagons, locomotive: locomotive, gap: 0.3, cab: .singleDeckCab) { _ in .singleDeckCoach }
        case nil:
            return []
        }
    }

    /// Nil when the rail API doesn't say, and for a class there's no picture of
    private var locomotive: CarShape? {
        switch visaWagonData?.locomotive {
        case "KT09": .jt42bw
        case "KT12": .euro4000
        case "KT14": .euro3200
        case "KT20": .traxx
        default: nil
        }
    }

    /// A long train is two sets of four or six cars, coupled nose to nose with no way through between them
    private static func desiroCars(_ wagons: [Wagon]) -> [TrainCar] {
        // Rides stored by earlier versions don't say which cars have a cab
        var cabs = Set(wagons.filter(\.driving).map(\.position))
        if cabs.isEmpty { cabs = Set([wagons.first, wagons.last].compactMap { $0?.position }) }
        var inSet = false
        var cars: [TrainCar] = []
        for wagon in wagons {
            let isCab = cabs.contains(wagon.position)
            let turned = isCab && inSet
            if isCab { inSet.toggle() }
            // Bellows join a set's cars, couplers the sets
            cars.couple(wagon, isCab ? .desiroCab : .desiroMiddle, turned: turned, gap: cars.last?.turned == true ? 1.28 : 0.8)
        }
        return cars
    }

    /// The driving cab leads the train one way, and the locomotive at the other end leads it back
    private static func pushPullCars(
        _ wagons: [Wagon], locomotive: CarShape?, gap: Double, cab: CarShape, coach: (Wagon) -> CarShape
    ) -> [TrainCar] {
        guard let first = wagons.first, let last = wagons.last else { return [] }
        // Rides stored by earlier versions don't say which car has the cab, but bicycles go at the other end
        let driven = (wagons.first(where: \.driving) ?? (first.bicycle ? last : first)).position
        let turned = driven != first.position
        var cars: [TrainCar] = []
        if turned, let locomotive { cars.couple(nil, locomotive, turned: false, gap: 0) }
        for wagon in wagons {
            let gap = cars.last?.wagon == nil ? locomotive?.gapToCoaches ?? 0 : gap
            cars.couple(wagon, wagon.position == driven || wagon.driving ? cab : coach(wagon), turned: turned, gap: gap)
        }
        if !turned, let locomotive { cars.couple(nil, locomotive, turned: true, gap: locomotive.gapToCoaches) }
        return cars
    }
}

extension [TrainCar] {
    /// Puts a car behind the last one
    fileprivate mutating func couple(_ wagon: Wagon?, _ shape: CarShape, turned: Bool, gap: Double) {
        let start = last.map { $0.start + $0.shape.length + gap } ?? 0
        append(TrainCar(wagon: wagon, shape: shape, turned: turned, start: start))
    }
}
