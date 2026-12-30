import BetterRailKit
import Foundation
import Sentry

/// Crash reports for `better-rail/ios`. The DSN comes from the `SENTRY_DSN` build setting.
final class SentryCrashReporter: CrashReporter {
    private let dsn: String?

    init(dsn: String? = Bundle.main.object(forInfoDictionaryKey: "BetterRailSentryDSN") as? String) {
        self.dsn = dsn.flatMap { $0.isEmpty ? nil : $0 }
    }

    func start() {
        guard let dsn, !SentrySDK.isEnabled else { return }
        SentrySDK.start { options in
            options.dsn = dsn
            // Even buffering replay for errors takes snapshots on the main thread.
            options.sessionReplay.sessionSampleRate = 0
            options.sessionReplay.onErrorSampleRate = 0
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

    func close() {
        SentrySDK.close()
    }
}
