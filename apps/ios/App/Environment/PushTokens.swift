import Foundation
import UIKit

/// The app's APNs token, as hex (`getDevicePushTokenAsync`). Device sync sends it with the rides and the arrival
/// alarm with its server request; a new token syncs the device again (`addPushTokenListener`).
@MainActor
final class PushTokens {
    enum Failure: Error { case timedOut }

    private(set) var token: String?
    /// A token arrived that differs from the previous one
    var onChange: (@MainActor (String) -> Void)?
    private var waiters: [UUID: CheckedContinuation<String, any Error>] = [:]

    func register() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func didRegister(_ deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        let changed = hex != token
        token = hex
        resumeAll(.success(hex))
        if changed { onChange?(hex) }
    }

    func didFail(_ error: any Error) {
        resumeAll(.failure(error))
    }

    /// The token, registering when there's none yet; throws when APNs refuses or doesn't answer in time.
    func value(timeout: Duration = .seconds(20)) async throws -> String {
        if let token { return token }
        let id = UUID()
        let timer = Task {
            try await Task.sleep(for: timeout)
            self.waiters.removeValue(forKey: id)?.resume(throwing: Failure.timedOut)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiters[id] = continuation
            register()
        }
    }

    private func resumeAll(_ result: Result<String, any Error>) {
        let waiting = waiters.values
        waiters = [:]
        for waiter in waiting { waiter.resume(with: result) }
    }
}
