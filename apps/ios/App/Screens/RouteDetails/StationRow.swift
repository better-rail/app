import BetterRailKit
import BetterRailUI
import SwiftUI

/// The train the rider boards at a station: its number and last stop, and the picture of one of its cars.
struct BoardedTrain {
    let number: Int
    let lastStop: String
    var lastStopChanged = false
    /// The car on the row and its picture; nil until the rail API lists the train's cars, or while the app has no picture
    var car: (art: CarArt, picture: TrainPicture)?
    /// Whether there's something to open: the train up close, or its cars in a sheet when the app has no picture of it
    var opens = false
}

/// A station the rider boards or leaves a train at, on the timeline's grid: the time, the line, then where and which
/// platform. On boarding, the train stands under them, in line with the text, over its number and last stop. Live
/// changes show in red. The Android app's is `ui/routedetails/StationRow.kt`.
struct StationRow: View {
    let stationName: String
    let time: String
    var delayedTime: String?
    let platform: Int
    var platformChanged = false
    /// The line reaching the station, and leaving it; hidden where the timeline starts or ends
    var top: RouteElementState = .hidden
    var bottom: RouteElementState = .hidden
    /// Set on boarding
    var boards: BoardedTrain?
    /// Takes the boarded train from its picture up close
    var viewer: TrainViewerState?
    var onOpenTrain: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        TimelineRow(top: top, bottom: bottom, node: .station) {
            VStack(alignment: .trailing, spacing: 0) {
                timeText(delayedTime ?? time, size: (delayedTime ?? time).count > 5 ? 16 : 20)
                if delayedTime != nil {
                    Text(time)
                        .strikethrough()
                        .font(theme.labelFont(size: 13))
                        .foregroundStyle(theme.colors.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .accessibilityHidden(true)
                }
            }
            .maxFontScale(1.1)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                Text(stationName.keepingDash)
                    .font(theme.subheadingFont(size: 18))
                    .foregroundStyle(theme.colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .maxFontScale(1.25)
                    .padding(.trailing, TimelineGrid.inset)
                platformText.maxFontScale(1.2)
                if let boards { BoardedTrainView(train: boards, viewer: viewer, onOpen: onOpenTrain) }
            }
        }
        // The rider's own stations stand out from the ones the train passes, on the page. The split layout's card has it.
        .background { if !isSplitDetail { Rectangle().fill(theme.colors.secondaryBackground) } }
        .accessibilityElement(children: .combine)
    }

    /// "12:09 PM" is wider than "12:09", and scales down rather than wrap
    @ViewBuilder private func timeText(_ text: String, size: CGFloat) -> some View {
        let label = Text(text).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(theme.colors.text)
        if let timeFont = theme.timeFont {
            label.font(theme.routeTimeFont(size: size)).tracking(timeFont.letterSpacing * size / 24)
        } else {
            label.systemFont(size: size, weight: .bold)
        }
    }

    @ViewBuilder private var platformText: some View {
        if platform == 0 {
            Text(Localized.string("routeDetails.noPlatformSet"))
                .font(theme.labelFont(size: 15))
                .foregroundStyle(theme.colors.label)
        } else {
            Text("\(Localized.string("routeDetails.platform")) \(platform)")
                .font(theme.labelFont(size: 15, weight: .bold))
                .foregroundStyle(platformChanged ? DynamicColor(.argb(0xFFFF_FFFF)) : theme.colors.text)
                .padding(.horizontal, platformChanged ? 8 : 0)
                .background(
                    platformChanged ? theme.colors.destroy : DynamicColor(.argb(0)),
                    in: .rect(cornerRadius: 6, style: .continuous))
                .padding(.top, platformChanged ? 2 : 0)
        }
    }
}

/// The boarded train's picture over its number and last stop; a tap on them opens the train
private struct BoardedTrainView: View {
    let train: BoardedTrain
    let viewer: TrainViewerState?
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the train still has to pull in, 0 to 1: it does when the rail API lists its cars while the rider is looking
    @State private var away: CGFloat = 0

    var body: some View {
        Group {
            if train.opens {
                Button(action: onOpen) { content.contentShape(.rect) }
                    .buttonStyle(TrainButtonStyle())
                    .accessibilityHint(Localized.string("routeDetails.trainInformation"))
                    .accessibilityIdentifier("route-details-train")
            } else {
                content
            }
        }
        .onChange(of: train.car == nil) { _, isGone in
            if isGone {
                viewer?.cards[train.number] = nil
            } else if !reduceMotion {
                away = 1
                withAnimation(.easeOut(duration: 0.7).delay(0.15)) { away = 0 }
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let car = train.car {
                CarOnRow(art: car.art, picture: car.picture, away: away)
                    // The viewer has it while it's open
                    .opacity(viewer?.isShowing(train.number) == true ? 0 : 1)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        viewer?.cards[train.number] = $0
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                    .padding(.trailing, TimelineGrid.inset)
            }
            TrainLine(train: train)
        }
    }
}

private struct TrainLine: View {
    let train: BoardedTrain

    @Environment(\.appTheme) private var theme

    var body: some View {
        let number = Localized.string("serviceStatus.trainNumber", String(train.number))
        let lastStop = Text(verbatim: Localized.string("common.toStationName", train.lastStop.keepingDash))
            .foregroundStyle(train.lastStopChanged ? theme.colors.destroy : theme.colors.label)
            .fontWeight(train.lastStopChanged ? .bold : nil)
        (train.lastStop.isEmpty ? Text(verbatim: number) : Text("\(Text(verbatim: number)) \(lastStop)"))
            .font(theme.labelFont(size: 14))
            .foregroundStyle(theme.colors.label)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .maxFontScale(1.2)
            .padding(.trailing, TimelineGrid.inset)
    }
}

/// A car of the train, which faces the way the rider travels: its back in line with the text, its front at the screen's
/// margin.
private struct CarOnRow: View {
    let art: CarArt
    let picture: TrainPicture
    /// How far it still has to pull in, 0 to 1
    let away: CGFloat

    /// The picture's image once it's read, and whose it is: reading it in `body` held up the trip's first frame
    @State private var loaded: (file: URL, image: UIImage)?

    var body: some View {
        let image = TrainImages.cached(picture) ?? (loaded?.file == picture.file ? loaded?.image : nil)
        CarImageOnRow(art: art, picture: picture, image: image, away: away)
            .task(id: picture.file) {
                // Kept here too, as the cache may let go of it
                if let image = await TrainImages.load(picture) { loaded = (picture.file, image) }
            }
    }
}

@Animatable
private struct CarImageOnRow: View {
    @AnimatableIgnored let art: CarArt
    @AnimatableIgnored let picture: TrainPicture
    /// Nothing until it's read
    @AnimatableIgnored let image: UIImage?
    var away: CGFloat

    @AnimatableIgnored @Environment(\.isTrainPressed) private var isPressed

    var body: some View {
        Color.clear
            .aspectRatio(art.cardWidth / CarArt.height, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: proxy.size.width * picture.width / art.cardWidth, height: proxy.size.height)
                            .offset(x: -away * proxy.size.width)
                    }
                }
            }
            .clipped()
            .mask {
                // While it pulls in, it comes out of a soft edge beside the line
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 32 * min(1, away * 4))
                    Color.black
                }
            }
            .frame(maxWidth: 400, alignment: .leading)
            .scaleEffect(isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: isPressed)
    }
}

/// Only the train's picture gives way to a press
private struct TrainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.isTrainPressed, configuration.isPressed)
    }
}

extension EnvironmentValues {
    @Entry fileprivate var isTrainPressed = false
}

extension String {
    /// "Jerusalem - Yitzhak Navon" breaks after its dash, not before it
    fileprivate var keepingDash: String { replacing(" - ", with: "\u{00A0}- ") }
}
