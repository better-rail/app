import BetterRailKit
import Foundation
import Sentry

/// sentry-cocoa with RN's settings (`app/_layout.tsx`): replays 10% of sessions and every session with an error, with
/// text and images unmasked. The DSN is the `SENTRY_DSN` build setting (Sentry project `better-rail/ios`).
final class SentryCrashReporter: CrashReporter {
    private let dsn: String?

    init(dsn: String? = Bundle.main.object(forInfoDictionaryKey: "BetterRailSentryDSN") as? String) {
        self.dsn = dsn.flatMap { $0.isEmpty ? nil : $0 }
    }

    func start() {
        guard let dsn, !SentrySDK.isEnabled else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            options.sessionReplay.sessionSampleRate = 0.1
            options.sessionReplay.onErrorSampleRate = 1
            options.sessionReplay.maskAllText = false
            options.sessionReplay.maskAllImages = false
        }
    }

    func capture(_ error: any Error, tags: [String: String], extras: [String: String], report: QueryErrorReport?) {
        guard SentrySDK.isEnabled else { return }
        SentrySDK.capture(error: error) { scope in
            for (key, value) in tags { scope.setTag(value: value, key: key) }
            for (key, value) in extras { scope.setExtra(value: value, key: key) }
            if let report {
                scope.setLevel(report.level == .warning ? .warning : .error)
                if let fingerprint = report.fingerprint { scope.setFingerprint(fingerprint) }
            }
        }
    }

    func setTag(_ value: String, key: String) {
        guard SentrySDK.isEnabled else { return }
        SentrySDK.configureScope { $0.setTag(value: value, key: key) }
    }

    func setReplayPaused(_ paused: Bool) {
        guard SentrySDK.isEnabled else { return }
        if paused { SentrySDK.replay.pause() } else { SentrySDK.replay.resume() }
    }

    func close() {
        SentrySDK.close()
    }
}
