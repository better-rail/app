import SwiftUI

/// The `react-native-haptic-feedback` types the RN app triggers, as `SensoryFeedback`.
public enum Haptic: Sendable, Hashable {
    case impactLight, impactMedium, selection, success, error

    public var feedback: SensoryFeedback {
        switch self {
        case .impactLight: .impact(weight: .light)
        case .impactMedium: .impact(weight: .medium)
        case .selection: .selection
        case .success: .success
        case .error: .error
        }
    }
}

extension View {
    /// Plays `haptic` whenever `trigger` changes
    public func haptic(_ haptic: Haptic, trigger: some Equatable) -> some View {
        sensoryFeedback(haptic.feedback, trigger: trigger)
    }

    /// Plays `haptic` when `condition` holds for the trigger's new value (e.g. only on success)
    public func haptic<T: Equatable>(_ haptic: Haptic, trigger: T, when condition: @escaping (T) -> Bool) -> some View {
        sensoryFeedback(haptic.feedback, trigger: trigger) { _, new in condition(new) }
    }
}
