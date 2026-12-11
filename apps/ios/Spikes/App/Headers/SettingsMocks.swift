import BetterRailKit
import BetterRailUI
import SwiftUI

/// `app/settings/_layout.tsx`: a page sheet (`presentation: "modal"`) with its own stack. Titles in the theme's heading
/// font (19pt), a close button with the `xmark` symbol on the leading side, a minimal back button on pushed pages.
struct SettingsSheetMock: View {
    let style: HeaderStyle
    let language: AppLanguage
    @State private var path: [SettingsPage]

    enum SettingsPage: Hashable {
        case appearance
    }

    init(style: HeaderStyle, language: AppLanguage, startOnAppearance: Bool) {
        self.style = style
        self.language = language
        _path = State(initialValue: startOnAppearance ? [.appearance] : [])
    }

    var body: some View {
        Themed { palette in
            NavigationStack(path: $path) {
                SettingsRootMock(language: language)
                    .settingsHeader(style, title: L("settings.title", language), palette: palette)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(L("common.close", language), systemImage: "xmark") {}
                        }
                    }
                    .navigationDestination(for: SettingsPage.self) { _ in
                        AppearanceSettingsMock(language: language)
                            .settingsHeader(style, title: L("settings.uiSettings", language), palette: palette)
                    }
            }
            .tint(palette.accent)
        }
    }
}

extension View {
    /// A settings page's bar: the title in the heading font, A or B background.
    func settingsHeader(_ style: HeaderStyle, title: String, palette: Palette) -> some View {
        navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title).font(SettingsType.heading).foregroundStyle(palette.text)
                }
            }
            .mockHeader(style, palette: palette)
    }
}

enum SettingsType {
    /// `headingFontStyle(theme, 19, "400")`: Heebo, or the theme's heading font (Tel Aviv's licensed font falls back to
    /// Heebo Bold at 0.85)
    static var heading: Font {
        if let font = AccentThemes.definition(for: SpikeConfig.themeId)?.headingFont {
            return .custom(font.fallbackName ?? font.name, size: 19 * font.scale, relativeTo: .headline)
        }
        return .spikeHeebo(19)
    }
}

/// `settings-screen.tsx`
struct SettingsRootMock: View {
    let language: AppLanguage

    var body: some View {
        Themed { palette in
            ScrollView {
                VStack(spacing: 16) {
                    SettingsGroup(palette: palette) {
                        SettingsRow(icon: "💬", title: L("settings.language", language), chevron: true, palette: palette)
                        SettingsRow(icon: "🎨", title: L("settings.uiSettings", language), chevron: true, palette: palette, last: true)
                    }
                    SettingsGroup(palette: palette) {
                        SettingsRow(icon: "🚆", title: L("settings.live", language), chevron: true, palette: palette, last: true)
                    }
                    SettingsGroup(palette: palette) {
                        SettingsRow(icon: "💖", title: L("settings.tipJar", language), chevron: true, palette: palette, last: true)
                    }
                    SettingsGroup(palette: palette) {
                        SettingsRow(icon: "📱", title: L("settings.widget", language), palette: palette, last: true)
                    }
                    SettingsGroup(palette: palette) {
                        SettingsRow(icon: "🕺", title: L("settings.share", language), palette: palette)
                        SettingsRow(icon: "⭐️", title: L("settings.rateIOS", language), palette: palette)
                        SettingsRow(icon: "ℹ️", title: L("settings.about", language), chevron: true, palette: palette, last: true)
                    }
                    Text(verbatim: "Better Rail v3.0.0 (Build 1)")
                        .font(.spikeHeebo(16))
                        .foregroundStyle(palette.dim)
                }
                .padding(16)
            }
            .background(palette.background)
        }
    }
}

/// `settings-ui-screen.tsx`: route card preview, theme picker, color scheme, hour scrubber.
struct AppearanceSettingsMock: View {
    let language: AppLanguage
    @Environment(\.themeId) private var themeId

    var body: some View {
        Themed { palette in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    groupTitle(L("settings.routeCard", language), palette)
                    SettingsGroup(palette: palette) {
                        let route = MockData.routes[0]
                        RouteCardMock(
                            train: route.train, platform: route.platform, departure: route.departure,
                            arrival: route.arrival, language: language, palette: palette
                        )
                        .padding(12)
                        .background(palette.background)
                        SettingsRow(title: L("settings.showRouteCardHeader", language), toggle: true, palette: palette, last: true)
                    }
                    .padding(.bottom, 8)

                    groupTitle(L("settings.accentTheme", language), palette)
                    SettingsGroup(palette: palette) {
                        themePicker(palette)
                        SettingsRow(title: L("settings.themeBackground", language), toggle: true, palette: palette)
                        HStack {
                            Text(L("settings.colorScheme", language)).font(.spikeHeebo(16.5))
                            Spacer()
                            Text(L("settings.colorSchemeAutomatic", language)).font(.spikeHeebo(16.5))
                                .foregroundStyle(palette.accent)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(palette.accent)
                        }
                        .foregroundStyle(palette.text)
                        .padding(.vertical, 16)
                        .padding(.horizontal, 12)
                    }
                    .padding(.bottom, 8)

                    groupTitle(L("settings.routeList", language), palette)
                    SettingsGroup(palette: palette) {
                        SettingsRow(title: L("settings.showHourIndex", language), toggle: true, palette: palette, last: true)
                    }
                }
                .padding(16)
            }
            .background(palette.background)
        }
    }

    private func groupTitle(_ text: String, _ palette: Palette) -> some View {
        Text(text).font(.spikeHeebo(16, .bold)).foregroundStyle(palette.label).padding(.leading, 12)
    }

    private func themePicker(_ palette: Palette) -> some View {
        let labels = [
            "default": "settings.accentThemeDefault", "telAviv": "settings.accentThemeTelAviv",
            "jerusalem": "settings.accentThemeJerusalem", "haifa": "settings.accentThemeHaifa",
        ]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(AccentThemes.ids, id: \.self) { id in
                let colors = AccentThemes.definition(for: id)?.light.colors
                let primary = colors?.primary.color ?? Color(uiColor: .systemBlue)
                let secondary = colors?.secondary.color ?? Color(hex: 0xFA827E)
                VStack(spacing: 6) {
                    HStack(spacing: 0) {
                        primary
                        secondary
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(.circle)
                    .padding(3)
                    .overlay { Circle().stroke(id == themeId ? primary : .clear, lineWidth: 2.5) }
                    Text(L(labels[id] ?? "", language))
                        .font(.spikeHeebo(12, id == themeId ? .bold : .regular))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 4)
    }
}

/// `filter-screen.tsx` in `formSheetOptions`: no native header (`headerShown: false`), the title is content.
struct FilterSheetMock: View {
    let language: AppLanguage

    var body: some View {
        Themed { palette in
            VStack(alignment: .leading, spacing: 8) {
                Text(L("routes.filter", language))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(palette.text)
                SettingsGroup(palette: palette) {
                    SettingsRow(title: L("routes.hideSlowTrains", language), toggle: true, palette: palette, last: true)
                }
                Text(L("routes.slowTrainsDescription", language))
                    .font(.system(size: 14))
                    .foregroundStyle(palette.text.opacity(0.8))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                Text(L("routes.changesFilterTitle", language))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.label)
                    .padding(.leading, 12)
                SettingsGroup(palette: palette) {
                    SettingsRow(title: L("routes.changesNoLimit", language), checkmark: true, palette: palette)
                    SettingsRow(title: L("routes.changesDirectOnly", language), palette: palette)
                    SettingsRow(title: L("routes.changesUpToOne", language), palette: palette, last: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 24)
            .padding(.horizontal, 16)
        }
    }
}

/// `settingsStyles.group`
struct SettingsGroup<Content: View>: View {
    let palette: Palette
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(palette.secondaryBackground, in: .rect(cornerRadius: 16))
            .shadow(color: palette.dim.opacity(0.2), radius: 0.25)
    }
}

/// `settings-box.tsx`
struct SettingsRow: View {
    var icon: String?
    let title: String
    var chevron = false
    var toggle = false
    var checkmark = false
    let palette: Palette
    var last = false

    var body: some View {
        HStack(spacing: 8) {
            if let icon { Text(icon).font(.system(size: 18)) }
            Text(title).font(.spikeHeebo(16.5)).foregroundStyle(palette.text)
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(palette.dim)
            }
            if checkmark {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.accent)
            }
            if toggle {
                Toggle("", isOn: .constant(true)).labelsHidden().tint(palette.primary)
            }
        }
        .padding(.vertical, toggle ? 10 : 16)
        .padding(.horizontal, 12)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(palette.background).frame(height: 1) }
        }
    }
}
