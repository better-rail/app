import BetterRailKit
import BetterRailUI
import SwiftUI

/// `delay-guard-screen.tsx`: Delay Notifications for one train: the train the rider boards, from how many minutes
/// late they want to hear, and the reminder that a delay can shrink again. Saving keeps the guard in the settings;
/// the server watches the train from then on.
struct DelayGuardScreen: View {
    enum Variant {
        /// A sheet over a route
        case sheet
        /// A page pushed in the settings, whose title already names it
        case page
    }

    var variant = Variant.sheet

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var minutes: Int?
    @State private var showsDenied = false
    @State private var selections = 0
    @State private var saved = 0
    @State private var taps = 0

    var body: some View {
        if let draft = environment.navigationParams.delayGuardDraft {
            let existing = environment.settings.settings.delayGuards.delayGuard(
                trainNumber: draft.trainNumber, originStationId: draft.originStationId)
            let chosen = minutes ?? existing?.thresholdMinutes ?? draft.thresholdMinutes ?? DelayGuard.defaultMinutes
            let permission = environment.pushSubscriptions.permission
            let notificationsOff = permission != nil && permission != .granted
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing[4]) {
                    if variant == .sheet {
                        VStack(spacing: Spacing[1]) {
                            Text(verbatim: "🛡️").font(.system(size: 44)).accessibilityHidden(true)
                            Text(Localized.string("delayGuard.title")).font(.heebo(24, weight: .bold))
                                .accessibilityAddTraits(.isHeader)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    Text(Localized.string("delayGuard.intro")).font(.heebo(16)).foregroundStyle(theme.colors.label)
                        .multilineTextAlignment(variant == .sheet ? .center : .leading)
                        .frame(maxWidth: .infinity, alignment: variant == .sheet ? .center : .leading)

                    VStack(alignment: .leading, spacing: Spacing[1]) {
                        Text(Localized.string("delayGuard.train", draft.trainNumber, draft.departureTime))
                            .font(.heebo(17, weight: .semibold))
                        Text(
                            Localized.string(
                                "delayGuard.fromTo", StatusText.stationName(draft.originStationId),
                                StatusText.stationName(draft.destinationStationId))
                        )
                        .font(.heebo(14)).foregroundStyle(theme.colors.label)
                        if existing != nil, !notificationsOff {
                            Text(Localized.string("delayGuard.on")).font(.heebo(14, weight: .medium))
                                .foregroundStyle(StatusColors.ink(.goodService))
                        }
                        if existing != nil, notificationsOff {
                            Button { PushSubscriptions.openSettings() } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Localized.string("delayGuard.onButOff")).font(.heebo(14))
                                        .foregroundStyle(theme.colors.error)
                                    Text(Localized.string("stationAlerts.openSettings")).font(.heebo(14, weight: .semibold))
                                        .foregroundStyle(theme.colors.link)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("delay-guard-notifications-off")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing[4])
                    .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: Spacing[2]) {
                        Text(Localized.string("delayGuard.notifyFrom")).font(.heebo(16, weight: .semibold))
                        GlassEffectContainer {
                            FlowLayout(spacing: Spacing[2]) {
                                ForEach(DelayGuard.minutesOptions, id: \.self) { option in
                                    ChoiceChip(
                                        label: Localized.string("delayGuard.minutes", option), isSelected: option == chosen,
                                        identifier: "delay-guard-minutes-\(option)"
                                    ) {
                                        selections += 1
                                        minutes = option
                                    }
                                }
                            }
                        }
                    }

                    Text(Localized.string("delayGuard.reminder")).font(.heebo(14)).foregroundStyle(theme.colors.label)
                        .padding(Spacing[3])
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StatusColors.fill(.minorDelays).color.opacity(0.12), in: .rect(cornerRadius: 10))

                    VStack(spacing: Spacing[2]) {
                        Button(Localized.string(existing != nil ? "delayGuard.update" : "delayGuard.save")) {
                            save(draft, minutes: chosen, existing: existing != nil)
                        }
                        .buttonStyle(.themedGlass())
                        .accessibilityIdentifier("delay-guard-save")
                        if existing != nil {
                            Button(Localized.string("delayGuard.remove")) { remove(draft) }
                                .buttonStyle(.themedGlass(.secondary))
                                .accessibilityIdentifier("delay-guard-remove")
                        }
                    }
                }
                .padding(Spacing[4])
                .padding(.bottom, Spacing[5])
            }
            .scrollIndicators(.hidden)
            .modifier(DelayGuardHeader(variant: variant))
            .haptic(.selection, trigger: selections)
            .haptic(.success, trigger: saved)
            .haptic(.impactLight, trigger: taps)
            .notificationsDeniedAlert(
                isPresented: $showsDenied, title: "delayGuard.title", message: "delayGuard.permissionDenied")
            .accessibilityIdentifier("delay-guard-screen")
        }
    }

    /// In the settings, the stack's header names it; as a sheet, the screen's own title does
    private struct DelayGuardHeader: ViewModifier {
        let variant: Variant

        func body(content: Content) -> some View {
            if variant == .page {
                content.legacyOpaqueNavigationBar(title: Localized.string("delayGuard.settingsTitle"))
            } else {
                content
            }
        }
    }

    private func save(_ draft: DelayGuardDraft, minutes: Int, existing: Bool) {
        Task {
            guard await environment.pushSubscriptions.ensurePermission(source: "delay_guard") else {
                return showsDenied = true
            }
            saved += 1
            environment.telemetry.track(
                existing ? "delay_guard_updated" : "delay_guard_enabled",
                ["trainNumber": draft.trainNumber, "minutes": minutes])
            try? environment.settings.update {
                $0.delayGuards.setDelayGuard(
                    DelayGuard(
                        trainNumber: draft.trainNumber, originStationId: draft.originStationId,
                        destinationStationId: draft.destinationStationId, departureTime: draft.departureTime,
                        thresholdMinutes: minutes))
            }
            dismiss()
        }
    }

    private func remove(_ draft: DelayGuardDraft) {
        taps += 1
        environment.telemetry.track("delay_guard_disabled", ["trainNumber": draft.trainNumber])
        try? environment.settings.update {
            $0.delayGuards.removeDelayGuard(
                key: DelayGuard.key(trainNumber: draft.trainNumber, originStationId: draft.originStationId))
        }
        dismiss()
    }
}
