import Foundation

/// Widget links and installed-widget analytics (`widget-helpers.ts`).
public enum WidgetHelpers {
    /// The analytics property for each family name the widget reports (`IOS_FAMILY_PROPERTIES`). The names are
    /// `RNBetterRail.getInstalledWidgets`'s: small, medium, large, extraLargePortrait and the accessory families.
    public static let iosFamilyProperties: [String: String] = [
        "small": "widget_small",
        "medium": "widget_medium",
        "large": "widget_large",
        "extraLargePortrait": "widget_extra_large",
        "accessoryCircular": "widget_lock_screen",
        "accessoryInline": "widget_lock_screen",
        "accessoryRectangular": "widget_lock_screen",
    ]

    /// The Android widgets' link hosts, by widget kind (`ANDROID_WIDGET_TYPE_FAMILIES`)
    static let androidWidgetTypeFamilies = [
        "modern_widget2x2": "compact", "modern_widget4x2": "wide", "modern_widget4x3": "large",
    ]

    /// The user properties for the installed widgets (`trackInstalledWidgets`). Every property is set, "false" too, so
    /// removed widgets get cleared. Skip the update when the lookup fails.
    public static func installedWidgetProperties(families: [String]) -> [String: String] {
        var properties = ["widget_installed": String(!families.isEmpty)]
        for property in Set(iosFamilyProperties.values) {
            properties[property] = String(families.contains { iosFamilyProperties[$0] == property })
        }
        return properties
    }

    /// The link a home or lock screen widget opens (the widget target's `deepLinkURL`).
    public static func widgetURL(originId: String, destinationId: String, family: String) -> URL? {
        URL(string: "widget://route?originId=\(originId)&destinationId=\(destinationId)&family=\(family)")
    }

    /// The widget kind a link came from, for analytics (`getWidgetFamilyFromURL`): its `family` param, else the Android
    /// widget's host. Links from builds that sent neither have none.
    public static func family(fromURL url: String) -> String? {
        if let family = extractURLParams(url)["family"] ?? nil, !family.isEmpty { return family }
        guard let host = url.firstMatch(of: /^betterrail:\/\/(\w+)/.ignoresCase().asciiOnlyWordCharacters()) else {
            return nil
        }
        return androidWidgetTypeFamilies[host.output.1.lowercased()]
    }

    /// `extractURLParams` (`url.tsx`): the raw text after the first "?" (the whole link without one), split on "&" and
    /// "=" without decoding. A name without "=" maps to nil; a later duplicate wins.
    static func extractURLParams(_ url: String) -> [String: String?] {
        let query = url.firstIndex(of: "?").map { url[url.index(after: $0)...] } ?? url[...]
        var params: [String: String?] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            let parts = pair.split(separator: "=", omittingEmptySubsequences: false)
            params.updateValue(parts.count > 1 ? String(parts[1]) : nil, forKey: String(parts[0]))
        }
        return params
    }
}
