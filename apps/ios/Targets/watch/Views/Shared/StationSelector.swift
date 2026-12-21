import BetterRailKit
import SwiftUI

private let sortedStations = WatchLocale.stations.all.sorted {
  $0.name(in: WatchLocale.language) < $1.name(in: WatchLocale.language)
}

struct StationSelector: View {
  @Binding var selectedStation: Station?
  @Environment(\.dismiss) private var dismiss

  @State var searchValue = ""

  /// Every station by name, or the app's fuzzy station search (names in every language, aliases)
  var filteredStations: [Station] {
    searchValue.isEmpty ? sortedStations : StationSearch.current.search(searchValue)
  }

  var body: some View {
    List {
      ForEach(filteredStations) { station in
        HStack {
          Text(station.name(in: WatchLocale.language))
          Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture {
          selectedStation = station
          dismiss()
        }
      }
    }
    .searchable(text: $searchValue, prompt: "search")
  }
}

#Preview {
  StationSelector(selectedStation: .constant(nil))
}
