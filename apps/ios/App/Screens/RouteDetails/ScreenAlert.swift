import BetterRailUI
import SwiftUI

/// An alert a screen shows: a title, maybe a message, and OK, or Cancel with a Settings or confirm button (RN's
/// `Alert.alert` calls).
struct ScreenAlert: Identifiable {
    enum Action {
        case ok
        /// Cancel, and Settings opens the app's settings
        case openSettings
        /// Cancel, and a button that runs `perform`
        case confirm(String, perform: () -> Void)
    }

    let id = UUID()
    var title: String
    var message: String?
    var action: Action = .ok
}

extension View {
    func screenAlert(_ alert: Binding<ScreenAlert?>) -> some View {
        modifier(ScreenAlertModifier(alert: alert))
    }
}

private struct ScreenAlertModifier: ViewModifier {
    @Binding var alert: ScreenAlert?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert(
            alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
            presenting: alert
        ) { alert in
            switch alert.action {
            case .ok:
                Button(Localized.string("common.ok")) {}
            case .openSettings:
                Button(Localized.string("common.cancel"), role: .cancel) {}
                Button(Localized.string("settings.title")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            case .confirm(let title, let perform):
                Button(Localized.string("common.cancel"), role: .cancel) {}
                Button(title, action: perform)
            }
        } message: { alert in
            if let message = alert.message { Text(message) }
        }
    }
}
