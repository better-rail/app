import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

/// A toast over every window, like Burnt's: it stays up while the sheet that showed it closes.
@MainActor
enum OverlayToast {
    private static var window: UIWindow?
    private static let presenter = ToastPresenter()
    private static var hiding: Task<Void, Never>?

    static func show(_ toast: Toast, theme: AppTheme, language: AppLanguage) {
        guard
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
        else { return }
        let root = AnyView(Color.clear.toastHost(presenter).appTheme(theme).appLanguage(language))
        if let window, window.windowScene === scene, let host = window.rootViewController as? UIHostingController<AnyView> {
            host.rootView = root
        } else {
            let host = UIHostingController(rootView: root)
            host.view.backgroundColor = .clear
            let window = UIWindow(windowScene: scene)
            window.windowLevel = .statusBar
            // Taps reach the app underneath
            window.isUserInteractionEnabled = false
            window.rootViewController = host
            self.window = window
        }
        window?.isHidden = false
        presenter.show(toast)
        // Hidden once the toast is gone, so the window doesn't decide the status bar's style
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(toast.duration + 0.5))
            guard !Task.isCancelled else { return }
            window?.isHidden = true
        }
    }
}
