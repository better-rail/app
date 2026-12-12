import SwiftUI

/// Publishes the time at the start of every minute.
@MainActor
final class MinuteTimer: ObservableObject {
  @Published var currentTime = Date()

  private var task: Task<Void, Never>?

  init() {
    task = Task { [weak self] in
      while !Task.isCancelled {
        let seconds = Calendar.current.component(.second, from: Date())
        try? await Task.sleep(for: .seconds(60 - seconds))
        guard let self, !Task.isCancelled else { return }
        self.currentTime = Date()
      }
    }
  }

  deinit {
    task?.cancel()
  }
}
