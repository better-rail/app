import Foundation
import Testing

@testable import BetterRailKit

/// The Android app's are `TrainModelTest`
struct TrainModelTests {
    private func train(_ type: String?, _ wagons: [Wagon]?, locomotive: String? = nil) -> Train {
        var train = RideFixture.train(1, 3, 5, run: [])
        train.visaWagonData = wagons.map { wagons in
            VisaWagonData(
                trainType: locomotive,
                wagons: wagons.map {
                    var wagon = $0
                    wagon.type = type
                    return wagon
                })
        }
        return train
    }

    /// Its cars from the front, with `<` on those that face back
    private func shapes(_ train: Train) -> String {
        train.cars.map { "\($0.shape)\($0.turned ? "<" : "")" }.joined(separator: " ")
    }

    private func wagons(cabs: Int..., count: Int) -> [Wagon] {
        (1...count).map { Wagon(id: $0, position: $0, driving: cabs.contains($0)) }
    }

    /// A letter for each car: `C` with the cab, `P` plain, `A` accessible and `B` for bicycles
    private func pushPull(_ cars: String) -> [Wagon] {
        cars.enumerated().map { index, car in
            Wagon(id: index, position: index + 1, handicapped: car == "A", bicycle: car == "B", driving: car == "C")
        }
    }

    private func isClose(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 0.001 } ?? false }

    @Test func theModelIsTheCarsType() {
        #expect(train("EMU", wagons(cabs: 1, 4, count: 4)).model == .desiroHC)
        #expect(train("DD", pushPull("CPB")).model == .doubleDeck)
        #expect(train("SIM", pushPull("CA")).model == .singleDeck)
        for type in ["IC3", nil] { #expect(train(type, pushPull("CPB")).model == nil) }
    }

    @Test func twoTrainsListedTogetherHaveNoModel() {
        let both = train("DD", pushPull("CPAB") + pushPull("CPPB"))
        #expect(both.model == nil)
        #expect(both.cars.isEmpty)
    }

    @Test func aTrainWithoutItsCarsHasNone() {
        for wagons in [nil, []] as [[Wagon]?] {
            #expect(train("EMU", wagons).model == nil)
            #expect(train("EMU", wagons).cars.isEmpty)
        }
    }

    @Test func aSetHasACabCarAtEachEnd() {
        #expect(
            shapes(train("EMU", wagons(cabs: 1, 6, count: 6)))
                == "desiroCab desiroMiddle desiroMiddle desiroMiddle desiroMiddle desiroCab<")
    }

    @Test func twoSetsAreCoupledNoseToNose() {
        let train = train("EMU", wagons(cabs: 1, 4, 5, 10, count: 10).shuffled())
        #expect(
            shapes(train) == "desiroCab desiroMiddle desiroMiddle desiroCab< "
                + "desiroCab desiroMiddle desiroMiddle desiroMiddle desiroMiddle desiroCab<")
        #expect(train.cars.map { $0.wagon?.position } == Array(1...10))
        // Four cars and their bellows, then the couplers
        #expect(isClose(train.cars[4].start, 2 * 25.9 + 2 * 25.2 + 3 * 0.8 + 1.28))
    }

    /// Rides stored by earlier versions
    @Test func withoutCabsTheEndsHaveThem() {
        #expect(shapes(train("EMU", wagons(count: 4))) == "desiroCab desiroMiddle desiroMiddle desiroCab<")
        #expect(shapes(train("EMU", wagons(count: 1))) == "desiroCab")
    }

    @Test func theLocomotiveIsBehindATrainLedByItsCab() {
        let train = train("DD", pushPull("CPAPB").shuffled(), locomotive: "KT20")
        #expect(shapes(train) == "cabCar coach accessibleCoach coach bicycleCoach traxx<")
        #expect(train.cars.first?.start == 0)
        #expect(isClose(train.cars.last?.start, 26.66 + 4 * 26.4 + 4 * 0.4 + 0.78))
        #expect(train.cars.last?.wagon == nil)
    }

    @Test func theLocomotiveLeadsATrainWithItsCabBehind() {
        let train = train("DD", pushPull("BPAPC"), locomotive: "KT20")
        #expect(shapes(train) == "traxx bicycleCoach< coach< accessibleCoach< coach< cabCar<")
        #expect(train.cars.first?.wagon == nil)
        #expect(isClose(train.cars[1].start, 17.74 + 0.78))
        #expect(train.cars.compactMap { $0.wagon?.position } == Array(1...5))
    }

    /// Rides stored by earlier versions
    @Test func withoutItsCabADoubleDeckTrainHasItAcrossFromTheBicycles() {
        func stored(_ cars: String) -> Train {
            train(
                "DD",
                pushPull(cars).map {
                    var wagon = $0
                    wagon.driving = false
                    return wagon
                })
        }
        #expect(shapes(stored("CPB")) == "cabCar coach bicycleCoach")
        #expect(shapes(stored("BPC")) == "bicycleCoach< coach< cabCar<")
        #expect(shapes(stored("CP")) == "cabCar coach")
    }

    @Test func aDieselPullsTrainsOfBothKinds() {
        let doubleDeck = train("DD", pushPull("CPB"), locomotive: "KT09")
        #expect(shapes(doubleDeck) == "cabCar coach bicycleCoach jt42bw<")
        #expect(isClose(doubleDeck.cars.last?.start, 26.66 + 2 * 26.4 + 2 * 0.4 + 0.45))
        let singleDeck = train("SIM", pushPull("CA"), locomotive: "KT09")
        #expect(shapes(singleDeck) == "singleDeckCab singleDeckCoach jt42bw<")
        #expect(isClose(singleDeck.cars.last?.start, 25.6 + 26.1 + 0.3 + 0.45))
        #expect(
            shapes(train("SIM", pushPull("AC"), locomotive: "KT09")) == "jt42bw singleDeckCoach< singleDeckCab<")
    }

    @Test(arguments: [("KT12", CarShape.euro4000, 0.8), ("KT14", .euro3200, 0.59)])
    func theLocomotiveIsTheOneTheRailAPINames(code: String, shape: CarShape, gap: Double) {
        let behind = train("DD", pushPull("CPB"), locomotive: code).cars.last
        #expect(behind?.shape == shape)
        #expect(isClose(behind?.start, 26.66 + 2 * 26.4 + 2 * 0.4 + gap))
        let leading = train("DD", pushPull("BPC"), locomotive: code).cars
        #expect(leading.first?.shape == shape)
        #expect(isClose(leading[1].start, shape.length + gap))
    }

    /// Its cars still face the way they're driven from
    @Test(arguments: ["KT99", nil])
    func aLocomotiveWithoutAPictureIsLeftOut(locomotive: String?) {
        #expect(shapes(train("DD", pushPull("CPB"), locomotive: locomotive)) == "cabCar coach bicycleCoach")
        let led = train("DD", pushPull("BPC"), locomotive: locomotive)
        #expect(shapes(led) == "bicycleCoach< coach< cabCar<")
        #expect(led.cars.first?.start == 0)
    }

    @Test func aSingleDeckTrainWithACoachThatHasNoPictureHasNoModel() {
        #expect(train("SIM", pushPull("CPA"), locomotive: "KT09").model == nil)
    }

    /// Train 930 of 2026-12-29, as the rail API lists it
    @Test func theLocomotiveIsAtEitherEndOfTheList() throws {
        func read(front: String, back: String) throws -> VisaWagonData {
            let json = """
                {"totkr":2,"kvsgkR_MOVIL":"\(front)","kvsgkR_LAST":"\(back)","seatplaces":102,\
                "wagons":[{"krsid":1,"shurA2":1,"krsG3":"SIM","driving":true}]}
                """
            return try JSONDecoder().decode(VisaWagonData.self, from: Data(json.utf8))
        }
        #expect(try read(front: "NS91", back: "KT09").locomotive == "KT09")
        #expect(try read(front: "KT09", back: "NS91").locomotive == "KT09")
        #expect(try read(front: "NS33", back: "NS33").locomotive == nil)
        #expect(try read(front: "NS91", back: "KT09").wagons.first?.driving == true)
    }
}
