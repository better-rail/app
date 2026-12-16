import SwiftUI
import WidgetKit

struct MainView: View {
  let favorites: FavoritesViewModel

  @State var selected: WatchRoute?
  @State var path: [WatchRoute] = []
  @State var isSearching = false

  var body: some View {
    if #available(watchOS 27.0, *), !favorites.routes.isEmpty {
      NavigationStack(path: $path) {
        reorderableFavorites
          .navigationDestination(for: WatchRoute.self) { route in
            FavoriteRouteView(origin: route.origin, destination: route.destination, label: route.label)
          }
          .navigationTitle("Better Rail")
          .toolbar { searchToolbar }
      }
      .sheet(isPresented: $isSearching) { searchSheet }
      .onOpenURL { url in
        if let route = favoriteRoute(from: url) {
          path = [route]
        }
        WidgetCenter.shared.reloadAllTimelines()
      }
    } else if !favorites.routes.isEmpty {
      NavigationSplitView {
        List(favorites.routes, selection: $selected) { route in
          NavigationLink(value: route) {
            FavoriteListItemView(route: route)
          }
          .listRowBackground(StationImageBackground(route.origin.id).cornerRadius(18))
          .tag(route)
        }
        .listStyle(.carousel)
        .navigationTitle("Better Rail")
        .toolbar { searchToolbar }
      } detail: {
        if let selected {
          FavoriteRouteView(origin: selected.origin, destination: selected.destination, label: selected.label)
            // A new selection gets its own schedule instead of keeping the last one's
            .id(selected.id)
        } else {
          EmptyView()
        }
      }
      .tabViewStyle(.verticalPage)
      .sheet(isPresented: $isSearching) { searchSheet }
      .onOpenURL { url in
        if let route = favoriteRoute(from: url) {
          selected = route
        }
        WidgetCenter.shared.reloadAllTimelines()
      }
    } else {
      NavigationStack {
        VStack {
          List {
            FavoritesView(favorites: favorites)

            NavigationLink(destination: SearchView()) {
              HStack(alignment: .center) {
                VStack {
                  Text("search route")
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                }
              }
            }.frame(idealHeight: 75)
              .listRowBackground(
                Color("midnightBlue")
                  .clipped()
                  .cornerRadius(18)
              )

          }
          .listStyle(.carousel)
        }
        .navigationTitle("Better Rail")
      }
    }
  }
}

extension MainView {
  /// Drag-to-reorder is new in watchOS 27. It doesn't fire inside a watchOS `List`, so this
  /// branch lays the favorites out in a stack styled like the carousel rows.
  @available(watchOS 27.0, *)
  var reorderableFavorites: some View {
    ScrollView {
      VStack(spacing: 8) {
        ForEach(favorites.routes) { route in
          NavigationLink(value: route) {
            FavoriteListItemView(route: route)
              .padding(.horizontal, 12)
              .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
              .background(StationImageBackground(route.origin.id))
              .clipShape(RoundedRectangle(cornerRadius: 18))
          }
          .buttonStyle(.plain)
        }
        .reorderable()
      }
    }
    .reorderContainer(for: WatchRoute.self) { difference in
      var beforeId: String?
      if case .before(let id) = difference.destination.position {
        beforeId = id
      }
      favorites.moveRoutes(ids: difference.sources, before: beforeId)
    }
  }

  var searchToolbar: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      Button {
        isSearching = true
      } label: {
        Image(systemName: "magnifyingglass")
      }
    }
  }

  var searchSheet: some View {
    NavigationStack {
      SearchView()
    }
  }

  /// Resolves a widget deep link (widget://route?originId=…&destinationId=…) to a favorite.
  func favoriteRoute(from url: URL) -> WatchRoute? {
    guard url.host == "route",
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let originId = components.queryItems?.first(where: { $0.name == "originId" })?.value,
          let destinationId = components.queryItems?.first(where: { $0.name == "destinationId" })?.value
    else { return nil }
    return favorites.routes.first { $0.origin.id == originId && $0.destination.id == destinationId }
  }
}
