import BetterRailKit
import BetterRailUI
import SwiftUI

/// The split settings' list: the page shown beside it, and how to show another
struct SettingsSplitSelection: Sendable {
    let selected: AppScreen.Settings?
    let select: @MainActor @Sendable (AppScreen.Settings) -> Void
}

extension EnvironmentValues {
    /// Set on the settings list in the split settings; nil in the stack
    @Entry var settingsSplit: SettingsSplitSelection?
}

/// The settings modal: the stack on a phone; on the unfolded iPhone Duo, the list beside the open page. The modal's
/// path holds the open page first, then whatever that page pushed, so folding keeps it as a pushed page.
struct SettingsModalLayout<Stack: View>: View {
    let modalID: PresentedModal.ID
    let close: () -> Void
    @ViewBuilder let stack: Stack

    @Environment(Router.self) private var router
    @State private var isWide: Bool?
    /// The page picked for the rider when the split opened, which folding closes again
    @State private var autoSelected: Route?

    /// The narrowest modal with room for the list and a page beside it: the unfolded Duo on its side (951pt), not
    /// held upright (669pt), where the list would float over the page
    private var splitWidth: CGFloat { 760 }

    var body: some View {
        Group {
            if isWide ?? false {
                SettingsSplitView(modalID: modalID, close: close)
            } else {
                stack
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= splitWidth } action: { wide in
            guard wide != isWide else { return }
            isWide = wide
            layoutChanged(wide: wide)
        }
    }

    private func layoutChanged(wide: Bool) {
        let path = router.modalPath(modalID)
        if wide, path.isEmpty {
            let first = Route.settings(.about)
            autoSelected = first
            router.setModalPath(modalID, [first])
        } else if !wide, let autoSelected, path == [autoSelected] {
            self.autoSelected = nil
            router.setModalPath(modalID, [])
        }
    }
}

/// The list beside the open page, as the main screen's split. Settings opens full screen on the unfolded Duo, so the
/// split gets the window's regular width.
private struct SettingsSplitView: View {
    let modalID: PresentedModal.ID
    let close: () -> Void

    @Environment(Router.self) private var router

    var body: some View {
        let page = router.modalPath(modalID).first
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsScreen()
                .environment(\.settingsSplit, SettingsSplitSelection(selected: page?.settingsPage, select: select))
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: close) {
                            Image(systemName: "xmark").foregroundStyle(Color.primary)
                        }
                        .accessibilityLabel(Localized.string("common.close"))
                    }
                }
                .navigationSplitViewColumnWidth(min: 300, ideal: 320, max: 360)
        } detail: {
            NavigationStack(path: detailPath) {
                Group {
                    if let page { RouteDestination(route: page) }
                }
                .toolbar(removing: .sidebarToggle)
                .navigationDestination(for: Route.self) {
                    RouteDestination(route: $0).tint(Color.primary).toolbar(removing: .sidebarToggle)
                }
            }
            // A new page starts its own stack
            .id(page)
        }
        .navigationSplitViewStyle(.balanced)
        .tint(Color.primary)
    }

    /// What the open page pushed
    private var detailPath: Binding<[Route]> {
        Binding(
            get: { Array(router.modalPath(modalID).dropFirst()) },
            set: { router.setModalPath(modalID, Array(router.modalPath(modalID).prefix(1)) + $0) })
    }

    /// Replaces the open page and whatever it pushed
    private var select: @MainActor @Sendable (AppScreen.Settings) -> Void {
        { [router, modalID] page in
            let route = Route.settings(page)
            guard router.modalPath(modalID) != [route] else { return }
            router.setModalPath(modalID, [route])
        }
    }
}

extension Route {
    fileprivate var settingsPage: AppScreen.Settings? {
        if case .settings(let page) = self { page } else { nil }
    }
}
