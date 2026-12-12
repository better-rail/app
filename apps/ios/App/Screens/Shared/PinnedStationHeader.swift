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
    /// For the transition, a copy of the header is shown over both screens but under the navigation bar, so the bar's
    /// glass items keep sampling the photo. The copy is opaque wherever the screens' headers draw, so they stay as they
    /// are under it, and it's drawn ahead of time from the decoded photo: starting and ending the transition only shows
    /// and hides it. It's hidden from VoiceOver, which reads the screens' own headers. The copy needs the same stations
    /// and photo height on both screens and a photo; otherwise the push is the standard one.
    /// - Parameter role: nil leaves the header as it is (the active ride)
    @ViewBuilder func pinned(as role: PinnedHeaderRole?) -> some View {
        if let role {
            background {
                PinAnchor(
                    role: role,
                    header: PinnedHeader(originId: originId, destinationId: destinationId, photoHeight: photoHeight)
                )
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
        } else {
            self
        }
    }
}

private struct PinnedHeader: Hashable {
    let originId: String
    let destinationId: String
    let photoHeight: CGFloat
}

/// What the copy is drawn from
private struct CopyKey: Hashable {
    let header: PinnedHeader
    let theme: AppTheme
    let language: AppLanguage
    let isDark: Bool
}

/// A child controller of the screen's, to hear its navigation transitions start
private struct PinAnchor: UIViewControllerRepresentable {
    let role: PinnedHeaderRole
    let header: PinnedHeader

    func makeUIViewController(context: Context) -> PinAnchorController { PinAnchorController() }

    func updateUIViewController(_ controller: PinAnchorController, context: Context) {
        let environment = context.environment
        controller.role = role
        controller.key = CopyKey(
            header: header, theme: environment.appTheme, language: environment.appLanguage,
            isDark: environment.colorScheme == .dark)
        controller.prepareCopy()
    }
}

private final class PinAnchorController: UIViewController {
    var role = PinnedHeaderRole.routeList
    var key: CopyKey?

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

    /// The route list draws the copy while it shows, off the transition's first frame
    func prepareCopy() {
        guard role == .routeList, let key, let navigationController else { return }
        HeaderPin.of(navigationController).prepare(key)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        prepareCopy()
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
    private let overlay = PinnedHeaderOverlay()
    private var isShowing = false

    private init(_ navigationController: UINavigationController) {
        self.navigationController = navigationController
    }

    /// Draws the copy for `key`, hidden
    func prepare(_ key: CopyKey) {
        guard let navigationController, navigationController.navigationBar.superview === navigationController.view,
            !isShowing
        else { return }
        overlay.prepare(key, in: navigationController)
    }

    func transitionWillBegin(anchor: PinAnchorController) {
        anchors.removeAll { $0.value == nil || $0.value === anchor }
        anchors.append(Weak(anchor))
        // The appearing and the disappearing screen both report the transition
        guard !isShowing, let navigationController, let transition = navigationController.transitionCoordinator,
            transition.isAnimated,
            let from = transition.viewController(forKey: .from).flatMap(anchor(of:)),
            let to = transition.viewController(forKey: .to).flatMap(anchor(of:)),
            Set([from.role, to.role]) == [.routeList, .routeDetails], let key = from.key, key == to.key,
            StationPhotos.assetName(for: key.header.originId) != nil,
            navigationController.navigationBar.superview === navigationController.view
        else { return }

        // Already drawn, unless the list's header changed since
        overlay.prepare(key, in: navigationController)
        isShowing = true
        overlay.setShown(true)
        transition.animate(alongsideTransition: nil) { [weak self] _ in
            self?.isShowing = false
            self?.overlay.setShown(false)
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
    private var key: CopyKey?

    init() {
        super.init(frame: .zero)
        isHidden = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func prepare(_ key: CopyKey, in navigationController: UINavigationController) {
        withoutAnimation {
            let container = navigationController.view!
            let bar = navigationController.navigationBar
            if superview !== container || container.subviews.firstIndex(of: self) != container.subviews.firstIndex(of: bar).map({ $0 - 1 }) {
                container.insertSubview(self, belowSubview: bar)
            }
            if frame != container.bounds {
                frame = container.bounds
                host.view.frame = bounds
            }
            guard key != self.key else { return }
            self.key = key
            let header = key.header
            // Decoded now, so the copy's first frame doesn't wait for (or skip) the photo
            let photo = StationPhotos.uiImage(for: header.originId)?.preparingForDisplay()
            host.overrideUserInterfaceStyle = key.isDark ? .dark : .light
            host.rootView = AnyView(
                StationHeader(
                    originId: header.originId, destinationId: header.destinationId, photoHeight: header.photoHeight,
                    preparedPhoto: photo, isOpaque: true
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .environment(\.appTheme, key.theme)
                .appLanguage(key.language))
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
        }
    }

    func setShown(_ isShown: Bool) {
        withoutAnimation { isHidden = !isShown }
    }

    /// Showing and hiding happen inside UIKit's transition, whose animations mustn't reach the copy
    private func withoutAnimation(_ body: () -> Void) {
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            body()
            CATransaction.commit()
        }
    }
}
