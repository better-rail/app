import BetterRailKit
import SwiftUI

/// The status colours (`service-status-theme.ts`). `fill` is for dots, bands and washes; text in a level's colour
/// takes its `ink`: the light fills are too pale for small text, so the inks are darkened until it reads at 4.5:1 on
/// the light backgrounds.
extension ServiceStatusLevel {
    /// `STATUS_LEVEL_COLORS`
    public var fill: DynamicColor {
        switch self {
        case .goodService: DynamicColor(light: .argb(0xFF2E_9E4F), dark: .argb(0xFF4C_D964))
        case .minorDelays: DynamicColor(light: .argb(0xFFD4_8A00), dark: .argb(0xFFFF_B020))
        case .severeDelays: DynamicColor(light: .argb(0xFFD9_3A2F), dark: .argb(0xFFFF_5A4F))
        case .partSuspended: DynamicColor(light: .argb(0xFFC2_185B), dark: .argb(0xFFFF_6B9A))
        case .suspended: DynamicColor(light: .argb(0xFF7B_1FA2), dark: .argb(0xFFC7_7DFF))
        case .noService, .unknown: DynamicColor(light: .argb(0xFF8E_8E93), dark: .argb(0xFF98_989F))
        }
    }

    /// `STATUS_LEVEL_INKS`
    public var ink: DynamicColor {
        switch self {
        case .goodService: DynamicColor(light: .argb(0xFF1B_7F3A), dark: fill.dark)
        case .minorDelays: DynamicColor(light: .argb(0xFF9C_6300), dark: fill.dark)
        case .severeDelays: DynamicColor(light: .argb(0xFFC8_362B), dark: fill.dark)
        case .partSuspended, .suspended: fill
        case .noService, .unknown: DynamicColor(light: .argb(0xFF6E_6E73), dark: fill.dark)
        }
    }
}

/// The station card's colours: green, orange, red, a colour of its own for planned works, and grey
extension StationStatusKind {
    /// The level whose colours the kind borrows; planned works have their own
    private var level: ServiceStatusLevel? {
        switch self {
        case .good: .goodService
        case .delays: .minorDelays
        case .cancellations: .severeDelays
        case .planned: nil
        case .noService, .closed: .noService
        case .unknown: .unknown
        }
    }

    private static let planned = DynamicColor(light: .argb(0xFF3F_51B5), dark: .argb(0xFF8C_9EFF))

    /// `STATION_KIND_COLORS`
    public var fill: DynamicColor { level?.fill ?? Self.planned }

    /// `STATION_KIND_INKS`
    public var ink: DynamicColor { level?.ink ?? Self.planned }
}

/// The colour a station card takes while its headline is still loading (`useStationKindColor(undefined)`)
extension StationStatusKind? {
    public var fill: DynamicColor { (self ?? .unknown).fill }
    public var ink: DynamicColor { (self ?? .unknown).ink }
}

public enum ServiceStatusColors {
    /// A status colour as a translucent wash behind text in its ink (`tinted`): `fill.color.opacity(washOpacity)`
    public static let washOpacity = 0.16
}

extension ThemeColor {
    /// "#RRGGBB" or "#RRGGBBAA", as the line catalogue and the server write colours; nil for anything else
    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(argb: digits.count == 6 ? 0xFF00_0000 | value : (value & 0xFF) << 24 | value >> 8)
    }

    /// The text colour that reads on this colour as a band (`contrastText`)
    public var contrastingText: ThemeColor {
        let channel = { (shift: UInt32) in Double((argb >> shift) & 0xFF) / 255 }
        let luminance = 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        return ThemeColor(argb: luminance > 0.6 ? 0xFF1D_1D1F : 0xFFFF_FFFF)
    }
}

extension RailLine {
    /// The line's colour, for its band, dot or stroke; grey for a colour that can't be read
    public var fill: ThemeColor { ThemeColor(hex: color) ?? ThemeColor(argb: 0xFF8E_8E93) }

    /// The text colour that reads on the line's colour
    public var textOnFill: ThemeColor { ThemeColor(hex: textColor) ?? fill.contrastingText }
}

extension LineStatus.CatalogueEcho {
    /// The colour the server sent for a line this build doesn't know
    public var fill: ThemeColor { ThemeColor(hex: color) ?? ThemeColor(argb: 0xFF8E_8E93) }
}
