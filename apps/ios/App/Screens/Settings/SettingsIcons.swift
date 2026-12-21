import BetterRailKit
import BetterRailUI
import SwiftUI

extension SettingsIcon {
    static let about = SettingsIcon(emoji: "ℹ️")
    static let language = SettingsIcon(emoji: "💬")
    static let appearance = SettingsIcon(emoji: "🎨")
    static let live = SettingsIcon(emoji: "🚆")
    static let alarmSound = SettingsIcon(emoji: "⏰")
    static let widget = SettingsIcon(emoji: "📱")
    static let tipJar = SettingsIcon(emoji: "💖")
    static let share = SettingsIcon(emoji: "🕺")
    static let rate = SettingsIcon(emoji: "⭐️")
    static let feedback = SettingsIcon(emoji: "📨")
    static let imageAttribution = SettingsIcon(emoji: "🖼")
    static let privacy = SettingsIcon(emoji: "✋")
    static let sourceCode = SettingsIcon(emoji: "🔧")
    static let stationAlerts = SettingsIcon(emoji: "🔔")
    static let testAlarm = SettingsIcon(emoji: "⏰")
}

extension AppScreen.Settings {
    var icon: SettingsIcon {
        switch self {
        case .about: .about
        case .alarmSound: .alarmSound
        case .language: .language
        case .live: .live
        case .privacy: .privacy
        case .tipJar: .tipJar
        case .uiSettings: .appearance
        case .notifications, .notificationsStations: .stationAlerts
        }
    }

    var title: String {
        switch self {
        case .about: Localized.string("settings.about")
        case .alarmSound: Localized.string("alarmSound.title")
        case .language: Localized.string("settings.language")
        case .live: Localized.string("settings.live")
        case .privacy: Localized.string("settings.privacy")
        case .tipJar: Localized.string("settings.tipJar")
        case .uiSettings: Localized.string("settings.uiSettings")
        case .notifications: Localized.string("stationAlerts.settingsTitle")
        case .notificationsStations: Localized.string("stationAlerts.selectStations")
        }
    }
}
