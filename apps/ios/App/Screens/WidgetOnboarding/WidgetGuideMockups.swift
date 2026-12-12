import BetterRailKit
import BetterRailUI
import SwiftUI

// The widget guide's drawings, from Shabbat Times' `WidgetInstallGuideMockups.swift`: one Home Screen (or the widget
// gallery over it) on the 402×874 mockup screen, cropped to the top of a framed phone.

/// The top of a framed phone showing one guide step
struct WidgetGuideStepArtwork: View {
    private static let artworkWidth: CGFloat = 684
    private static let screenWidth: CGFloat = 602
    private static let screenTop: CGFloat = 40
    private static let bottomFade: CGFloat = 0.2
    /// Width over height of the crop, tall enough for the gallery's Add Widget button
    static let aspectRatio: CGFloat = artworkWidth / 560
    static let maximumWidth = PhoneMockupMetrics.maximumArtworkWidth(artworkWidth: artworkWidth, screenWidth: screenWidth)

    let step: WidgetGuideStep
    let sample: PhoneMockupSample
    /// A smaller ratio shows more of the phone, so the crop can fill a taller space
    var cropAspectRatio = aspectRatio

    var body: some View {
        let artworkHeight = Self.artworkWidth / cropAspectRatio
        PhoneMockupArtwork(
            artworkSize: CGSize(width: Self.artworkWidth, height: artworkHeight), screenWidth: Self.screenWidth,
            screenTop: Self.screenTop, bottomFade: Self.bottomFade
        ) {
            WidgetGuideStepScreen(
                step: step, sample: sample,
                visibleHeight: (artworkHeight * (1 - Self.bottomFade) - Self.screenTop)
                    * PhoneMockupMetrics.screenSize.width / Self.screenWidth)
        }
        // The caption says everything the drawing shows
        .accessibilityHidden(true)
    }
}

/// One Home Screen every step builds on, so moving between steps animates what changes on it (jiggle mode, the Edit
/// menu, the gallery, the placed widget, its edit menu) instead of swapping drawings.
struct WidgetGuideStepScreen: View {
    let step: WidgetGuideStep
    let sample: PhoneMockupSample
    /// How much of the screen, from the top, the crop shows above its fade
    var visibleHeight = PhoneMockupMetrics.screenSize.height

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var press = GuidePressPhase.idle
    @State private var holdProgress: CGFloat = 0
    @State private var showsStationPicker = false
    /// Trails `step` so each change animates
    @State private var shownStep: WidgetGuideStep

    init(step: WidgetGuideStep, sample: PhoneMockupSample, visibleHeight: CGFloat = PhoneMockupMetrics.screenSize.height) {
        self.step = step
        self.sample = sample
        self.visibleHeight = visibleHeight
        _shownStep = State(initialValue: step)
    }

    private var isJiggling: Bool {
        switch shownStep {
        case .touchAndHold: press.triggersJiggle
        case .addWidget, .done: true
        case .search, .pickSize, .stations: false
        }
    }

    private var galleryStage: GuideWidgetGallery.Stage? {
        switch shownStep {
        case .search: .search
        case .pickSize: .picker
        default: nil
        }
    }

    private var isShortCrop: Bool { visibleHeight < 338 }

    var body: some View {
        ZStack(alignment: .top) {
            PhoneMockupWallpaper()
            PhoneMockupStatusBar()
                .opacity((shownStep == .touchAndHold && !isJiggling) || shownStep == .stations ? 1 : 0)

            // Each layer that comes and goes keeps a z-index, so it animates out instead of vanishing
            if isJiggling {
                jiggleModeBar.transition(.opacity).zIndex(1)
            }

            VStack(spacing: 16) {
                if shownStep == .done || shownStep == .stations {
                    GuidePlacedWidget(sample: sample, jiggling: shownStep == .done)
                        .opacity(shownStep == .stations ? 0 : 1)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                        .zIndex(1)
                }
                GuideAppIconGrid(
                    rows: isShortCrop ? 1 : 2, jiggling: isJiggling, wobbling: isJiggling && shownStep != .done)
            }
            .padding(.top, 88)
            .blur(radius: shownStep == .stations ? 12 : 0)

            if shownStep == .touchAndHold {
                GuideTouchIndicator(phase: press, holdProgress: holdProgress)
                    .position(x: 201, y: isShortCrop ? 215 : 318)
                    .transition(.opacity)
                    .zIndex(2)
            }

            // The menu grows out of the Edit pill above it
            HStack {
                if shownStep == .addWidget {
                    GuideEditMenu()
                        .transition(.scale(scale: 0.4, anchor: .topLeading).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 72)
            .padding(.leading, 41)

            if shownStep == .stations {
                GuideStationsStage(sample: sample, showsPicker: showsStationPicker)
                    .padding(.top, 88)
                    .transition(.opacity)
                    .zIndex(3)
            }

            if let galleryStage {
                Color.black.opacity(0.12).transition(.opacity).zIndex(3)
                GuideWidgetGallery(stage: galleryStage, sample: sample, visibleHeight: visibleHeight)
                    .transition(.move(edge: .bottom))
                    .zIndex(4)
            }
        }
        // Animated here: the mockup sits in its own hosting controller, which takes updates without the guide's
        // animation, and a swipe changes the step without one anyway
        .onChange(of: step) { _, step in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { shownStep = step }
        }
        .task(id: shownStep) {
            if shownStep == .touchAndHold { try? await playPressLoop() }
            if shownStep == .stations { try? await playStationsLoop() }
        }
    }

    /// Presses, holds until the ring fills, lets the icons jiggle, lifts the finger, then starts over. Reduce Motion
    /// keeps a still, pressed finger.
    private func playPressLoop() async throws {
        guard !reduceMotion else {
            press = .pressing
            return
        }
        while true {
            withAnimation(.easeOut(duration: 0.3)) { press = .idle }
            holdProgress = 0
            try await Task.sleep(for: .seconds(0.8))
            withAnimation(.spring(duration: 0.35, bounce: 0.15)) { press = .pressing }
            withAnimation(.linear(duration: 0.5).delay(0.1)) { holdProgress = 1 }
            try await Task.sleep(for: .seconds(0.65))
            withAnimation(.spring(duration: 0.3, bounce: 0.45)) { press = .held }
            try await Task.sleep(for: .seconds(0.55))
            withAnimation(.easeOut(duration: 0.3)) { press = .lifted }
            try await Task.sleep(for: .seconds(2))
        }
    }

    /// The widget's menu with Edit Widget, then the station picker it opens. Reduce Motion shows the picker.
    private func playStationsLoop() async throws {
        guard !reduceMotion else {
            showsStationPicker = true
            return
        }
        while true {
            withAnimation(.smooth(duration: 0.4)) { showsStationPicker = false }
            try await Task.sleep(for: .seconds(2.2))
            withAnimation(.smooth(duration: 0.5)) { showsStationPicker = true }
            try await Task.sleep(for: .seconds(3))
        }
    }

    /// Jiggle mode's pills: Edit (a paintbrush on iOS 27) on the leading side, Done (a checkmark) on the trailing side
    private var jiggleModeBar: some View {
        HStack {
            if #available(iOS 27, *) {
                GuidePill(symbol: "paintbrush.pointed.fill", highlighted: shownStep == .addWidget)
            } else {
                GuidePill(text: NativeStrings.string("widgetGuide.system.edit"), highlighted: shownStep == .addWidget)
            }
            Spacer()
            if #available(iOS 27, *) {
                GuidePill(symbol: "checkmark", highlighted: shownStep == .done)
            } else {
                GuidePill(text: NativeStrings.string("widgetGuide.system.done"), bold: true, highlighted: shownStep == .done)
            }
        }
        .padding(.horizontal, 44)
        .padding(.top, 19)
    }
}

// MARK: - Home Screen

/// A capsule button like the ones jiggle mode shows
private struct GuidePill: View {
    var text: String?
    var symbol: String?
    var bold = false
    var highlighted = false

    var body: some View {
        Group {
            if let text {
                Text(verbatim: text)
                    .font(.system(size: 17, weight: bold ? .semibold : .regular))
                    .padding(.horizontal, 18)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(minWidth: 66)
            }
        }
        .frame(height: 28)
        .foregroundStyle(.white)
        .background(.ultraThinMaterial.opacity(0.9), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
        .modifier(GuideHighlight(active: highlighted, shape: Capsule()))
    }
}

/// Rows of gray placeholder icons with Better Rail's among them. Jiggle mode adds the remove badge; `wobbling` rocks
/// them.
private struct GuideAppIconGrid: View {
    let rows: Int
    let jiggling: Bool
    let wobbling: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let columns = 4
    private static let iconSize: CGFloat = 60
    private static let horizontalMargin: CGFloat = 27
    private static let appIconIndex = 2
    private static let grays: [Double] = [0.80, 0.70, 0.76, 0.66, 0.72, 0.82, 0.68, 0.78]

    var body: some View {
        TimelineView(.animation(paused: !wobbling || reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let spacing =
                (PhoneMockupMetrics.screenSize.width - Self.horizontalMargin * 2 - Self.iconSize * CGFloat(Self.columns))
                / CGFloat(Self.columns - 1)
            VStack(spacing: 20) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: spacing) {
                        ForEach(0..<Self.columns, id: \.self) { column in
                            let index = row * Self.columns + column
                            icon(index: index).rotationEffect(.degrees(tilt(index: index, time: time)))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Self.horizontalMargin)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func tilt(index: Int, time: TimeInterval) -> Double {
        guard wobbling else { return 0 }
        let direction: Double = index.isMultiple(of: 2) ? -1 : 1
        guard !reduceMotion else { return direction * 1.8 }
        return 2 * sin(time * 2 * .pi * 3.6 + Double(index) * 1.3) * direction
    }

    private func icon(index: Int) -> some View {
        VStack(spacing: 6) {
            Group {
                if index == Self.appIconIndex {
                    GuideAppIcon(size: Self.iconSize)
                } else {
                    let gray = Self.grays[index % Self.grays.count]
                    RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: gray + 0.06), Color(white: gray - 0.06)], startPoint: .top,
                                endPoint: .bottom))
                }
            }
            .frame(width: Self.iconSize, height: Self.iconSize)
            .overlay(alignment: .topLeading) {
                if jiggling { RemoveBadge().transition(.scale.combined(with: .opacity)) }
            }

            if index == Self.appIconIndex {
                // An overlay, so a name wider than the icon doesn't widen the column
                Color.clear
                    .frame(width: Self.iconSize, height: 9)
                    .overlay { HomeScreenLabel(text: PhoneMockupSample.appName).frame(width: Self.iconSize + 16) }
            } else {
                Capsule()
                    .fill(.white.opacity(0.7))
                    .frame(width: 36 + CGFloat(index % 3) * 8, height: 9)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
            }
        }
    }
}

private struct RemoveBadge: View {
    var body: some View {
        Image(systemName: "minus.circle.fill")
            .font(.system(size: 22))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.black, Color(white: 0.85))
            .offset(x: -7, y: -7)
    }
}

private struct HomeScreenLabel: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// The medium Better Rail widget sitting on the Home Screen once it's added
private struct GuidePlacedWidget: View {
    let sample: PhoneMockupSample
    var jiggling = false

    var body: some View {
        VStack(spacing: 5) {
            GuideWidgetMockup(sample: sample)
                .frame(width: 348, height: 165)
                .overlay(alignment: .topLeading) {
                    if jiggling { RemoveBadge() }
                }
            HomeScreenLabel(text: PhoneMockupSample.appName)
        }
    }
}

/// The medium widget as the widget extension draws it (`WidgetEntryView.swift`): the origin's photo under a dark
/// veil, the next train and its arrival, and the upcoming departures.
struct GuideWidgetMockup: View {
    let sample: PhoneMockupSample

    private static let pinky = Color(red: 0.982, green: 0.507, blue: 0.496)
    private static let upcoming: [(String, String)] = [("08:42", "09:17"), ("09:12", "09:47"), ("09:42", "10:17"), ("10:12", "10:47")]

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: -2) {
                    Text(verbatim: sample.originName).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.forward.circle.fill").font(.system(size: 11))
                        Text(verbatim: sample.destinationName).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    }
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: NativeStrings.string("widgetGuide.widget.nextTrain"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Self.pinky)
                        Text(verbatim: "08:12").font(.system(size: 32, weight: .bold)).foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: NativeStrings.string("widgetGuide.widget.arrival")).font(.system(size: 11, weight: .medium))
                        Text(verbatim: "08:47").font(.system(size: 22, weight: .bold))
                    }
                    .foregroundStyle(.gray)
                }
                Text(verbatim: NativeStrings.string("widgetGuide.widget.platformTrain", 3, 155))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding([.top, .leading], 16)
            .padding(.bottom, 16)
            Spacer(minLength: 8)
            Rectangle().fill(.gray.opacity(0.3)).frame(width: 1, height: 135)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: NativeStrings.string("widgetGuide.widget.upcoming"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.gray)
                ForEach(Self.upcoming.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        Text(verbatim: Self.upcoming[index].0).foregroundStyle(.white)
                        Text(verbatim: Self.upcoming[index].1).foregroundStyle(.gray)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .opacity(0.7)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            ZStack {
                StationPhoto(stationId: sample.originId).blur(radius: 1.5)
                Color.black.opacity(0.81)
            }
        }
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
    }
}

/// The Edit pill's menu, with Add Widget highlighted
private struct GuideEditMenu: View {
    var body: some View {
        VStack(spacing: 0) {
            GuideMenuRow(title: "widgetGuide.system.addWidget", symbol: "widget.small.badge.plus", highlighted: true)
            Divider()
            GuideMenuRow(title: "widgetGuide.system.customize", symbol: "apps.iphone.badge.paintbrush")
            Divider()
            GuideMenuRow(title: "widgetGuide.system.editWallpaper", symbol: "apple.photos")
            Divider()
            GuideMenuRow(title: "widgetGuide.system.editPages", symbol: "apps.iphone.on.rectangle.portrait")
        }
        .frame(width: 250)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .light)
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
    }
}

private struct GuideMenuRow: View {
    let title: String
    let symbol: String
    var highlighted = false
    var destructive = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17)).frame(width: 26)
            Text(verbatim: NativeStrings.string(title)).font(.system(size: 17))
            Spacer()
        }
        .foregroundStyle(destructive ? Color.red : Color.primary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 42)
        .background {
            if highlighted {
                RoundedRectangle(cornerRadius: 22, style: .continuous).inset(by: 4).fill(Color.primary.opacity(0.08))
            }
        }
        .modifier(
            GuideHighlight(active: highlighted, shape: RoundedRectangle(cornerRadius: 22, style: .continuous), inset: 4))
    }
}

/// The station-picking step: the widget's menu with Edit Widget, then the widget's settings with its two stations
private struct GuideStationsStage: View {
    let sample: PhoneMockupSample
    let showsPicker: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 14) {
            GuideWidgetMockup(sample: sample)
                .frame(width: 348, height: 165)
                .scaleEffect(showsPicker ? 0.94 : 1.04)
                .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
            if showsPicker {
                picker.transition(.scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            } else {
                menu.transition(.scale(scale: 0.6, anchor: .topLeading).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var menu: some View {
        HStack {
            VStack(spacing: 0) {
                GuideMenuRow(title: "widgetGuide.system.editWidget", symbol: "info.circle", highlighted: true)
                Divider()
                GuideMenuRow(title: "widgetGuide.system.editHomeScreen", symbol: "apps.iphone")
                Divider()
                GuideMenuRow(title: "widgetGuide.system.removeWidget", symbol: "minus.circle", destructive: true)
            }
            .frame(width: 250)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, .light)
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            Spacer(minLength: 0)
        }
        .padding(.leading, 27)
    }

    private var picker: some View {
        VStack(spacing: 0) {
            row("widgetGuide.widget.origin", sample.originName)
            Divider().padding(.leading, 18)
            row("widgetGuide.widget.destination", sample.destinationName)
        }
        .background(colorScheme == .dark ? Color(white: 0.17) : .white, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .modifier(GuideHighlight(active: true, shape: RoundedRectangle(cornerRadius: 26, style: .continuous)))
        .padding(.horizontal, 27)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: NativeStrings.string(title)).font(.system(size: 17)).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(verbatim: value)
                .font(.system(size: 17))
                .foregroundStyle(Color(uiColor: .systemBlue))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
    }
}

private enum GuidePressPhase {
    case idle, pressing, held, lifted
    var triggersJiggle: Bool { self == .held || self == .lifted }
}

/// A hand pressing into the screen, with a ring filling around the fingertip for the length of the hold
private struct GuideTouchIndicator: View {
    let phase: GuidePressPhase
    let holdProgress: CGFloat

    private static let handWidth: CGFloat = 290
    private static let fingertip = UnitPoint(x: 0.034, y: 0.036)
    private static let handAspectRatio: CGFloat = 600 / 677
    private static let ringSize: CGFloat = 66

    private var isDown: Bool { phase == .pressing || phase == .held }

    private var handScale: CGFloat {
        switch phase {
        case .idle, .lifted: 1.08
        case .pressing: 1
        case .held: 0.96
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(isDown ? 0.3 : 0))
                .frame(width: 30, height: 30)
                .blur(radius: isDown ? 4 : 12)
                .scaleEffect(isDown ? 1 : 1.6)
            Circle()
                .trim(from: 0, to: holdProgress)
                .stroke(.white, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(phase == .pressing ? 0.95 : 0)
                .scaleEffect(phase == .held ? 1.35 : 1)
                .shadow(color: .black.opacity(0.2), radius: 2)
        }
        .frame(width: Self.ringSize, height: Self.ringSize)
        .overlay(alignment: .topLeading) { hand }
        .opacity(isDown ? 1 : 0)
        // The art is a right hand from the bottom-right corner; mirroring the offsets but not the art would miss
        .environment(\.layoutDirection, .leftToRight)
    }

    private var hand: some View {
        let height = Self.handWidth / Self.handAspectRatio
        let tip = CGPoint(x: Self.handWidth * Self.fingertip.x, y: height * Self.fingertip.y)
        return Image(decorative: "widget-guide-hand")
            .resizable()
            .frame(width: Self.handWidth, height: height)
            .shadow(
                color: .black.opacity(isDown ? 0.32 : 0.22), radius: isDown ? 4 : 16, x: isDown ? 3 : 16,
                y: isDown ? 5 : 26)
            .scaleEffect(handScale, anchor: Self.fingertip)
            .offset(
                x: Self.ringSize / 2 - tip.x + (isDown ? 0 : 36), y: Self.ringSize / 2 - tip.y + (isDown ? 0 : 48))
            .allowsHitTesting(false)
    }
}

// MARK: - Widget gallery

/// The widget gallery sheet that slides up over the Home Screen
private struct GuideWidgetGallery: View {
    enum Stage { case search, picker }

    @Environment(\.colorScheme) private var colorScheme
    let stage: Stage
    let sample: PhoneMockupSample
    let visibleHeight: CGFloat

    private static let sheetTop: CGFloat = 72
    private static let searchHeight: CGFloat = 167
    private static let widgetSize = CGSize(width: 348, height: 165)
    private static let widgetScale: CGFloat = 0.935
    private static let minimumWidgetScale: CGFloat = 0.6
    private static let minimumPickerHeight: CGFloat = 324
    private static let blue = Color(uiColor: .systemBlue)
    private static let resultIconSize: CGFloat = 48
    private static let resultRingPadding: CGFloat = 8

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.primary.opacity(0.2)).frame(width: 56, height: 5).padding(.top, 7)
            switch stage {
            case .search: searchContent
            case .picker:
                pickerContent
                    .frame(height: max(visibleHeight - sheetTop - 16, Self.minimumPickerHeight), alignment: .top)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            colorScheme == .dark ? Color(white: 0.11) : Color(white: 0.955),
            in: UnevenRoundedRectangle(topLeadingRadius: 40, topTrailingRadius: 40, style: .continuous)
        )
        .shadow(color: .black.opacity(0.08), radius: 6, y: -1)
        .padding(.top, sheetTop)
    }

    /// A short crop raises the sheet so the control the step points at stays in view
    private var sheetTop: CGFloat {
        switch stage {
        case .search: min(Self.sheetTop, visibleHeight - 8 - Self.searchHeight)
        case .picker: min(Self.sheetTop, visibleHeight - 16 - Self.minimumPickerHeight)
        }
    }

    private var fieldBackground: Color { colorScheme == .dark ? Color(white: 0.2) : .white }

    private var searchContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    // The app's name as the Home Screen shows it, which the search matches
                    HStack(spacing: 1) {
                        Text(verbatim: PhoneMockupSample.appName).font(.system(size: 17))
                        GuideCaret()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(uiColor: .systemBackground), Color.primary)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(fieldBackground, in: Capsule())
                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)

                Image(systemName: "xmark")
                    .font(.system(size: 18))
                    .frame(width: 47, height: 47)
                    .background(fieldBackground, in: Circle())
                    .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
            }
            .padding(.horizontal, 26)
            .padding(.top, 19)

            HStack(spacing: 16) {
                GuideAppIcon(size: Self.resultIconSize)
                Text(verbatim: PhoneMockupSample.appName).font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(Self.resultRingPadding)
            .modifier(
                GuideHighlight(
                    active: true,
                    shape: RoundedRectangle(
                        cornerRadius: GuideAppIcon.cornerRadius(for: Self.resultIconSize) + Self.resultRingPadding,
                        style: .continuous)))
            .padding(.horizontal, 26 - Self.resultRingPadding)
            .padding(.top, 25)
        }
    }

    private var pickerContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                GuideAppIcon(size: 30)
                Text(verbatim: PhoneMockupSample.appName).font(.system(size: 17, weight: .semibold))
                Spacer()
                Image(systemName: "xmark").font(.system(size: 20))
            }
            .padding(.leading, 21)
            .padding(.trailing, 26)
            .padding(.top, 10)

            // The widget's own gallery name and description
            Text(verbatim: NativeStrings.string("widgetGuide.widget.name"))
                .font(.system(size: 28, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 24)
                .padding(.top, 20)
            Text(verbatim: NativeStrings.string("widgetGuide.widget.description"))
                .font(.system(size: 17))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 24)
                .padding(.top, 3)

            GeometryReader { proxy in
                let scale = min(
                    Self.widgetScale, max(Self.minimumWidgetScale, (proxy.size.height - 24) / Self.widgetSize.height))
                GuideWidgetMockup(sample: sample)
                    .frame(width: Self.widgetSize.width, height: Self.widgetSize.height)
                    .shadow(color: .black.opacity(0.14), radius: 16, y: 10)
                    .scaleEffect(scale)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }

            // Small, medium and large, on medium
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(index == 1 ? Color.primary : Color.primary.opacity(0.4))
                        .frame(width: 8, height: 8)
                }
            }

            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill").symbolRenderingMode(.palette).foregroundStyle(Self.blue, .white)
                Text(verbatim: NativeStrings.string("widgetGuide.system.galleryAddWidget"))
            }
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 355, height: 48)
            .background(Self.blue, in: Capsule())
            .modifier(GuideHighlight(active: true, shape: Capsule()))
            .padding(.top, 16)
        }
    }
}

/// Better Rail's icon
private struct GuideAppIcon: View {
    let size: CGFloat

    static func cornerRadius(for size: CGFloat) -> CGFloat { size * 0.225 }

    var body: some View {
        BrandImage.appIcon.image
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius(for: size), style: .continuous))
    }
}

/// A blinking text cursor
private struct GuideCaret: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = true

    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(Color(uiColor: .systemBlue))
            .frame(width: 2, height: 22)
            .opacity(visible ? 1 : 0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.5).repeatForever()) { visible = false }
            }
    }
}

/// Draws attention to the control the step asks to tap: a ring in the theme's color that breathes, or sits still
/// with Reduce Motion
private struct GuideHighlight<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    let active: Bool
    let shape: S
    var inset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    shape
                        .inset(by: inset)
                        .stroke(Self.ring, lineWidth: 3)
                        .shadow(color: Self.ring.opacity(0.5), radius: breathing ? 10 : 4)
                        .opacity(breathing ? 0.75 : 1)
                }
            }
            .onChange(of: active, initial: true) {
                breathing = false
                guard active, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1).repeatForever()) { breathing = true }
            }
    }

    /// Orange reads on the wallpaper, the gallery and the menus alike
    private static var ring: Color { .orange }
}
