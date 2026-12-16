import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A short message over the screen, replacing RN's Burnt `alert` / `toast`.
public struct Toast: Identifiable, Equatable, Sendable {
    public enum Preset: Equatable, Sendable {
        case done, error
        /// Burnt's custom alert with an orange warning triangle (the route list's warning)
        case warning
        /// An SF Symbol in a color of its own
        case symbol(String, Color)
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
        // Pops out of the Dynamic Island, or drops in from the top with a lighter settle
        withAnimation(ToastHost.island != nil ? .spring(duration: 0.55, bounce: 0.3) : .spring(duration: 0.5, bounce: 0.2)) {
            current = toast
        }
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
        // Pulled back into the island; off the top, it speeds up so it doesn't crawl past the status bar
        withAnimation(
            ToastHost.island != nil ? .spring(duration: 0.4, bounce: 0) : .timingCurve(0.45, 0, 0.9, 0.6, duration: 0.3)
        ) { current = nil }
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

struct ToastHost: ViewModifier {
    let presenter: ToastPresenter
    /// In the window: the top of the sheet this host is in (0 on a full screen), where the toast is laid out (under the
    /// bar; its width is the host's), and the glass toast's size. None moves with the toast's offsets.
    @State private var sheetTop: CGFloat = 0
    @State private var slot = CGRect(x: 0, y: 106, width: 400, height: 0)
    @State private var toastSize = CGSize(width: 200, height: 44)

    /// The navigation bar's row, where the toast sits between the bar's buttons
    static let barRowHeight: CGFloat = 44

    func body(content: Content) -> some View {
        let rowTop = max(sheetTop, Self.statusBarHeight ?? 0)
        let restOffset = rowTop + max(0, (Self.barRowHeight - toastSize.height) / 2) - slot.minY
        // On a full screen of a phone with a Dynamic Island, the toast is born out of it
        let island = sheetTop == 0 ? Self.island : nil
        content
            .environment(\.toastPresenter, presenter)
            #if os(iOS)
            .background { SheetTopReader { sheetTop = $0 } }
            #endif
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .top) {
                    Color.clear.frame(height: 0)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { slot = $0 }
                    if island == nil, let toast = presenter.current {
                        ToastView(toast: toast)
                            .id(toast.id)
                            .onTapGesture { presenter.dismiss() }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { toastSize = $0 }
                            // Moves, never fades: glass under a fading ancestor can stop rendering
                            // (glass-under-faded-ancestor)
                            .offset(y: restOffset)
                            .transition(.offset(y: sheetTop - (rowTop + Self.barRowHeight + 10)))
                    }
                }
            }
            #if os(iOS)
            // Drawn in a window over the status bar, so it stays put and finishes its exit when the screen leaves
            .onChange(of: presenter.current?.id) {
                guard let island, presenter.current != nil else { return }
                IslandToastWindow.show(presenter, island: island, rest: CGPoint(x: slot.midX, y: rowTop + Self.barRowHeight / 2))
            }
            // As the screen starts to leave, not once it's gone
            .background {
                WillDisappearReader { if island != nil, presenter.current != nil { presenter.dismiss() } }
                    .frame(width: 0, height: 0)
            }
            #endif
            .sensoryFeedback(trigger: presenter.current?.id) { _, _ in
                switch presenter.current?.preset {
                case .done: .success
                case .error: .error
                case .warning: .warning
                case .symbol?, .none?, nil: nil
                }
            }
    }
}

/// A black drop that oozes out of the Dynamic Island, snaps free and lands in the bar's row as a pill holding the
/// toast's text, then is sucked back in. The island and the drop are drawn as metaballs (blurred, then cut at half
/// alpha), so they stay joined by a stretching neck until they part.
private struct IslandToast: View {
    let presenter: ToastPresenter
    /// In the window: the island and where the pill rests
    let island: CGRect
    let rest: CGPoint
    /// The pill's frame while it takes touches, or `.null`
    let onHitRect: (CGRect) -> Void
    /// Once the exit is done
    let onIdle: () -> Void

    @State private var shown: Toast?
    @State private var leaving = false
    @State private var trigger = 0
    @State private var textSize = CGSize.zero
    @State private var waitsForSize = false

    private static let padding = CGSize(width: 18, height: 10)
    /// Well inside the island, so the drawn copy never shows past the real one: the iPhone 18 Pro's is only ~95pt wide
    private var core: CGRect { CGRect(x: island.midX - 40, y: island.midY - 13, width: 80, height: 26) }
    private var restSize: CGSize {
        CGSize(width: textSize.width + 2 * Self.padding.width, height: max(38, textSize.height + 2 * Self.padding.height))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let toast = shown {
                // Measured first, so the pill knows where it lands
                IslandToastText(toast: toast, announces: false)
                    .fixedSize()
                    .hidden()
                    .accessibilityHidden(true)
                    .id(toast.id)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        textSize = size
                        guard waitsForSize else { return }
                        waitsForSize = false
                        // A frame later, so a new animator draws the drop inside the island first
                        Task { trigger += 1 }
                    }
                KeyframeAnimator(initialValue: Drop(inside: core), trigger: trigger) { drop in
                    ZStack(alignment: .topLeading) {
                        Canvas { context, _ in
                            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
                            context.addFilter(.blur(radius: 7))
                            context.drawLayer { layer in
                                layer.fill(Capsule().path(in: core), with: .color(.black))
                                layer.fill(Capsule().path(in: drop.rect(x: rest.x)), with: .color(.black))
                            }
                        }
                        .allowsHitTesting(false)
                        IslandToastText(toast: toast)
                            .fixedSize()
                            .opacity(drop.text)
                            .blur(radius: (1 - drop.text) * 4)
                            .scaleEffect(0.85 + 0.15 * drop.text)
                            .position(x: rest.x, y: rest.y)
                            .allowsHitTesting(false)
                    }
                } keyframes: { _ in keyframes }
                .frame(width: island.midX * 2, height: rest.y + restSize.height + 40)
                Capsule()
                    .fill(.clear)
                    .contentShape(Capsule())
                    .frame(width: restSize.width, height: restSize.height)
                    .position(rest)
                    // On touch-down, so it snaps back at once
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                        if !leaving { presenter.dismiss() }
                    })
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: leaving ? CGRect.null : pillRect, initial: true) { _, rect in onHitRect(rect) }
        .onChange(of: presenter.current?.id, initial: true) {
            if let toast = presenter.current {
                shown = toast
                leaving = false
                // Starts once the new text is measured
                waitsForSize = true
            } else if shown != nil, !leaving {
                leaving = true
                trigger += 1
                let id = shown?.id
                Task {
                    // Give the 0.36s exit a couple of frames to finish
                    try? await Task.sleep(for: .seconds(0.4))
                    guard leaving, shown?.id == id else { return }
                    shown = nil
                    onIdle()
                }
            }
        }
    }

    private var pillRect: CGRect {
        shown == nil
            ? .null
            : CGRect(
                x: rest.x - restSize.width / 2, y: rest.y - restSize.height / 2, width: restSize.width,
                height: restSize.height)
    }

    /// Each run starts from the animator's initial value, so move each track to its starting point first.
    @KeyframesBuilder<Drop> private var keyframes: some Keyframes<Drop> {
        let start = Drop(inside: core)
        KeyframeTrack(\.y) {
            if leaving {
                MoveKeyframe(rest.y)
                // Lift as the pill balls up, still gaining speed as it disappears
                CubicKeyframe(rest.y - 5, duration: 0.18, startVelocity: 0, endVelocity: -85)
                CubicKeyframe(start.y, duration: 0.18, startVelocity: -85, endVelocity: -430)
            } else {
                MoveKeyframe(start.y)
                // Accelerate through the neck, then give a little on landing
                CubicKeyframe(rest.y - 17, duration: 0.2, startVelocity: 0, endVelocity: 345)
                CubicKeyframe(rest.y + 2, duration: 0.1, startVelocity: 345, endVelocity: 0)
                CubicKeyframe(rest.y, duration: 0.14, startVelocity: 0, endVelocity: 0)
            }
        }
        KeyframeTrack(\.width) {
            if leaving {
                MoveKeyframe(restSize.width)
                CubicKeyframe(restSize.width * 0.9, duration: 0.08, startVelocity: 0, endVelocity: -3 * restSize.width)
                CubicKeyframe(30, duration: 0.14, startVelocity: -3 * restSize.width, endVelocity: 0)
                CubicKeyframe(start.width, duration: 0.14, startVelocity: 0, endVelocity: 0)
            } else {
                MoveKeyframe(start.width)
                // Turn the tall drop sideways just before it lands
                CubicKeyframe(29, duration: 0.2, endVelocity: 0)
                CubicKeyframe(38, duration: 0.08, startVelocity: 0, endVelocity: 225)
                SpringKeyframe(restSize.width, duration: 0.38, spring: Spring(duration: 0.3, bounce: 0))
            }
        }
        KeyframeTrack(\.height) {
            if leaving {
                MoveKeyframe(restSize.height)
                CubicKeyframe(36, duration: 0.22, endVelocity: 0)
                CubicKeyframe(start.height, duration: 0.14, startVelocity: 0, endVelocity: 0)
            } else {
                MoveKeyframe(start.height)
                CubicKeyframe(36, duration: 0.2, endVelocity: 0)
                CubicKeyframe(29, duration: 0.08, startVelocity: 0, endVelocity: 0)
                SpringKeyframe(restSize.height, duration: 0.3, spring: Spring(duration: 0.24, bounce: 0))
            }
        }
        KeyframeTrack(\.text) {
            if leaving {
                MoveKeyframe(1)
                CubicKeyframe(0, duration: 0.08)
            } else {
                MoveKeyframe(0)
                LinearKeyframe(0, duration: 0.4)
                CubicKeyframe(1, duration: 0.14)
            }
        }
    }
}

#if os(iOS)
/// The window over the status bar that draws island toasts. It takes touches only on the pill and hides while idle, so
/// it doesn't decide the status bar's style.
@MainActor
enum IslandToastWindow {
    @Observable @MainActor
    fileprivate final class Model {
        var presenter: ToastPresenter?
        var island: CGRect = .zero
        var rest: CGPoint = .zero
    }

    private final class Window: UIWindow {
        var hitRect: CGRect = .null
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            hitRect.contains(point) ? super.hitTest(point, with: event) : nil
        }
    }

    private static var window: Window?
    private static let model = Model()

    static func show(_ presenter: ToastPresenter, island: CGRect, rest: CGPoint) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        if window?.windowScene !== scene {
            let host = UIHostingController(rootView: IslandToastRoot(model: model))
            host.view.backgroundColor = .clear
            let window = Window(windowScene: scene)
            window.windowLevel = .statusBar + 1
            window.rootViewController = host
            self.window = window
        }
        model.island = island
        model.rest = rest
        model.presenter = presenter
        window?.isHidden = false
    }

    fileprivate static func setHitRect(_ rect: CGRect) { window?.hitRect = rect }

    fileprivate static func idle(_ presenter: ToastPresenter) {
        guard model.presenter === presenter, presenter.current == nil else { return }
        window?.hitRect = .null
        window?.isHidden = true
    }
}

/// Calls `action` when the screen holding it starts to leave: a push, a pop, a swipe back or a sheet closing
private struct WillDisappearReader: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.action = action }

    final class Controller: UIViewController {
        var action: () -> Void = {}
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            action()
        }
    }
}

private struct IslandToastRoot: View {
    let model: IslandToastWindow.Model

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let presenter = model.presenter {
                IslandToast(
                    presenter: presenter, island: model.island, rest: model.rest,
                    onHitRect: { IslandToastWindow.setHitRect($0) },
                    onIdle: { IslandToastWindow.idle(presenter) }
                )
                .id(ObjectIdentifier(presenter))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }
}
#endif

/// The island drop's animated shape, centered under the island
private struct Drop {
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var text: Double = 0

    init(inside core: CGRect) {
        y = core.midY
        width = core.width * 0.5
        height = core.height * 0.8
    }

    func rect(x: CGFloat) -> CGRect {
        CGRect(x: x - width / 2, y: y - height / 2, width: max(1, width), height: max(1, height))
    }
}

/// The island toast's title and message, white on its black, without a symbol
private struct IslandToastText: View {
    let toast: Toast
    var announces = true

    var body: some View {
        VStack(spacing: 0) {
            Text(toast.title).font(.heebo(15, weight: .semibold, relativeTo: .subheadline))
            if let message = toast.message, !message.isEmpty {
                Text(message).font(.heebo(13, relativeTo: .footnote)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .onAppear {
            guard announces else { return }
            AccessibilityNotification.Announcement([toast.title, toast.message].compactMap(\.self).joined(separator: ", "))
                .post()
        }
    }
}

extension ToastHost {
    /// The Dynamic Island's frame in the window, on a phone that has one, held upright. Its size isn't public: this is the
    /// iPhone 14 Pro–18 Pro pill, its top 48pt above the safe area's.
    @MainActor static var island: CGRect? {
        #if os(iOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard UIDevice.current.userInterfaceIdiom == .phone,
            let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
            scene.effectiveGeometry.interfaceOrientation == .portrait,
            let window = scene.windows.max(by: { $0.safeAreaInsets.top < $1.safeAreaInsets.top }),
            // Notched phones stop at 50
            window.safeAreaInsets.top >= 59
        else { return nil }
        let size = CGSize(width: 126, height: 37)
        return CGRect(
            origin: CGPoint(x: (window.bounds.width - size.width) / 2, y: window.safeAreaInsets.top - 48), size: size)
        #else
        nil
        #endif
    }

    /// The window's top inset: the status bar, or the Dynamic Island's band
    @MainActor static var statusBarHeight: CGFloat? {
        #if os(iOS)
        // The largest, as overlay and keyboard windows can report none
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return windows.map(\.safeAreaInsets.top).max()
        #else
        nil
        #endif
    }
}

#if os(iOS)
/// Reports the top of the modal sheet holding this view, in the window, or 0 outside one. The host's own frame can't tell
/// a sheet from a screen whose content starts below the bar.
private struct SheetTopReader: UIViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> ReaderView { ReaderView() }
    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: ((CGFloat) -> Void)?
        private var reported: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            var responder: UIResponder? = self
            while let next = responder, !(next is UIViewController) { responder = next.next }
            let presented = (responder as? UIViewController)?.presentingViewController?.presentedViewController
            let sheet = presented?.presentationController?.presentedView ?? presented?.view
            let top = sheet.map { $0.convert($0.bounds, to: nil).minY } ?? 0
            guard top != reported else { return }
            reported = top
            DispatchQueue.main.async { [onChange] in onChange?(top) }
        }
    }
}
#endif

/// A glass capsule with the preset's symbol, the title and an optional message.
///
/// Holds glass: never animate the opacity of a container around it; fade an opaque cover instead.
struct ToastView: View {
    static let sidePadding = Spacing[4]
    let toast: Toast
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[2]) {
            ToastSymbol(preset: toast.preset)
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
        .padding(.horizontal, Self.sidePadding)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .onAppear {
            AccessibilityNotification.Announcement([toast.title, toast.message].compactMap(\.self).joined(separator: ", "))
                .post()
        }
    }
}

/// The preset's symbol, in its color
struct ToastSymbol: View {
    let preset: Toast.Preset
    @Environment(\.appTheme) private var theme

    var body: some View {
        switch preset {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.colors.success)
        case .error: Image(systemName: "xmark.circle.fill").foregroundStyle(theme.colors.destroy)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(red: 1, green: 159 / 255, blue: 10 / 255))
        case .symbol(let name, let color): Image(systemName: name).foregroundStyle(color)
        case .none: EmptyView()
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
