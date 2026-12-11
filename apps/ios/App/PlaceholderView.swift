import BetterRailKit
import BetterRailUI
import SwiftUI

/// Proves the generated resources load: a String Catalog entry and a station name from the kit's stations.json.
struct PlaceholderView: View {
    private let language = AppLanguage(locale: .current)

    var body: some View {
        VStack(spacing: 12) {
            Text(Localized.string("plan.title"))
                .font(.largeTitle.bold())
            switch Stations.bundled {
            case .success(let stations):
                Text(stations.name(of: 3700, in: language) ?? "—")
            case .failure(let error):
                Text(String(describing: error))
                    .foregroundStyle(.red)
            }
            Text(Localized.plural("voucher.forPassengers", count: 2))
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
