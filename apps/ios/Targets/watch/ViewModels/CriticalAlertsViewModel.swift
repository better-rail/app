import Foundation
import Observation

@MainActor
@Observable
final class CriticalAlertsViewModel {
  @ObservationIgnored private var lastRequest: Date?

  var messages: [PopUpMessage] = []
  var loading = false

  init() {
    fetchCriticalAlerts()
  }

  var title: String {
    messages.first?.title ?? String(localized: "critical alert")
  }

  var body: String {
    messages.map(\.messageBody).joined(separator: "\n\n")
  }

  private func fetchCriticalAlerts() {
    loading = true
    Task {
      let messages = await CriticalAlertsModel.fetchCriticalAlerts()
      loading = false
      lastRequest = Date()
      if let messages { self.messages = messages }
    }
  }

  /// Since the app can stay in memory for long periods, the alerts need a refresh from time to time.
  func shouldRefetchCriticalAlerts(timeSinceLastRequest: Double = 120) {
    if let lastRequest, Date.now.timeIntervalSince(lastRequest) <= timeSinceLastRequest { return }
    fetchCriticalAlerts()
  }
}
