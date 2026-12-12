import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

/// The screens whose `StationHeader` holds still between them
enum PinnedHeaderRole {
    case routeList, routeDetails
}

extension StationHeader {
    /// RN's shared route header (`route-details-header.tsx`): while route details pushes over the route list or pops
    /// back to it, the photo and the stations stay in place and only the content below them moves.
    ///
    /// For the transition, a copy of the header is drawn over both screens but under the navigation bar, so the bar's
    /// glass items keep sampling the photo. Each screen hides its own header meanwhile; at rest the screens own their
    /// headers again (and VoiceOver reads only theirs). The copy needs the same stations and photo height on both
    /// screens and a photo; otherwise, and while VoiceOver runs, the push is the standard one.
    /// - Parameter role: nil leaves the header as it is (the active ride)
    @ViewBuilder func pinned(as role: PinnedHeaderRole?) -> some View {
        if let role {
            modifier(
                PinnedHeaderModifier(
                    role: role,
                    header: PinnedHeader(originId: originId, destinationId: destinationId, photoHeight: photoHeight)))
        } else {
            self
        }
    }
}

private struct PinnedHeader: Equatable {
    let originId: String
    let destinationId: String
    let photoHeight: CGFloat
}

private struct PinnedHeaderModifier: ViewModifier {
    let role: PinnedHeaderRole
    let header: PinnedHeader

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @State private var isCovered = false

    func body(content: Content) -> some View {
        content
            .opacity(isCovered ? 0 : 1)
            .background {
                PinAnchor(
                    role: role, header: header, theme: theme, language: language,
                    onCover: { covered in
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { isCovered = covered }
                    }
                )
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
    }
}

/// A child controller of the screen's, to hear its navigation transitions start
private struct PinAnchor: UIViewControllerRepresentable {
    let role: PinnedHeaderRole
    let header: PinnedHeader
    let theme: AppTheme
    let language: AppLanguage
    let onCover: (Bool) -> Void

    func makeUIViewController(context: Context) -> PinAnchorController { PinAnchorController() }

    func updateUIViewController(_ controller: PinAnchorController, context: Context) {
        controller.role = role
        controller.header = header
        controller.theme = theme
        controller.language = language
        controller.colorScheme = context.environment.colorScheme
        controller.onCover = onCover
    }
}

private final class PinAnchorController: UIViewController {
    var role = PinnedHeaderRole.routeList
    var header = PinnedHeader(originId: "", destinationId: "", photoHeight: 0)
    var theme = AppTheme.default
    var language = AppLanguage.hebrew
    var colorScheme = ColorScheme.light
    var onCover: (Bool) -> Void = { _ in }

    override func loadView() {
        view = UIView()
        view.isUserInteractionEnabled = false
        view.isHidden = true
    }

    /// The controller the navigation controller pushed: this one's ancestor right under it
    var screen: UIViewController? {
        var controller: UIViewController = self
        while let parent = controller.parent {
            if parent is UINavigationController { return controller }
            controller = parent
        }
        return nil
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        transitionWillBegin()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        transitionWillBegin()
    }

    private func transitionWillBegin() {
        guard let navigationController else { return }
        HeaderPin.of(navigationController).transitionWillBegin(anchor: self)
    }
}

/// One navigation controller's header copy
@MainActor
private final class HeaderPin {
    private static var pins: [ObjectIdentifier: HeaderPin] = [:]

    static func of(_ navigationController: UINavigationController) -> HeaderPin {
        pins = pins.filter { $0.value.navigationController != nil }
        if let pin = pins[ObjectIdentifier(navigationController)] { return pin }
        let pin = HeaderPin(navigationController)
        pins[ObjectIdentifier(navigationController)] = pin
        return pin
    }

    private weak var navigationController: UINavigationController?
    private var anchors: [Weak] = []
    private var covered: [Weak] = []
    private var overlay: PinnedHeaderOverlay?

    private init(_ navigationController: UINavigationController) {
        self.navigationController = navigationController
    }

    func transitionWillBegin(anchor: PinAnchorController) {
        anchors.removeAll { $0.value == nil || $0.value === anchor }
        anchors.append(Weak(anchor))
        // The appearing and the disappearing screen both report the transition
        guard covered.isEmpty, let navigationController, let transition = navigationController.transitionCoordinator,
            transition.isAnimated, !UIAccessibility.isVoiceOverRunning,
            let from = transition.viewController(forKey: .from).flatMap(anchor(of:)),
            let to = transition.viewController(forKey: .to).flatMap(anchor(of:)),
            Set([from.role, to.role]) == [.routeList, .routeDetails], from.header == to.header,
            StationPhotos.assetName(for: from.header.originId) != nil,
            navigationController.navigationBar.superview === navigationController.view
        else { return }

        let overlay = overlay ?? PinnedHeaderOverlay()
        self.overlay = overlay
        overlay.show(from, in: navigationController)
        covered = [Weak(from), Weak(to)]
        setCovered(true)
        transition.animate(alongsideTransition: nil) { [weak self] _ in self?.transitionDidEnd() }
    }

    private func transitionDidEnd() {
        setCovered(false)
        covered = []
        overlay?.removeFromSuperview()
    }

    /// Hides or shows the screens' own headers and draws them now, so they swap with the copy in the same frame: a
    /// frame without either shows a gap, and the two glass pills stacked look darker
    private func setCovered(_ isCovered: Bool) {
        for anchor in covered.compactMap(\.value) {
            anchor.onCover(isCovered)
            anchor.screen?.view.setNeedsLayout()
            anchor.screen?.view.layoutIfNeeded()
        }
    }

    private func anchor(of screen: UIViewController) -> PinAnchorController? {
        anchors.lazy.compactMap(\.value).first { $0.screen === screen }
    }

    private struct Weak {
        weak var value: PinAnchorController?
        init(_ value: PinAnchorController) { self.value = value }
    }
}

/// The header copy: above the screens and under the navigation bar, inert and hidden from VoiceOver
private final class PinnedHeaderOverlay: UIView {
    private let host = UIHostingController(rootView: AnyView(EmptyView()))

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ anchor: PinAnchorController, in navigationController: UINavigationController) {
        let header = anchor.header
        host.overrideUserInterfaceStyle = anchor.colorScheme == .dark ? .dark : .light
        host.rootView = AnyView(
            StationHeader(
                originId: header.originId, destinationId: header.destinationId, photoHeight: header.photoHeight
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .environment(\.appTheme, anchor.theme)
            .appLanguage(anchor.language))
        frame = navigationController.view.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        navigationController.view.insertSubview(self, belowSubview: navigationController.navigationBar)
        // Drawn now, in the transition's first frame
        layoutIfNeeded()
    }
}
