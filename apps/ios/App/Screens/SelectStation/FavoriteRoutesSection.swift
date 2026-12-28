import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

/// `favorite-routes.tsx`: the favorite routes, or an empty state. "Reorder" in a route's context menu shows drag handles
/// until Done; each route's menu also renames and removes it.
struct FavoriteRoutesSection: View {
    let routes: [FavoriteRoute]
    var onPick: (FavoriteRoute) -> Void = { _ in }
    var onRename: (FavoriteRoute, String) -> Void = { _, _ in }
    var onRemove: (FavoriteRoute) -> Void = { _ in }
    var onReorder: ([String]) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.stationPickerMargin) private var margin
    @State private var isEditing = false
    // The drag: the order while it runs, the dragged route, and how far it is from its current slot
    @State private var dragOrder: [FavoriteRoute]?
    @State private var dragged: String?
    @State private var dragOffset: CGFloat = 0
    @State private var dragShift: CGFloat = 0
    @State private var heights: [String: CGFloat] = [:]
    @State private var dragSteps = 0

    private static let rowGap = Spacing[4]

    private var canReorder: Bool { routes.count > 1 }
    private var editing: Bool { isEditing && canReorder }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: Localized.string("favorites.title")) {
                if editing {
                    Button {
                        isEditing = false
                    } label: {
                        Text(Localized.string("common.done"))
                            .font(theme.buttonFont(size: 16, weight: .semibold))
                            .foregroundStyle(theme.colors.link)
                    }
                    .buttonStyle(PressedOpacityButtonStyle(opacity: 0.4))
                    .accessibilityIdentifier("favorites-done-button")
                }
            }
            Group {
                if routes.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .padding(.top, Spacing[3])
            .padding(.bottom, Spacing[4])
            .padding(.horizontal, margin)
        }
        .padding(.top, Spacing[4] + 2)
        .haptic(.selection, trigger: dragSteps)
        .animation(.snappy(duration: 0.25), value: editing)
    }

    private var list: some View {
        VStack(spacing: Self.rowGap) {
            ForEach(dragOrder ?? routes) { route in
                let isDragged = dragged == route.id
                FavoriteRouteBox(
                    route: route, isEditing: editing, canReorder: canReorder,
                    onPick: { onPick(route) },
                    onRename: { onRename(route, $0) },
                    onRemove: { onRemove(route) },
                    onStartReorder: { isEditing = true },
                    onDrag: { dragChanged(id: route.id, translation: $0) },
                    onDrop: dragEnded
                )
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[route.id] = $0 }
                .scaleEffect(isDragged ? 1.03 : 1)
                .offset(y: isDragged ? dragOffset : 0)
                .zIndex(isDragged ? 1 : 0)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Image(systemName: "star.fill")
                .resizable()
                .frame(width: 58, height: 55)
                .foregroundStyle(theme.colors.dim)
                .opacity(0.75)
                .padding(.bottom, Spacing[2])
                .accessibilityHidden(true)
            Text(Localized.string("favorites.empty"))
                .font(theme.labelFont(size: 16))
            Text(Localized.string("favorites.emptyDescription"))
                .font(theme.labelFont(size: 14))
        }
        .foregroundStyle(theme.colors.dim)
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing[2] - Spacing[3])
    }

    // MARK: Reorder

    /// Drags a route by its handle; passing a neighbor's middle trades places with it
    private func dragChanged(id: String, translation: CGFloat) {
        if dragged == nil {
            dragOrder = routes
            dragShift = 0
            dragSteps += 1
            withAnimation(.snappy(duration: 0.2)) { dragged = id }
        }
        guard dragged == id, var order = dragOrder, let index = order.firstIndex(where: { $0.id == id }) else {
            return
        }
        dragOffset = translation - dragShift
        if dragOffset > 0, index + 1 < order.count {
            let step = (heights[order[index + 1].id] ?? 0) + Self.rowGap
            if dragOffset > step / 2 {
                withAnimation(.snappy(duration: 0.25)) {
                    order.swapAt(index, index + 1)
                    dragOrder = order
                    dragShift += step
                    dragOffset -= step
                }
                dragSteps += 1
            }
        } else if dragOffset < 0, index > 0 {
            let step = (heights[order[index - 1].id] ?? 0) + Self.rowGap
            if -dragOffset > step / 2 {
                withAnimation(.snappy(duration: 0.25)) {
                    order.swapAt(index, index - 1)
                    dragOrder = order
                    dragShift -= step
                    dragOffset += step
                }
                dragSteps += 1
            }
        }
    }

    private func dragEnded() {
        let order = dragOrder
        if let order, order.map(\.id) != routes.map(\.id) { onReorder(order.map(\.id)) }
        // The store has the new order by now, so it takes over from the drag's
        withAnimation(.snappy(duration: 0.25)) {
            dragged = nil
            dragOffset = 0
            dragOrder = nil
        }
    }
}

/// `favorite-route-box.tsx`: the route over the origin's blurred photo, with its label.
private struct FavoriteRouteBox: View {
    let route: FavoriteRoute
    let isEditing: Bool
    let canReorder: Bool
    var onPick: () -> Void
    var onRename: (String) -> Void
    var onRemove: () -> Void
    var onStartReorder: () -> Void
    /// The handle's vertical drag, as its distance from where it started
    var onDrag: (CGFloat) -> Void
    var onDrop: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsRename = false
    @State private var labelDraft = ""
    @State private var showsRemoveConfirmation = false

    private var stations: Stations { (try? Stations.current.get()) ?? Stations([]) }

    var body: some View {
        Button(action: onPick) { box }
            .buttonStyle(.unstyled)  // The context menu owns the long press; the system lift is the press feedback, as in RN
            .disabled(isEditing)
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 12))
            .contextMenu { if !isEditing { menu } }
            .accessibilityIdentifier("favorite-route-\(route.id)")
            // Outside the button, which is disabled while the handles show
            .overlay(alignment: .trailing) {
                if isEditing { handle.transition(.opacity) }
            }
            .alert(Localized.string("favorites.renamePromptTitle"), isPresented: $showsRename) {
                TextField("", text: $labelDraft)
                Button(Localized.string("common.cancel"), role: .cancel) {}
                Button(Localized.string("common.save")) { onRename(labelDraft) }
            }
            .alert(Localized.string("favorites.delete"), isPresented: $showsRemoveConfirmation) {
                Button(Localized.string("common.delete"), role: .destructive, action: onRemove)
                Button(Localized.string("common.cancel"), role: .cancel) {}
            } message: {
                Text(Localized.string("common.areYouSure"))
            }
    }

    @ViewBuilder private var menu: some View {
        Button(
            Localized.string(route.label?.isEmpty == false ? "favorites.changeLabel" : "favorites.addLabel"),
            systemImage: "pencil"
        ) {
            labelDraft = route.label ?? ""
            showsRename = true
        }
        // Menu icons take the label color, not the screen's accent tint
        .tint(.primary)
        if canReorder {
            Button(Localized.string("favorites.reorder"), systemImage: "arrow.up.arrow.down", action: onStartReorder)
                .tint(.primary)
        }
        Button(Localized.string("favorites.delete"), systemImage: "star.slash", role: .destructive) {
            showsRemoveConfirmation = true
        }
        .tint(.red)
    }

    private var scale: CGFloat { Typography.fontScale(dynamicTypeSize) }

    private var box: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label = route.label, !label.isEmpty {
                Text(label)
                    .font(theme.subheadingFont(size: 20))
                    .foregroundStyle(theme.colors.whiteText)
                    .padding(.bottom, Spacing[2])
            }
            VStack(alignment: .leading, spacing: Spacing[3]) {
                stationRow(route.originId, isOrigin: true)
                stationRow(route.destinationId, isOrigin: false)
            }
            .accessibilityElement(children: .combine)
            .backgroundPreferenceValue(StopCircleCenters.self) { centers in
                // The line joins the two stops' circles, under them. Drawn from where the circles landed, as
                // the rows' height follows the font, not RN's fixed offsets. Only the heights are measured: the
                // leading padding keeps the line under the circles in RTL too
                GeometryReader { proxy in
                    if centers.count == 2 {
                        let top = proxy[centers[0]].y, bottom = proxy[centers[1]].y
                        Rectangle()
                            .fill(Color(white: 0.827))
                            .frame(width: 2.5 * scale, height: max(bottom - top, 0))
                            .shadow(color: .black.opacity(0.5), radius: 4)
                            .padding(.leading, (14 - 2.5) * scale / 2)
                            .padding(.top, top)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing[3])
        .padding(.trailing, isEditing ? 44 : 0)
        .background {
            StationPhoto(stationId: route.originId)
                .blur(radius: 6, opaque: true)
                .overlay { Color(white: 0.067).opacity(0.6) }
                .clipShape(.rect(cornerRadius: 10))
        }
        // The photo overflows its frame until clipped; keep taps inside the box
        .contentShape(.rect(cornerRadius: 10))
    }

    private func stationRow(_ stationId: String, isOrigin: Bool) -> some View {
        HStack(spacing: Spacing[2]) {
            Circle()
                .fill(isOrigin ? AnyShapeStyle(theme.colors.secondary) : AnyShapeStyle(Color.white))
                .overlay { Circle().strokeBorder(isOrigin ? Color.white : Color(white: 0.827), lineWidth: 2) }
                .frame(width: 14 * scale, height: 14 * scale)
                .shadow(color: .black.opacity(0.5), radius: 4)
                .anchorPreference(key: StopCircleCenters.self, value: .center) { [$0] }
            Text(stations[stationId]?.name(in: language) ?? "")
                .font(theme.subheadingFont(size: 16.5, weight: .medium))
                .foregroundStyle(theme.colors.whiteText)
                .shadow(color: .black.opacity(0.5), radius: 6)
        }
    }

    private var handle: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 2)
                    .fill(theme.colors.whiteText)
                    .frame(width: 20, height: 2.5)
                    .opacity(0.85)
            }
        }
        .padding(Spacing[2])
        .frame(width: 56)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .gesture(HandlePan(onChanged: onDrag, onEnded: onDrop))
        .accessibilityLabel(Localized.string("favorites.reorderHandle"))
        .accessibilityIdentifier("favorite-route-handle-\(route.id)")
    }
}

/// The centers of a favorite's two stop circles, origin first
private struct StopCircleCenters: PreferenceKey {
    static let defaultValue: [Anchor<CGPoint>] = []
    static func reduce(value: inout [Anchor<CGPoint>], nextValue: () -> [Anchor<CGPoint>]) {
        value += nextValue()
    }
}

#Preview("Favorites") {
    @Previewable @State var routes = [
        FavoriteRoute(originId: "3700", destinationId: "680", label: "Work"),
        FavoriteRoute(originId: "2300", destinationId: "4600"),
        FavoriteRoute(originId: "8700", destinationId: "3500"),
    ]
    ScrollView {
        FavoriteRoutesSection(
            routes: routes,
            onReorder: { ids in routes = ids.compactMap { id in routes.first { $0.id == id } } })
        FavoriteRoutesSection(routes: [])
    }
    .appLanguage(.english)
}

/// The reorder handle's drag. A UIKit pan, so the scroll view waits for it instead of scrolling the list
private struct HandlePan: UIGestureRecognizerRepresentable {
    var onChanged: (CGFloat) -> Void
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: onChanged(pan.translation(in: nil).y)
        case .ended, .cancelled, .failed: onEnded()
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other.view is UIScrollView
        }
    }
}
