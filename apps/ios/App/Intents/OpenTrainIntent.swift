import AppIntents
import BetterRailKit
import SwiftUI

/// Opens a train's page; also what Siri runs when a train in its answer is tapped
@available(iOS 27.3, *)
@AppIntent(.tool)
struct OpenTrainIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Train in Better Rail"
    static let description = IntentDescription(
        "Opens a train's page in Better Rail, with its stops, platforms and live delays.",
        searchKeywords: ["show train", "open train", "train details", "stops"]
    )
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Train", description: "The train to open, from the Get Train Times tool")
    var target: TrainTripEntity

    @Dependency private var environment: AppEnvironment

    init() {}

    init(_ trip: TrainTripEntity) {
        target = trip
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        environment.navigationParams.routeDetails = RouteDetailsParams(
            route: target.route, originId: target.origin.id, destinationId: target.destination.id
        )
        environment.router.open(.routeDetails)
        return .result()
    }
}

/// Siri's card for the next trains; each row opens its train in the app
@available(iOS 27.3, *)
struct TrainTimesSnippet: View {
    let trips: [TrainTripEntity]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let first = trips.first {
                Text(verbatim: "\(first.origin.name) → \(first.destination.name)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ForEach(trips.prefix(3), id: \.id) { trip in
                Button(intent: OpenTrainIntent(trip)) {
                    row(trip)
                }
                .buttonStyle(.plain)
            }
        }
        .padding()
    }

    private func row(_ trip: TrainTripEntity) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: ClockFormat.time(trip.departure, use12Hour: false))
                .font(.title3.weight(.semibold).monospacedDigit())
                .strikethrough(trip.isCancelled)
            Image(systemName: "arrow.forward").font(.caption).foregroundStyle(.secondary)
            Text(verbatim: ClockFormat.time(trip.arrival, use12Hour: false))
                .font(.title3.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if trip.platform > 0 { Text("Platform \(trip.platform)").font(.footnote) }
                if trip.delayMinutes > 0 {
                    Text("\(trip.delayMinutes) min late").font(.footnote.weight(.medium)).foregroundStyle(.red)
                }
            }
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}
