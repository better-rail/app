import BetterRailKit
import BetterRailUI
import SwiftUI

extension SettingsIcon {
    static let about = SettingsIcon(symbol: "info", color: .gray)
    static let language = SettingsIcon(symbol: "globe", color: .blue)
    static let appearance = SettingsIcon(symbol: "paintpalette.fill", color: .indigo)
    static let live = SettingsIcon(symbol: "train.side.front.car", color: .green)
    static let alarmSound = SettingsIcon(symbol: "alarm.fill", color: .orange)
    static let widget = SettingsIcon(symbol: "widget.small", color: .cyan)
    static let tipJar = SettingsIcon(symbol: "heart.fill", color: .pink)
    static let share = SettingsIcon(symbol: "square.and.arrow.up", color: .teal)
    static let rate = SettingsIcon(symbol: "star.fill", color: .orange)
    static let feedback = SettingsIcon(symbol: "envelope.fill", color: .blue)
    static let imageAttribution = SettingsIcon(symbol: "photo.on.rectangle.angled", color: .purple)
    static let privacy = SettingsIcon(symbol: "hand.raised.fill", color: .blue)
    static let sourceCode = SettingsIcon(symbol: "chevron.left.forwardslash.chevron.right", color: .gray)
    static let serviceStatus = SettingsIcon(symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", color: .green)
    static let stationAlerts = SettingsIcon(symbol: "bell.badge.fill", color: .red)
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
