import BetterRailKit
import SwiftUI

// The planner → route list transition (MIGRATION_PLAN's station morph row): the list zooms out of the origin card,
// whose photo it opens with, and back into it on the way back. RN pushes with the platform slide.

extension EnvironmentValues {
    /// Set on the main stack by `stationMorphScope()`
    @Entry var stationMorphNamespace: Namespace.ID?
}

extension View {
    /// Shares one namespace between the planner's origin card and the route list it pushes
    func stationMorphScope() -> some View {
        modifier(StationMorphScope())
    }

    /// The route list zooms from the planner's origin card when the planner opened it (not a link or quick action)
    @ViewBuilder func stationMorphDestination(for route: Route) -> some View {
        if case .routeList(let params) = route, !params.deepLink {
            modifier(StationMorphDestination())
        } else {
            self
        }
    }

    /// The origin card the route list zooms from
    @ViewBuilder func morphSource(_ namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedTransitionSource(id: StationMorph.sourceID, in: namespace) { $0.clipShape(.rect(cornerRadius: 14)) }
        } else {
            self
        }
    }
}

enum StationMorph {
    static let sourceID = "planner-origin-card"
}

private struct StationMorphScope: ViewModifier {
    @Namespace private var namespace

    func body(content: Content) -> some View {
        content.environment(\.stationMorphNamespace, namespace)
    }
}

private struct StationMorphDestination: ViewModifier {
    @Environment(\.stationMorphNamespace) private var namespace

    func body(content: Content) -> some View {
        if let namespace {
            content.navigationTransition(.zoom(sourceID: StationMorph.sourceID, in: namespace))
        } else {
            content
        }
    }
}
