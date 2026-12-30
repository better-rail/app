import BetterRailKit
import BetterRailUI
import SafariServices
import StoreKit
import UIKit

/// `openLink` (`open-link.ts`): the page in an in-app browser (react-native-inappbrowser-reborn's
/// `SFSafariViewController`, "Done" to dismiss), presented over whatever is on top, sheets included.
@MainActor
enum InAppBrowser {
    static func open(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let top = topViewController() else {
            UIApplication.shared.open(url)
            return
        }
        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .done
        safari.modalPresentationStyle = .automatic
        top.present(safari, animated: true)
    }

    static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        open(url)
    }

    static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

/// The app's own details (react-native-device-info)
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    /// `useIsBetaTester` (`getInstallerPackageName() == "TestFlight"`): StoreKit reports TestFlight installs as sandbox
    static func isTestFlight() async -> Bool {
        guard case .verified(let transaction)? = try? await AppTransaction.shared else { return false }
        return transaction.environment == .sandbox
    }
}

/// The recurring ride texts of the Live settings (`recurring-ride-format.ts`), in the app's language.
enum RecurringRideFormat {
    static let weekdays = Array(0...6)

    /// "Su", "א׳"…
    static func weekdayName(_ day: Int, language: AppLanguage) -> String {
        formatter("EEEEEE", language).string(from: weekdayDate(day))
    }

    /// "Sunday", for screen readers
    static func weekdayFullName(_ day: Int, language: AppLanguage) -> String {
        formatter("EEEE", language).string(from: weekdayDate(day))
    }

    /// A one-time ride's date: "Tuesday, 17 November"
    static func rideDateLabel(_ date: String, language: AppLanguage) -> String {
        calendarDate(date).map { formatter("EEEE, d MMMM", language).string(from: $0) } ?? date
    }

    /// A one-time ride's date, short: "Tu, 17 Nov"
    static func rideDateShort(_ date: String, language: AppLanguage) -> String {
        calendarDate(date).map { formatter("EEEEEE, d MMM", language).string(from: $0) } ?? date
    }

    /// "15 min before", "1 hour before"
    static func leadTimeLabel(_ minutes: Int) -> String {
        minutes == 60
            ? Localized.string("recurringRides.hourBefore") : Localized.string("recurringRides.minutesBefore", minutes)
    }

    // A Sunday, to name the weekdays
    private static func weekdayDate(_ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 15 + day)) ?? .now
    }

    /// A "YYYY-MM-DD" date at midnight, on the device's clock
    private static func calendarDate(_ date: String) -> Date? {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func formatter(_ format: String, _ language: AppLanguage) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: language.rawValue)
        formatter.dateFormat = format
        return formatter
    }
}
