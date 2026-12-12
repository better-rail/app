import BetterRailKit
import BetterRailUI
import SwiftUI

/// `filter-screen.tsx`: hide slow trains, and limit the changes. The route list filters what it already loaded.
struct FilterSheet: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let settings = environment.settings.settings
        FilterSheetContent(
            hideSlowTrains: settings.hideSlowTrains, maxChanges: settings.maxChanges,
            setHideSlowTrains: { value in try? environment.settings.update { $0.hideSlowTrains = value } },
            setMaxChanges: { value in try? environment.settings.update { $0.maxChanges = value } })
    }
}

struct FilterSheetContent: View {
    let hideSlowTrains: Bool
    let maxChanges: Int?
    let setHideSlowTrains: (Bool) -> Void
    let setMaxChanges: (Int?) -> Void

    @Environment(\.appTheme) private var theme

    private static let changesOptions: [(label: String, value: Int?)] = [
        ("routes.changesNoLimit", nil), ("routes.changesDirectOnly", 0), ("routes.changesUpToOne", 1),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(text: Localized.string("routes.filter"))
                .padding(.bottom, Spacing[2])

            SheetSettingsGroup {
                SheetSettingsRow(
                    title: Localized.string("routes.hideSlowTrains"),
                    accessory: .toggle(Binding(get: { hideSlowTrains }, set: { setHideSlowTrains($0) })), isFirst: true)
            }

            Text(Localized.string("routes.slowTrainsDescription"))
                .font(.heebo(14))
                .foregroundStyle(theme.colors.text)
                .opacity(0.8)
                .padding(.horizontal, Spacing[2])
                .padding(.top, -Spacing[2])
                .padding(.bottom, Spacing[5])

            Text(Localized.string("routes.changesFilterTitle"))
                .font(.heebo(16, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.leading, Spacing[3])
                .accessibilityAddTraits(.isHeader)

            SheetSettingsGroup {
                ForEach(Array(Self.changesOptions.enumerated()), id: \.offset) { index, option in
                    SheetSettingsRow(
                        title: Localized.string(option.label), accessory: .checkmark(maxChanges == option.value),
                        isFirst: index == 0
                    ) { setMaxChanges(option.value) }
                }
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.top, Spacing[5])
        .padding(.horizontal, Spacing[4])
        .padding(.bottom, Spacing[4])
        .accessibilityIdentifier("route-filter-screen")
    }
}

#if DEBUG
#Preview("Filter") {
    @Previewable @State var hide = true
    @Previewable @State var changes: Int? = 0
    FilterSheetContent(
        hideSlowTrains: hide, maxChanges: changes, setHideSlowTrains: { hide = $0 }, setMaxChanges: { changes = $0 }
    )
    .appLanguage(.hebrew)
}
#endif
