import BetterRailAlarm
import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settings-alarm-sound-screen.tsx`: what the arrival alarm rings with. Each tap plays the sound once; tapping the one
/// playing stops it. The preview stops when the screen goes away or the app leaves the foreground.
struct AlarmSoundSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var preview = ArrivalAlarmSoundPreview()
    @State private var selectionTaps = 0
    @State private var showsFailure = false

    var body: some View {
        let selected = ArrivalAlarmSound(rawValue: environment.settings.settings.arrivalAlarmSound) ?? .default
        AlarmSoundSettingsContent(selected: selected, playing: preview.playing) { choose($0, selected: selected) }
            .legacyOpaqueNavigationBar(title: Localized.string("alarmSound.title"))
            .haptic(.selection, trigger: selectionTaps)
            .onDisappear { preview.stop() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { preview.stop() }
            }
            .alert(Localized.string("ride.alarmFailed"), isPresented: $showsFailure) {
                Button(Localized.string("common.ok")) {}
            }
    }

    private func choose(_ sound: ArrivalAlarmSound, selected: ArrivalAlarmSound) {
        selectionTaps += 1
        if preview.playing == sound && selected == sound {
            preview.stop()
            return
        }
        try? environment.settings.update { $0.arrivalAlarmSound = sound.rawValue }
        // The system's sound can't be previewed (AlarmKit doesn't let an app play it)
        preview.play(sound)
        if sound != selected { environment.telemetry.track("arrival_alarm_sound_changed", ["sound": sound.rawValue]) }
        Task {
            if await environment.arrivalAlarms.applySound() == .failed { showsFailure = true }
        }
    }
}

struct AlarmSoundSettingsContent: View {
    let selected: ArrivalAlarmSound
    let playing: ArrivalAlarmSound?
    let choose: (ArrivalAlarmSound) -> Void

    private static let sounds = [ArrivalAlarmSound.default] + ArrivalAlarmSound.ringtones

    var body: some View {
        SettingsPage {
            SettingsGroup {
                ForEach(Array(Self.sounds.enumerated()), id: \.element) { index, sound in
                    let isPlaying = playing == sound
                    SettingRow(
                        title: Localized.string("alarmSound.names.\(sound.rawValue)"), isFirst: index == 0,
                        trailing: selected == sound ? .checkmark : .none, identifier: "alarm-sound-\(sound.rawValue)",
                        accessibilityValue: isPlaying ? Localized.string("alarmSound.playing") : nil,
                        action: { choose(sound) }
                    ) {
                        if isPlaying { PlayingIndicator().accessibilityIdentifier("alarm-sound-playing-\(sound.rawValue)") }
                    }
                }
            }
        }
    }
}

/// `playing-indicator.tsx`: three bars bouncing out of step. Still bars when motion is reduced. Decorative: the row
/// tells screen readers.
private struct PlayingIndicator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bars: [(low: Double, delay: Double, duration: Double)] = [
        (0.35, 0, 0.42), (0.5, 0.16, 0.34), (0.25, 0.08, 0.48),
    ]

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Self.bars.indices, id: \.self) { index in
                let bar = Self.bars[index]
                PlayingBar(low: bar.low, delay: bar.delay, duration: bar.duration, reduceMotion: reduceMotion)
            }
        }
        .frame(height: 14)
        .padding(.trailing, Spacing[3])
        .accessibilityHidden(true)
    }
}

private struct PlayingBar: View {
    let low: Double
    let delay: Double
    let duration: Double
    let reduceMotion: Bool

    @Environment(\.appTheme) private var theme
    @State private var isUp = false

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(theme.colors.accentText)
            .frame(width: 3)
            .scaleEffect(y: reduceMotion ? 1 - low / 2 : (isUp ? 1 : low), anchor: .bottom)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: duration).delay(delay).repeatForever(autoreverses: true)) { isUp = true }
            }
    }
}

#Preview("Alarm sound") {
    NavigationStack {
        AlarmSoundSettingsContent(selected: .road, playing: .road) { _ in }
            .legacyOpaqueNavigationBar(title: "Alarm Sound")
    }
    .appLanguage(.english)
}
