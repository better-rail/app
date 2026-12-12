import BetterRailKit
import Foundation
import WatchConnectivity

/// The watch app's side of the favorites (`favorites.ts` with react-native-watch-connectivity): the phone publishes
/// them as the application context once the watch app is installed, and the watch sends its reordering back as user
/// info. Reorders wait in `pendingOrder` until `onReorder` is set, after the favorites are loaded.
@MainActor
final class WatchSync: NSObject {
    private let session: WCSession? = WCSession.isSupported() ? .default : nil
    private var activated = false
    private var latest: [String: String]?
    private var pendingOrder: [String]?

    /// `watch_paired` and `watch_app_installed`, once the session knows
    var onPairingKnown: (@MainActor (_ paired: Bool, _ appInstalled: Bool) -> Void)?
    /// The watch's new order of route ids
    var onReorder: (@MainActor ([String]) -> Void)? {
        didSet {
            if let order = pendingOrder, let onReorder {
                pendingOrder = nil
                onReorder(order)
            }
        }
    }

    func activate() {
        guard let session, session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    /// `syncFavoritesToAppleWatch`, only while the watch app is installed (`getIsWatchAppInstalled`)
    func publish(_ routes: [FavoriteRoute]) {
        latest = WatchFavorites.applicationContext(routes)
        flush()
    }

    private func flush() {
        guard let session, activated, session.isPaired, session.isWatchAppInstalled, let latest else { return }
        try? session.updateApplicationContext(latest)
    }

    private func sessionActivated() {
        activated = true
        if let session { onPairingKnown?(session.isPaired, session.isWatchAppInstalled) }
        flush()
    }

    private func received(order: [String]) {
        if let onReorder { onReorder(order) } else { pendingOrder = order }
    }
}

extension WatchSync: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?
    ) {
        guard activationState == .activated else { return }
        Task { @MainActor in self.sessionActivated() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.flush() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let order = WatchFavorites.favoritesOrder(in: [userInfo]) else { return }
        Task { @MainActor in self.received(order: order) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // A switch to another watch: activate again for the new one
        session.activate()
    }
}
