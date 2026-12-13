import BetterRailKit
import BetterRailUI
import SwiftUI

/// `planner-screen.tsx`'s content: the title, the two station cards with the swap button between them, the date field
/// and "Find Routes". The screen's header items live in `PlannerScreen`'s toolbar.
struct PlannerContent: View {
    let origin: Station?
    let destination: Station?
    /// "Leave At" or "Arrive At"
    let dateTypeTitle: String
    /// nil while the planned time is now
    let dateLabel: String?
    /// The "Background Pattern" setting
    var showsThemeBackground = false
    /// Off in the map layout, where the title stands in the navigation bar
    var showsTitle = true
    var onSelectStation: (_ isOrigin: Bool) -> Void = { _ in }
    /// Swaps the stored stations; the cards' glide is the content's own
    var onSwap: (_ byFling: Bool) -> Void = { _ in }
    var onOpenDatePicker: () -> Void = {}
    var onResetDate: () -> Void = {}
    var onFind: () -> Void = {}
    /// The rider's lines' disruptions, worst first, for the banner over the title
    var disruptions: [UserDisruption] = []
    var onOpenDisruption: (UserDisruption) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.screenHeight) private var screenHeight
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swap = StationSwap()
    /// Each card slot's top, upper (true) and lower; the glide runs between them
    @State private var slots: [Bool: CGFloat] = [:]
    @State private var swaps = 0
    @State private var flingOffset: CGFloat = 0
    /// A horizontal drag cancels the tap it started on, as RN's pan gesture does
    @State private var lastHorizontalDrag = Date.distantPast

    private var canSwap: Bool { origin != nil && destination != nil }
    private var canFind: Bool { canSwap && origin?.id != destination?.id }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !disruptions.isEmpty {
                    ServiceDisruptionBanner(disruptions: disruptions, onOpen: onOpenDisruption)
                        .padding(.bottom, Spacing[3])
                }
                if showsTitle {
                    Text(Localized.string("plan.title"))
                        .textPreset(.header)
                        .padding(.bottom, 3)
                        .accessibilityAddTraits(.isHeader)
                }

                fieldLabel(Localized.string("plan.origin"))
                card(upper: true)
                    .padding(.bottom, Spacing[4])

                swapButton

                fieldLabel(Localized.string("plan.destination"))
                card(upper: false)
                    .padding(.bottom, Spacing[4])

                fieldLabel(dateTypeTitle)
                PlannerDateField(label: dateLabel, onOpen: tap(onOpenDatePicker), onReset: tap(onResetDate))
                    .padding(.bottom, Spacing[5])

                Button(Localized.string("plan.find"), action: tap(onFind))
                    .buttonStyle(.themedGlass())
                    .disabled(!canFind)
                    .accessibilityIdentifier("find-routes-button")
            }
            .padding(.horizontal, Spacing[4])
            // RN's in-content header row ends 10pt above where the navigation bar does
            .padding(.top, -6)
            .padding(.bottom, Spacing[4])
            .coordinateSpace(.named(Self.space))
        }
        // RN's planner doesn't scroll at all, so it never shows one
        .scrollIndicators(.hidden)
        .offset(x: flingOffset)
        .simultaneousGesture(fling)
        .background {
            ZStack {
                Rectangle().fill(theme.colors.background)
                ThemeBackground(isVisible: showsThemeBackground)
            }
            .ignoresSafeArea()
        }
        .haptic(.impactMedium, trigger: swaps)
    }

    /// Ignores the tap a fling ended on
    private func tap(_ action: @escaping () -> Void) -> () -> Void {
        { if Date.now.timeIntervalSince(lastHorizontalDrag) > 0.4 { action() } }
    }

    nonisolated private static let space = "planner"

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .textPreset(.fieldLabel)
            .padding(.bottom, Spacing[1])
    }

    // MARK: Station cards

    private func card(upper: Bool) -> some View {
        let isOrigin = swap.holdsOrigin(upper: upper)
        let station = isOrigin ? origin : destination
        // The slot doesn't move; the card glides inside it
        return ZStack {
            Button(action: tap { onSelectStation(isOrigin) }) {
                StationCard(station: station)
            }
            .buttonStyle(ScaleButtonStyle())
            .accessibilityIdentifier("planner-\(isOrigin ? "origin" : "destination")-card")
            .modifier(
                GlideEffect(
                    progress: swap.progress, distance: (slots[false] ?? 0) - (slots[true] ?? 0),
                    direction: upper ? 1 : -1, midScale: upper ? 0.94 : 1.02)
            )
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { slots[upper] = $0 }
    }

    // MARK: Swap

    private var swapButtonSize: (button: CGFloat, icon: CGFloat) {
        if screenHeight > 900 { return (75, 37) }
        if screenHeight > 730 { return (70, 35) }
        return (62.5, 32.5)
    }

    private var swapButton: some View {
        let size = swapButtonSize
        let tall = screenHeight > 730
        return Button {
            performSwap(byFling: false)
        } label: {
            // up-down-arrow.png's arrows fill a square 78% of the icon's size
            Image(systemName: "arrow.up.arrow.down")
                .resizable()
                .fontWeight(.semibold)
                .frame(width: size.icon * 0.78, height: size.icon * 0.78)
                .foregroundStyle(.white)
                .frame(width: size.button, height: size.button)
        }
        .buttonStyle(.tintedGlass(theme.colors.secondary.color, in: .circle))
        .disabled(!canSwap)
        .accessibilityLabel(Localized.string("plan.switchStations"))
        .accessibilityHint(Localized.string("plan.switchStationsHint"))
        .accessibilityIdentifier("switch-stations-button")
        // RN's 65pt wrapper, which the button overflows toward its end
        .frame(width: 65, height: 65, alignment: .topLeading)
        .offset(y: tall ? -30 : -25)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, tall ? 10 : 5)
        .padding(.bottom, -60)
        .zIndex(10)
    }

    private func performSwap(byFling: Bool) {
        // Set from the view, so the State write lands inside the animation's transaction
        withAnimation(reduceMotion ? nil : StationSwap.spring) { swap.swap() }
        swaps += 1
        onSwap(byFling)
    }

    /// `FlingGestureWrapper`: a fast horizontal fling toward the reading direction's end swaps the stations
    private var fling: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                if abs(value.translation.width) > 10 { lastHorizontalDrag = .now }
            }
            .onEnded { value in
                let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
                let velocity = value.velocity.width
                guard abs(velocity) > 800, velocity.sign == direction.sign else { return }
                withAnimation(.linear(duration: 0.1)) {
                    flingOffset = direction * 12
                } completion: {
                    withAnimation(.interpolatingSpring(mass: 1, stiffness: 100, damping: 10)) { flingOffset = 0 }
                }
                performSwap(byFling: true)
            }
    }
}

/// `DummyInput` with the reset button: the planned time, which opens the date picker.
struct PlannerDateField: View {
    /// nil shows "Now"
    let label: String?
    var onOpen: () -> Void
    var onReset: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: onOpen) {
                Text(label ?? Localized.string("plan.now"))
                    .font(theme.labelFont(size: 16, weight: .medium))
                    .foregroundStyle(theme.colors.text)
                    .dynamicTypeSize(...Typography.maxDynamicTypeSize)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing[4])
                    .padding(.trailing, label == nil ? 0 : 22 + Spacing[4])
                    .background {
                        // RN's zero-radius shadow draws a hairline around the field
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(theme.colors.inputBackground)
                            .shadow(color: Palette.black.color.opacity(0.2), radius: 0)
                    }
                    .contentShape(.rect(cornerRadius: 16))
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.75))

            if label != nil {
                let size = 22 * Typography.fontScale(dynamicTypeSize)
                Button(action: onReset) {
                    Image(systemName: "clock.arrow.circlepath")
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .foregroundStyle(theme.colors.text)
                        .padding(Spacing[4])
                        .contentShape(.rect)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.2))
                .accessibilityLabel(Localized.string("plan.resetTime"))
                .transition(.opacity)
            }
        }
    }
}

#Preview("Planner") {
    let stations = try! Stations.bundled.get()
    NavigationStack {
        PlannerContent(
            origin: stations["3700"], destination: stations["680"], dateTypeTitle: "Leave At", dateLabel: nil)
    }
    .measuresScreenHeight()
    .appLanguage(.english)
}

#Preview("Planner, Hebrew, later") {
    let stations = try! Stations.bundled.get()
    NavigationStack {
        PlannerContent(origin: stations["3700"], destination: nil, dateTypeTitle: "שעת יציאה", dateLabel: "מחר בשעה 9:00")
    }
    .measuresScreenHeight()
    .appLanguage(.hebrew)
}
