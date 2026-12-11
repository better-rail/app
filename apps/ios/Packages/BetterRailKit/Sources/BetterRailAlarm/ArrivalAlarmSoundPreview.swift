// The alarm sound previews of the Settings picker (`previewArrivalAlarmSound` in `RNBetterRail.swift`).
#if os(iOS)
import AVFoundation
import BetterRailKit
import Foundation
import Observation

/// Plays a ringtone once, out loud even on silent like the alarm, replacing any preview playing.
@MainActor
@Observable
public final class ArrivalAlarmSoundPreview {
    /// The sound playing, nil once it stopped for any reason: it played through, was stopped, or something interrupted it
    public private(set) var playing: ArrivalAlarmSound?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var interruptionObserver: (any NSObjectProtocol)?
    @ObservationIgnored private lazy var delegate = PreviewDelegate { [weak self] player in
        // A preview that was replaced while its callback was on its way doesn't end the new one.
        guard let self, let current = self.player, ObjectIdentifier(current) == player else { return }
        self.stop()
    }

    public init() {}

    isolated deinit {
        player?.stop()
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    /// False when it can't be previewed: AlarmKit doesn't let an app play the system's sound.
    @discardableResult
    public func play(_ sound: ArrivalAlarmSound) -> Bool {
        stop()
        guard let fileName = ArrivalAlarmSound.fileName(for: sound.rawValue),
            let url = Bundle.main.url(forResource: fileName, withExtension: nil)
        else { return false }

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = delegate
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            guard player.play() else {
                deactivateSession()
                return false
            }
            observeInterruptions()
            self.player = player
            playing = sound
            return true
        } catch {
            deactivateSession()
            return false
        }
    }

    public func stop() {
        guard let player else { return }
        player.stop()
        self.player = nil
        playing = nil
        deactivateSession()
    }

    /// A call or an alarm pauses the preview without finishing it, so it ends there instead of staying marked as playing.
    private func observeInterruptions() {
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// Lets the music the preview ducked come back.
    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Ends the preview once the sound played through.
private final class PreviewDelegate: NSObject, AVAudioPlayerDelegate {
    private let finished: @MainActor (ObjectIdentifier) -> Void

    init(finished: @escaping @MainActor (ObjectIdentifier) -> Void) {
        self.finished = finished
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        end(player)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        end(player)
    }

    private func end(_ player: AVAudioPlayer) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [finished] in finished(id) }
    }
}
#endif
