import BetterRailKit
import BetterRailUI
import StoreKit
import SwiftUI

/// The steps for placing the widget and choosing its stations. RN's guide (`app/widget-onboarding`) is replaced, by
/// decision, with Shabbat Times' drawn guide (`WidgetInstallGuideView.swift`); its station step is what RN's second
/// page explains.
enum WidgetGuideStep: Int, CaseIterable, Identifiable {
    case touchAndHold = 1
    case addWidget
    case search
    case pickSize
    case done
    case stations

    var id: Int { rawValue }

    /// What the step achieves; the caption says how
    var title: String {
        switch self {
        case .touchAndHold: NativeStrings.string("widgetGuide.editHomeScreen.title")
        case .addWidget: NativeStrings.string("widgetGuide.gallery.title")
        case .search: NativeStrings.string("widgetGuide.search.title")
        case .pickSize: NativeStrings.string("widgetGuide.size.title")
        case .done: NativeStrings.string("widgetGuide.finish.title")
        case .stations: NativeStrings.string("widgetGuide.stations.title")
        }
    }

    var caption: String {
        switch self {
        case .touchAndHold: NativeStrings.string("widgetGuide.editHomeScreen.caption")
        case .addWidget:
            // iOS 27 draws the Edit pill as a paintbrush, iOS 26 as the word
            if #available(iOS 27, *) {
                NativeStrings.string("widgetGuide.gallery.captionPaintbrush")
            } else {
                NativeStrings.string("widgetGuide.gallery.captionEdit")
            }
        case .search:
            // The gallery's search matches the app's name as the Home Screen shows it
            NativeStrings.string("widgetGuide.search.caption", PhoneMockupSample.appName)
        case .pickSize: NativeStrings.string("widgetGuide.size.caption")
        case .done:
            if #available(iOS 27, *) {
                NativeStrings.string("widgetGuide.finish.captionCheckmark")
            } else {
                NativeStrings.string("widgetGuide.finish.captionDone")
            }
        case .stations: NativeStrings.string("widgetGuide.stations.caption")
        }
    }

    var next: WidgetGuideStep? { Self(rawValue: rawValue + 1) }
}

/// The widget guide, opened from Settings › Widget Guide in a full-screen modal; the modal host adds the close button.
/// Done tracks RN's `finished_widget_onboarding` and asks for a review once per device, as RN's last step did.
struct WidgetOnboardingScreen: View {
    /// RN's step routes all open the guide at its start
    let step: Int?

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        WidgetGuideContent(sample: .make(stations: environment.stations, language: language), finish: finish)
    }

    private func finish() {
        environment.telemetry.track("finished_widget_onboarding")
        if let modal = router.modals.last(where: { $0.root.flow == .widgetOnboarding }) { router.dismiss(modal.id) }
        let settings = environment.settings
        guard settings.status == .ready,
            StoreReview.shouldPromptAfterWidgetOnboarding(lastInAppReview: settings.flags.lastInAppReview)
        else { return }
        requestReview()
        try? settings.setLastInAppReview(.now)
    }
}

struct WidgetGuideContent: View {
    let sample: PhoneMockupSample
    let finish: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = WidgetGuideStep.touchAndHold
    /// The tallest step's text, so the artwork gives way to large text while keeping one size across steps
    @State private var textHeight: CGFloat = 0

    /// The share of the page the artwork keeps when large text needs more room; the text then scrolls under it
    private static let minimumArtworkShare: CGFloat = 0.4

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { page in
                let artworkHeight = max(page.size.height - textHeight, page.size.height * Self.minimumArtworkShare)
                TabView(selection: $step) {
                    ForEach(WidgetGuideStep.allCases) { step in
                        stepPage(step, artworkHeight: artworkHeight, pageHeight: page.size.height).tag(step)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // One phone over all the pages, so a swipe or Next animates its screen while only the text slides
                .overlay(alignment: .top) {
                    artwork.frame(height: artworkHeight).allowsHitTesting(false)
                }
                .background { textSizer }
            }
            footer
                .padding(.horizontal, Spacing[5])
                .padding(.bottom, Spacing[3])
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.background.color.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        // Each step's title heads the screen, so the guide's name is only spoken
        .overlay(alignment: .top) {
            Text(NativeStrings.string("widgetGuide.title"))
                .opacity(0)
                .accessibilityAddTraits(.isHeader)
                .accessibilitySortPriority(1)
        }
    }

    private var artwork: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            let width = min(
                proxy.size.width, WidgetGuideStepArtwork.maximumWidth, height * WidgetGuideStepArtwork.aspectRatio)
            // Taller spaces crop lower down the phone instead of leaving a gap above it
            WidgetGuideStepArtwork(step: step, sample: sample, cropAspectRatio: width / height)
                .frame(width: width)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.horizontal, Spacing[4])
        .padding(.top, Spacing[3])
    }

    /// A step's text below the space the artwork covers, which stays part of the page so a swipe over it turns it
    private func stepPage(_ step: WidgetGuideStep, artworkHeight: CGFloat, pageHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: artworkHeight)
            ScrollView { stepText(step) }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(trigger: textHeight > pageHeight * (1 - Self.minimumArtworkShare))
        }
    }

    /// Every step's text, laid out unseen to measure the tallest
    private var textSizer: some View {
        ZStack {
            ForEach(WidgetGuideStep.allCases) { stepText($0) }
        }
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
    }

    private func stepText(_ step: WidgetGuideStep) -> some View {
        VStack(spacing: 6) {
            Text(step.title)
                .font(theme.headingFont(size: 22))
                .foregroundStyle(theme.colors.text)
            Text(step.caption)
                .font(theme.font(.default, relativeTo: .body))
                .foregroundStyle(theme.colors.label)
        }
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing[5])
        .padding(.top, 18)
        .accessibilityElement(children: .combine)
        // The page dots are visual only, so VoiceOver hears the position here
        .accessibilityValue(
            Text(NativeStrings.string("widgetGuide.stepOf", step.rawValue, WidgetGuideStep.allCases.count)))
    }

    private var footer: some View {
        VStack(spacing: 20) {
            HStack(spacing: 6) {
                ForEach(WidgetGuideStep.allCases) { page in
                    Capsule()
                        .fill(page == step ? theme.colors.primary.color : theme.colors.primary.color.opacity(0.2))
                        .frame(width: page == step ? 20 : 7, height: 7)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: step)
            .accessibilityHidden(true)

            Button(Localized.string(step.next == nil ? "common.done" : "common.next"), action: advance)
                .buttonStyle(.themedGlass())
                .frame(maxWidth: 400)
                .accessibilityIdentifier("widgetGuide.next")
                .accessibilityHint(NativeStrings.string(step.next == nil ? "widgetGuide.doneHint" : "widgetGuide.nextHint"))
        }
        .padding(.top, 20)
    }

    private func advance() {
        if let next = step.next {
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { step = next }
        } else {
            finish()
        }
    }
}

#Preview("Guide") {
    NavigationStack {
        WidgetGuideContent(
            sample: PhoneMockupSample(
                originName: "Tel Aviv - Savidor Center", destinationName: "Jerusalem - Yitzhak Navon", originId: "3700"),
            finish: {})
    }
    .appLanguage(.english)
}
