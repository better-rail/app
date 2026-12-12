import SwiftUI

struct LeadingView: View {
    var vm: ActivityViewModel

    private var isWaiting: Bool { vm.status == .waitForTrain || vm.status == .inExchange }

    var nextStationLabel: LocalizedStringKey {
        isWaiting ? "headed to" : "next station"
    }

    var nextStation: String {
        isWaiting ? vm.destinationStationName : vm.nextStop
    }

    var body: some View {
        VStack(alignment: .leading) {
            Spacer()
            Text(nextStationLabel).font(.caption2)
            Text(nextStation).heavyWide()
        }
    }
}
