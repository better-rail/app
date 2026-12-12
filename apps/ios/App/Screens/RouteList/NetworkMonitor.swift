import Foundation
import Network
import Observation

/// expo-network's `isInternetReachable`, from `NWPathMonitor`. Reads as reachable until the first path arrives, so a
/// screen doesn't flash its offline state.
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isReachable = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            Task { @MainActor in self?.isReachable = reachable }
        }
        monitor.start(queue: DispatchQueue(label: "il.co.better-rail.network-monitor"))
    }

    deinit {
        monitor.cancel()
    }
}
