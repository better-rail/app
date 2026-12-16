import SwiftUI

extension View {
  /// Keeps `route` fresh while this view is on screen and the app is active: on appear, every minute, and back in the
  /// foreground. Inactive (wrist down) and background stop the loop.
  func refreshesRoute(_ route: RouteViewModel) -> some View {
    modifier(RouteRefresh(route: route))
  }
}

private struct RouteRefresh: ViewModifier {
  let route: RouteViewModel
  @Environment(\.scenePhase) private var scenePhase

  func body(content: Content) -> some View {
    content
      .task(id: scenePhase == .active) {
        guard scenePhase == .active else { return }
        await route.refreshWhileActive()
      }
  }
}
