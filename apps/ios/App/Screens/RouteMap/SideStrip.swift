import BetterRailKit
import Observation
import SwiftUI

/// A button, or a menu when it has items, for a screen's bar or the unfolded Duo's side strip
struct BarAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var menu: [BarAction] = []
    var action: () -> Void = {}
}

/// The unfolded Duo's side strip beside the status bar. It holds the map's bar items, which the screen in the sheet
/// over the map fills with its actions, as Flighty's flight card does.
@MainActor
@Observable
final class SideStrip {
    var actions: [BarAction] = []
    /// Start Ride, which the map floats over its bottom corner rather than the sheet holding it
    var startRide: StripStartRide?
}

struct StripStartRide {
    let route: RouteItem
    let onStart: () -> Void
    let onDisabledTap: () -> Void
}

extension EnvironmentValues {
    /// Set in the map layout only: screens there put their actions in the strip rather than in their own bar
    @Entry var sideStrip: SideStrip?
}

struct BarActionButton: View {
    let item: BarAction

    var body: some View {
        if item.menu.isEmpty {
            Button(item.title, systemImage: item.systemImage, action: item.action)
        } else {
            Menu(item.title, systemImage: item.systemImage) {
                ForEach(item.menu) { Button($0.title, systemImage: $0.systemImage, action: $0.action) }
            }
        }
    }
}
