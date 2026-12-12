/**
  The main app screen which displays the favorite user train routes.
 */

import SwiftUI

struct FavoritesView: View {
  @ObservedObject var favorites: FavoritesViewModel

  var body: some View {
    if !favorites.routes.isEmpty {
      ForEach(favorites.routes) { route in
        NavigationLink {
          RoutesView(route: RouteViewModel(origin: route.origin, destination: route.destination))
            .navigationTitle("Schedule")
        } label: {
          FavoriteListItemView(route: route)
        }
        .listRowBackground(StationImageBackground(route.origin.id).cornerRadius(18))
        .tag(route)
      }
    } else {
      emptyPlaceholder
    }
  }

  var emptyPlaceholder: some View {
    HStack {
      Spacer()
      VStack(alignment: .center) {
        Image(systemName: "star.fill").padding(.vertical, 2.0).font(.system(size: 32))
        Text("no-favorites").font(.headline)
        Text("no-favorites-message")
          .font(.footnote)
          .foregroundColor(.gray)
          .multilineTextAlignment(.center)
      }
      .padding(.vertical, 8.0)
      Spacer()
    }
    .listRowBackground(
      Color(.darkGray)
        .clipped()
        .cornerRadius(10)
    )
  }
}
