import SwiftUI

/// A short message over the screen, replacing RN's Burnt `alert` / `toast`.
public struct Toast: Identifiable, Equatable, Sendable {
    public enum Preset: Sendable {
        case done, error
        /// Burnt's custom alert with an orange warning triangle (the route list's warning)
        case warning
        case none
    }

    public let id = UUID()
    public var title: String
    public var message: String?
    public var preset: Preset
    /// Seconds on screen
    public var duration: Double

    public init(_ title: String, message: String? = nil, preset: Preset = .done, duration: Double = 2) {
        self.title = title
        self.message = message
        self.preset = preset
        self.duration = duration
    }
}

/// Shows one toast at a time; a new one replaces the current. Host it once with `.toastHost(_:)` near the root, then
/// call `@Environment(\.toastPresenter)?.show(…)` from any view below.
@MainActor @Observable
public final class ToastPresenter {
    public private(set) var current: Toast?
    private var dismissal: Task<Void, Never>?

    public init() {}

    public func show(_ toast: Toast) {
        dismissal?.cancel()
        withAnimation(.snappy(duration: Timing.quick)) { current = toast }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(toast.duration))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    public func show(_ title: String, message: String? = nil, preset: Toast.Preset = .done, duration: Double = 2) {
        show(Toast(title, message: message, preset: preset, duration: duration))
    }

    public func dismiss() {
        dismissal?.cancel()
        withAnimation(.snappy(duration: Timing.quick)) { current = nil }
    }
}

extension EnvironmentValues {
    @Entry public var toastPresenter: ToastPresenter?
}

extension View {
    /// Draws `presenter`'s toasts at the top of this view and hands it to the hierarchy
    public func toastHost(_ presenter: ToastPresenter) -> some View {
        modifier(ToastHost(presenter: presenter))
    }
}

private struct ToastHost: ViewModifier {
    let presenter: ToastPresenter

    func body(content: Content) -> some View {
        content
            .environment(\.toastPresenter, presenter)
            .overlay(alignment: .top) {
                if let toast = presenter.current {
                    ToastView(toast: toast)
                        .id(toast.id)
                        .onTapGesture { presenter.dismiss() }
                        // Slides, never fades: glass under a fading ancestor can stop rendering (glass-under-faded-ancestor)
                        .transition(.move(edge: .top).combined(with: .offset(y: -40)))
                }
            }
            .sensoryFeedback(trigger: presenter.current?.id) { _, _ in
                switch presenter.current?.preset {
                case .done: .success
                case .error: .error
                case .warning: .warning
                case .none?, nil: nil
                }
            }
    }
}

/// A glass capsule with the preset's symbol, the title and an optional message.
///
/// Holds glass: never animate the opacity of a container around it; fade an opaque cover instead.
struct ToastView: View {
    let toast: Toast
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[2]) {
            switch toast.preset {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.colors.success)
            case .error: Image(systemName: "xmark.circle.fill").foregroundStyle(theme.colors.destroy)
            case .warning:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(red: 1, green: 159 / 255, blue: 10 / 255))
            case .none: EmptyView()
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(toast.title).font(.heebo(15, weight: .semibold, relativeTo: .subheadline))
                if let message = toast.message, !message.isEmpty {
                    Text(message).font(.heebo(13, relativeTo: .footnote)).foregroundStyle(theme.colors.label)
                }
            }
        }
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(theme.colors.text)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.horizontal, Spacing[4])
        .padding(.vertical, Spacing[2] + 2)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, Spacing[4])
        .padding(.top, Spacing[1])
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .onAppear {
            AccessibilityNotification.Announcement([toast.title, toast.message].compactMap(\.self).joined(separator: ", "))
                .post()
        }
    }
}

#Preview("Toast") {
    @Previewable @State var presenter = ToastPresenter()
    VStack(spacing: Spacing[3]) {
        Button("Added to favorites") { presenter.show("Added to favorites") }
        Button("Error") { presenter.show("Couldn't find a route", message: "Try another station", preset: .error) }
        Button("Plain") { presenter.show("Saved", preset: .none, duration: 1.5) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(SemanticColors.base.background)
    .toastHost(presenter)
}
