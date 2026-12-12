import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

// A drawn phone for the widget guide, from Shabbat Times' `PhoneMockups.swift`: the steps are laid out on a full-size
// 402×874 screen and scaled, so they follow the app's language, text size and color scheme instead of shipping one set
// of screenshots per language.

enum PhoneMockupMetrics {
    /// The iPhone 17 Pro's logical screen
    static let screenSize = CGSize(width: 402, height: 874)
    static let screenCornerRadius: CGFloat = 62

    /// The widest an artwork draws before its phone would pass real size
    static func maximumArtworkWidth(artworkWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
        screenSize.width * artworkWidth / screenWidth
    }
}

/// What the drawn screens show: the app's name as the Home Screen has it, and a sample route in the app's language
struct PhoneMockupSample {
    var originName: String
    var destinationName: String
    var originId: String

    /// The name the widget gallery's search matches
    static var appName: String {
        Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String ?? "Better Rail"
    }

    static let statusBarTime = "9:41"

    /// Tel Aviv - Savidor Center to Jerusalem - Yitzhak Navon
    static func make(stations: Stations, language: AppLanguage) -> PhoneMockupSample {
        let originId = "3700"
        return PhoneMockupSample(
            originName: stations.name(of: Int(originId)!, in: language) ?? "",
            destinationName: stations.name(of: 680, in: language) ?? "", originId: originId)
    }
}

/// Lays `content` out on a full-size phone screen, then scales it to `width`, carrying the theme and language into the
/// hosting controller, which starts a fresh environment.
struct PhoneMockupScreen<Content: View>: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    let width: CGFloat
    let content: Content

    init(width: CGFloat, @ViewBuilder content: () -> Content) {
        self.width = width
        self.content = content()
    }

    var body: some View {
        let scale = width / PhoneMockupMetrics.screenSize.width
        SafeAreaFreeHost(
            content: content
                .frame(width: PhoneMockupMetrics.screenSize.width, height: PhoneMockupMetrics.screenSize.height)
                .dynamicTypeSize(.large)
                .appLanguage(language)
                .environment(\.appTheme, theme)
                .environment(\.colorScheme, colorScheme)
                .accessibilityHidden(true)
        )
        .frame(width: PhoneMockupMetrics.screenSize.width, height: PhoneMockupMetrics.screenSize.height)
        .scaleEffect(scale, anchor: .top)
        .frame(width: width, height: PhoneMockupMetrics.screenSize.height * scale, alignment: .top)
    }
}

/// Hosts a mockup screen without a safe area, which SwiftUI would otherwise inset by the device's own
private struct SafeAreaFreeHost<Content: View>: UIViewControllerRepresentable {
    let content: Content

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let controller = UIHostingController(rootView: content)
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        // A separate hosting controller doesn't take the artwork's `accessibilityHidden`
        controller.view.accessibilityElementsHidden = true
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) {
        controller.rootView = content
        // The hosted screen takes its color scheme from UIKit's traits, not the environment passed in
        controller.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
    }
}

/// A titanium phone body around a mockup screen. Measurements are in screen points and scale with `screenWidth`.
struct PhoneMockupDevice<Content: View>: View {
    let screenWidth: CGFloat
    let content: Content

    init(screenWidth: CGFloat, @ViewBuilder content: () -> Content) {
        self.screenWidth = screenWidth
        self.content = content()
    }

    static var outerBand: CGFloat { 4.7 }
    private let bezel: CGFloat = 9.5
    private let band: CGFloat = 5
    private let rim: CGFloat = 1.5

    var body: some View {
        let scale = screenWidth / PhoneMockupMetrics.screenSize.width
        let radius = PhoneMockupMetrics.screenCornerRadius
        let shape = { (radius: CGFloat) in RoundedRectangle(cornerRadius: radius * scale, style: .continuous) }

        PhoneMockupScreen(width: screenWidth) { content }
            .clipShape(shape(radius))
            .padding(bezel * scale)
            .background(.black, in: shape(radius + bezel))
            .padding(band * scale)
            .background(Color(white: 0.18), in: shape(radius + bezel + band))
            .padding(rim * scale)
            .background(
                LinearGradient(
                    colors: [Color(white: 0.64), Color(white: 0.45), Color(white: 0.62)], startPoint: .topLeading,
                    endPoint: .bottomTrailing),
                in: shape(radius + bezel + band + rim)
            )
            .padding(Self.outerBand * scale)
            .background(Color(white: 0.15), in: shape(radius + bezel + band + rim + Self.outerBand))
            .background { sideButtons(scale: scale) }
    }

    /// The action button and volume keys on the left, the side button on the right
    private func sideButtons(scale: CGFloat) -> some View {
        let inset = bezel + band + rim + Self.outerBand
        return GeometryReader { proxy in
            let buttons: [(x: CGFloat, y: CGFloat, height: CGFloat)] = [
                (0, 140, 34), (0, 207, 64), (0, 283, 64), (proxy.size.width, 234, 100),
            ]
            ForEach(buttons.indices, id: \.self) { index in
                let button = buttons[index]
                Capsule()
                    .fill(Color(white: 0.2))
                    .frame(width: 6.4 * scale, height: button.height * scale)
                    .position(x: button.x, y: (inset + button.y) * scale + button.height * scale / 2)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// A framed phone cropped to its top. `artworkSize`, `screenWidth` and `screenTop` are in the artwork's units; the
/// bottom `bottomFade` of the crop fades out so the phone dissolves into the page.
struct PhoneMockupArtwork<Content: View>: View {
    let artworkSize: CGSize
    let screenWidth: CGFloat
    let screenTop: CGFloat
    var bottomFade: CGFloat = 0
    let content: Content

    init(
        artworkSize: CGSize, screenWidth: CGFloat, screenTop: CGFloat, bottomFade: CGFloat = 0,
        @ViewBuilder content: () -> Content
    ) {
        self.artworkSize = artworkSize
        self.screenWidth = screenWidth
        self.screenTop = screenTop
        self.bottomFade = bottomFade
        self.content = content()
    }

    var body: some View {
        Color.clear
            .aspectRatio(artworkSize, contentMode: .fit)
            .frame(
                maxWidth: PhoneMockupMetrics.maximumArtworkWidth(
                    artworkWidth: artworkSize.width, screenWidth: screenWidth))
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    let pixel = proxy.size.width / artworkSize.width
                    let deviceScale = screenWidth * pixel / PhoneMockupMetrics.screenSize.width
                    let frameInset = 16 + PhoneMockupDevice<EmptyView>.outerBand

                    PhoneMockupDevice(screenWidth: screenWidth * pixel) { content }
                        .frame(width: proxy.size.width)
                        .offset(y: screenTop * pixel - frameInset * deviceScale)
                }
            }
            .clipped()
            .mask {
                GeometryReader { proxy in
                    VStack(spacing: -1) {
                        Color.black
                        LinearGradient(stops: Self.fadeStops, startPoint: .top, endPoint: .bottom)
                            .frame(height: proxy.size.height * bottomFade)
                    }
                }
            }
    }

    /// Opacity eased along the fade, so neither of its ends shows an edge
    private static var fadeStops: [Gradient.Stop] {
        (0...12).map { step in
            let location = CGFloat(step) / 12
            let eased = location * location * (3 - 2 * location)
            return Gradient.Stop(color: .black.opacity(1 - eased), location: location)
        }
    }
}

struct PhoneMockupStatusBar: View {
    var body: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                Text(verbatim: PhoneMockupSample.statusBarTime)
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .frame(width: 163.4)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "cellularbars").font(.system(size: 12, weight: .semibold))
                    Image(systemName: "wifi").font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 1.2) {
                        RoundedRectangle(cornerRadius: 4.2, style: .continuous).frame(width: 26.5, height: 12.5)
                        RoundedRectangle(cornerRadius: 1, style: .continuous).frame(width: 1.6, height: 4.5).opacity(0.4)
                    }
                }
                .padding(.trailing, 40.3)
            }
            .frame(height: 64.6)
            .foregroundStyle(.white)

            Capsule().fill(.black).frame(width: 125, height: 36.3).padding(.top, 14)
        }
        // The system status bar never mirrors
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }
}

/// An abstract Home Screen wallpaper (no Apple artwork)
struct PhoneMockupWallpaper: View {
    var body: some View {
        Color.clear
            .overlay { Image(decorative: "widget-guide-wallpaper").resizable().scaledToFill() }
            .clipped()
    }
}
