import SiriEvaluations
import Testing

struct BetterRailEvaluation: Evaluation {
    let name: String
    let dataset: SiriScenarioLoader

    func subject(from sample: SiriScenario) async throws -> SiriScenarioSubject {
        try await SiriService.run(scenario: sample)
    }

    var evaluators: Evaluators {
        SiriExpectationEvaluator()
    }

    func aggregateMetrics(using aggregator: inout MetricsAggregator) {
        Self.computeSiriMetrics(into: &aggregator)
    }
}

/// Station ids from the kit's stations.json: 3700 Tel Aviv - Savidor Center, 680 Jerusalem - Yitzhak Navon,
/// 8600 Ben Gurion Airport. The ride scenarios start and end a real Live Activity, in that order.
@Suite("Better Rail - Siri", .serialized)
struct BetterRailSiriTests {
    static let app = IntentDefinitions(bundleIdentifier: "il.co.better-rail.native")
    static let getTrainTimes = app.intents["GetTrainTimesIntent"]
    static let startRide = app.intents["StartRideIntent"]
    static let endRide = app.intents["EndRideIntent"]
    static let station = app.entities["StationEntity"]
    static let trip = app.entities["TrainTripEntity"]
    static let trainTrips = app.skills["train-trips"]

    // MARK: Train times

    static let nextTrain = SiriScenario {
        UserTurn("In Better Rail, when's the next train from Tel Aviv Savidor to Jerusalem Navon?") {
            Calls {
                getTrainTimes.expect(
                    origin: station.expectIdentifier("3700"), destination: station.expectIdentifier("680")
                )
            }
            Calls(.disallowed) { startRide }
        }
    }

    static let platform = SiriScenario {
        UserTurn("In Better Rail, which platform does the next train from Ben Gurion Airport to Savidor leave from?") {
            Calls {
                getTrainTimes.expect(
                    origin: station.expectIdentifier("8600"), destination: station.expectIdentifier("3700")
                )
            }
            Calls(.disallowed) { startRide }
        }
    }

    /// The follow-up is answered from the train Siri already has, without naming its stations again
    static let platformFollowUp = SiriScenario {
        UserTurn("In Better Rail, when's the next train from Tel Aviv Savidor to Jerusalem Navon?") {
            Calls { getTrainTimes }
        }
        UserTurn("Which platform does it leave from?") {
            Calls(.disallowed) { getTrainTimes; startRide }
            SiriResponse(.contains("platform", caseSensitive: false))
        }
    }

    static let timesEvaluation = BetterRailEvaluation(
        name: "Better Rail - Train times", dataset: SiriScenarioLoader { nextTrain; platform; platformFollowUp }
    )

    @Test("Siri gets train times between the stations asked for", .evaluates(timesEvaluation))
    func getsTrainTimes() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
        #expect(result.aggregateValue(.mean(of: .siriResponseAllPass)) == 1.0)
    }

    // MARK: Rides

    static let catchTrain = SiriScenario {
        UserTurn("I'm catching the next train from Tel Aviv Savidor to Jerusalem Navon, track it in Better Rail") {
            Loads(.required) { trainTrips }
            Calls {
                getTrainTimes.expect(
                    origin: station.expectIdentifier("3700"), destination: station.expectIdentifier("680")
                )
                startRide.expect(trip: trip)
            }
        }
    }

    /// Ends the ride `catchTrain` started
    static let stopTracking = SiriScenario {
        UserTurn("In Better Rail, stop tracking my train") {
            Calls { endRide }
            Calls(.disallowed) { startRide }
        }
    }

    static let rideEvaluation = BetterRailEvaluation(
        name: "Better Rail - Rides", dataset: SiriScenarioLoader { catchTrain; stopTracking }
    )

    @Test("Siri tracks the next train, then stops", .evaluates(rideEvaluation))
    func tracksRide() {
        let result = EvaluationContext.current.result
        #expect(result.aggregateValue(.mean(of: .intentsAllPass)) == 1.0)
        #expect(result.aggregateValue(.mean(of: .skillsLoadedAllPass)) == 1.0)
    }
}
