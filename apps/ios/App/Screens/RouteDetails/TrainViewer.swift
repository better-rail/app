import BetterRailKit
import BetterRailUI
import SwiftUI

/// The train a rider opened from its station's row, and its way there and back. The Android app's is in
/// `ui/traininfo/TrainViewer.kt`.
@MainActor @Observable
final class TrainViewerState {
    /// A train as it was when the rider opened it: a refresh may drop its cars, or a download change its pictures
    struct Opened {
        let train: Train
        let cars: [TrainCar]
        let pictures: [String: TrainPicture]
        let pager: TrainPager
    }

    fileprivate(set) var opened: Opened?
    /// The viewer draws the train, so its row doesn't
    fileprivate var covers = false
    /// Where the trains' pictures are on their rows, by train number, in the window
    @ObservationIgnored var cards: [Int: CGRect] = [:]
    /// The car each train was left at, by train number: the row has that one, and the train opens at it
    private var cars: [Int: Int] = [:]

    func isShowing(_ number: Int) -> Bool { covers && opened?.train.trainNumber == number }

    /// - Parameter pictures: ones the train `isIn`
    func open(_ train: Train, pictures: [String: TrainPicture]) {
        let cars = train.cars
        guard opened == nil, cars.isIn(pictures) else { return }
        let pager = TrainPager(initial: car(in: cars, of: train.trainNumber), count: cars.count)
        show(Opened(train: train, cars: cars, pictures: pictures, pager: pager))
    }

    /// The timeline reads this dictionary. Leave it alone while swiping through the train.
    fileprivate func rememberCar() {
        guard let opened else { return }
        let number = opened.train.trainNumber
        let current = opened.pager.current
        if current != car(in: opened.cars, of: number) { cars[number] = current }
    }

    /// Hand the car back to the row in the same update that hides the viewer's copy.
    fileprivate func drop() {
        rememberCar()
        covers = false
        show(nil)
    }

    /// The viewer comes and goes without the system's slide: the train makes its own way
    private func show(_ opened: Opened?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { self.opened = opened }
    }

    /// The place in `cars` of the one on the train's row: the car the rider last looked at, at first the front one with
    /// passengers
    func car(in cars: [TrainCar], of number: Int) -> Int {
        if let car = self.cars[number], cars.indices.contains(car) { return car }
        return cars.firstIndex { $0.wagon != nil } ?? 0
    }
}

extension View {
    /// Opens the train of `state` over the whole screen, or over the card in the map layout
    func trainViewer(_ state: TrainViewerState, language: AppLanguage) -> some View {
        modifier(TrainViewerCover(state: state, language: language))
    }
}

private struct TrainViewerCover: ViewModifier {
    let state: TrainViewerState
    let language: AppLanguage
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content.fullScreenCover(
            isPresented: Binding(get: { state.opened != nil && !router.isSplit }, set: { if !$0 { state.drop() } })
        ) {
            if let opened = state.opened {
                TrainViewer(state: state, opened: opened)
                    // A presented controller takes its layout direction from UIKit, not the presenter's environment
                    .appLanguage(language)
                    // Not `preferredColorScheme`, which turns the status bar dark and leaves it so over the trip's photo
                    .environment(\.colorScheme, colorScheme)
                    .presentationBackground(.clear)
            }
        }
        .onChange(of: state.opened != nil) { _, isOpen in
            guard router.isSplit else { return }
            if isOpen { router.openInCard(state) } else { router.closeInCard(state) }
        }
        // The map beside the card may take it to another screen
        .onDisappear {
            guard router.openTrain?.viewer === state else { return }
            router.closeInCard(state)
            state.drop()
        }
    }
}

/// The open train of `state` over the card its trip is in, in the map layout
struct TrainViewerInCard: View {
    let state: TrainViewerState

    var body: some View {
        if let opened = state.opened {
            TrainViewer(state: state, opened: opened)
                .environment(\.isInCard, true)
                .transition(.identity)
        }
    }
}

/// The open train over the whole screen or card, to look through car by car. The car on the station's row grows into place, the
/// others fading in already coupled to it, and the car the rider closes it at goes back to the row.
private struct TrainViewer: View {
    let state: TrainViewerState
    let opened: TrainViewerState.Opened

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isInCard) private var isInCard
    @State private var motion = TrainTransition()
    @GestureState private var dragging = false
    /// With Reduce Motion the open train fades in and out in place
    @State private var fade: CGFloat = 1
    @State private var isClosing = false
    @State private var position: ScrollPosition
    @State private var settled: Int
    @State private var images: [CarArt: UIImage] = [:]
    /// The top of the rails, in the window
    @State private var rails: CGFloat = 0
    /// Whether the drag under way closes the train, once it's clear which way it goes
    @State private var dragCloses: Bool?

    init(state: TrainViewerState, opened: TrainViewerState.Opened) {
        self.state = state
        self.opened = opened
        let car = opened.pager.initial
        _position = State(initialValue: ScrollPosition(idType: Int.self))
        _settled = State(initialValue: car)
        let art = CarArt(opened.cars[car])
        // The row has it on screen; the others are read on the way
        _images = State(initialValue: opened.pictures[art.rawValue].flatMap(TrainImages.image).map { [art: $0] } ?? [:])
    }

    private var cars: [TrainCar] { opened.cars }
    private var pager: TrainPager { opened.pager }
    /// It travels the way the text reads, as on the row and in the header
    private var runsLeft: Bool { layoutDirection == .rightToLeft }

    var body: some View {
        GeometryReader { screen in
            // A car fits the screen with the ends of its neighbours
            let metre = min(screen.size.width * 0.88 / 26, 20)
            VStack(alignment: .leading, spacing: 0) {
                closeButton
                TrainTitle(train: opened.train)
                GeometryReader { area in
                    let height = metre * CarArt.top
                    // The train stands above the middle, with its car's details under it
                    let above = min(max((area.size.height - height - 240) / 2, 20), 140)
                    carPages(width: area.size.width, top: above + height + 12)
                        .modifier(ComesWithTrain(motion: motion, distance: rowDistance))
                        .onChange(of: area.frame(in: .global).minY + above + height, initial: true) { rails = $1 }
                }
                WholeTrain(cars: cars, pager: pager, settled: settled, heading: heading, runsLeft: runsLeft, onSelect: travel)
            }
            .modifier(FadesInLate(motion: motion))
            .background {
                TrainScene(
                    motion: motion, state: state, opened: opened, images: images, metre: metre, rails: rails,
                    runsLeft: runsLeft, isClosing: isClosing
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        .opacity(reduceMotion ? fade : (state.covers ? 1 : 0))
        .contentShape(.rect)
        // In the card, a pull is the card's own
        .simultaneousGesture(dragToClose, isEnabled: !isInCard)
        .onChange(of: dragging) { _, active in
            guard !active else { return }
            dragCloses = nil
            // A system gesture can cancel the pull without sending onEnded.
            if !isClosing, motion.pull != .zero {
                withAnimation(.snappy(duration: 0.28)) { motion.pull = .zero }
            }
        }
        .modifier(TicksPastCars(pager: pager))
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
        .accessibilityIdentifier("train-viewer")
        .task {
            // Let the cover lay out its first page before starting the clock on the zoom.
            await Task.yield()
            guard !Task.isCancelled, !isClosing else { return }
            open()
        }
        .task {
            for art in cars.art where images[art] == nil {
                guard let picture = opened.pictures[art.rawValue] else { continue }
                if let image = await TrainImages.load(picture) { images[art] = image }
            }
        }
    }

    // MARK: There and back

    private func open() {
        if reduceMotion {
            motion.progress = 1
            fade = 0
            withAnimation(.easeOut(duration: 0.25)) { fade = 1 }
        } else {
            state.covers = true
            withAnimation(.timingCurve(0.4, 0, 0.32, 1, duration: 0.54)) { motion.progress = 1 }
        }
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        if reduceMotion {
            // The row is visible through the fade.
            state.rememberCar()
            withAnimation(.easeOut(duration: 0.25)) { fade = 0 } completion: { state.drop() }
        } else {
            // End on the row's frame. Waiting for a spring's invisible tail blocks taps on the trip.
            withAnimation(.timingCurve(0.25, 0, 0.25, 1, duration: 0.3), completionCriteria: .removed) {
                motion.progress = 0
            } completion: {
                state.drop()
            }
        }
    }

    /// Keep a horizontal swipe in the pager. Once a downward pull wins, follow the finger in both axes.
    private var dragToClose: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { drag in
                if dragCloses == nil { dragCloses = drag.translation.height > abs(drag.translation.width) * 1.5 }
                guard dragCloses == true, !isClosing, !reduceMotion else { return }
                // Ease into the distance already travelled before the gesture chose a direction.
                withAnimation(.interactiveSpring(response: 0.09, dampingFraction: 1, blendDuration: 0)) {
                    motion.pull = drag.translation.height > 0 ? drag.translation : .zero
                }
            }
            .onEnded { drag in
                guard dragCloses == true, !isClosing else { return }
                if TrainTransition.shouldClose(distance: drag.translation.height, velocity: drag.velocity.height) {
                    close()
                }
            }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(Localized.string("common.close"))
        .accessibilityIdentifier("train-viewer-close")
        .padding(.horizontal, 16)
        // Clear of the card's round corner
        .padding(.top, isInCard ? 16 : 8)
        .padding(.bottom, 12)
    }

    // MARK: The cars

    /// The cars as they stand on the screen from left to right, whichever way the text reads: the train's back is ahead of
    /// a swipe
    private var order: [Int] { runsLeft ? Array(cars.indices) : cars.indices.reversed() }

    private func carPages(width: CGFloat, top: CGFloat) -> some View {
        let last = CGFloat(cars.count - 1)
        let first = runsLeft ? CGFloat(pager.initial) : last - CGFloat(pager.initial)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(order, id: \.self) { index in
                    ScrollView {
                        CarDetails(cars: cars, index: index)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .environment(\.layoutDirection, layoutDirection)
                    .padding(.top, top)
                    .frame(width: width)
                    .accessibilityHidden(index != settled)
                }
            }
            .scrollTargetLayout()
        }
        // The car's own page: a scroll position's first id is ignored here
        .defaultScrollAnchor(UnitPoint(x: first / max(last, 1), y: 0), for: .initialOffset)
        .scrollPosition($position)
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat?.self) {
            $0.containerSize.width > 0 && $0.contentSize.width > 0 ? $0.contentOffset.x / $0.containerSize.width : nil
        } action: { _, offset in
            guard let offset, !isClosing else { return }
            pager.move(to: runsLeft ? offset : last - offset)
        }
        .onScrollPhaseChange { _, phase in if phase == .idle { settled = pager.current } }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// How far under their place on the screen the rails are on the row
    private func rowDistance() -> CGFloat {
        guard let card = state.cards[opened.train.trainNumber] else { return 0 }
        return card.minY + CarArt.top * card.width / CarArt(cars[pager.current]).cardWidth - rails
    }

    private func travel(to car: Int) {
        let distance = abs(CGFloat(car) - pager.page)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32 + 0.06 * distance)) { position.scrollTo(id: car) }
    }

    private var heading: TrainHeading? { Stations.app.heading(ofRun: opened.train.routeStations.map(\.stationId)) }
}

/// A tick for every car on the way, as it takes over from the last one. Apart from the viewer, so a new car doesn't
/// update all of it mid-swipe.
private struct TicksPastCars: ViewModifier {
    let pager: TrainPager

    func body(content: Content) -> some View { content.haptic(.selection, trigger: pager.current) }
}

/// The screen's text comes in as the train arrives
@Animatable
private struct FadesInLate: ViewModifier {
    var motion: TrainTransition

    func body(content: Content) -> some View { content.opacity(motion.details) }
}

/// The car's details keep under it on the way, or it would run over them
@Animatable
private struct ComesWithTrain: ViewModifier {
    var motion: TrainTransition
    @AnimatableIgnored let distance: () -> CGFloat

    func body(content: Content) -> some View {
        let progress = motion.progress
        let row = progress < 1 ? (1 - progress) * distance() : 0
        return content.offset(y: row + progress * motion.pull.height)
    }
}

/// The train between its row and its place on the screen, with what's behind it
@Animatable
private struct TrainScene: View {
    var motion: TrainTransition
    @AnimatableIgnored let state: TrainViewerState
    @AnimatableIgnored let opened: TrainViewerState.Opened
    @AnimatableIgnored let images: [CarArt: UIImage]
    /// Points to the metre
    @AnimatableIgnored let metre: CGFloat
    @AnimatableIgnored let rails: CGFloat
    @AnimatableIgnored let runsLeft: Bool
    @AnimatableIgnored let isClosing: Bool

    @AnimatableIgnored @Environment(\.appTheme) private var theme
    @AnimatableIgnored @Environment(\.colorScheme) private var colorScheme

    private var cars: [TrainCar] { opened.cars }
    private var pager: TrainPager { opened.pager }

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let progress = motion.progress
            let open = TrainPlace(
                scale: metre * motion.zoom, front: proxy.size.width / 2 + motion.pull.width,
                rails: rails - origin.y + motion.pull.height)
            // Only observe the current car during the transition. Once open, the whole train moves together.
            let onRow = progress == 1 && motion.pull == .zero ? nil : pager.current
            let row = onRow.flatMap { rowPlace(of: cars[$0], origin: origin) }
            let place = row?.towards(open, progress) ?? open
            let scale = (runsLeft ? -open.scale : open.scale) * (row == nil ? 1 : progress)
            Canvas { context, size in
                // Keep the emerging rail under the wheels, then leave it behind on dismissal.
                let track = isClosing || motion.pull != .zero ? rails - origin.y : place.rails
                background(in: &context, size: size, rails: track)
            }
            // Lay out the coupled cars at full size once. Zoom the whole train from the front at rail level.
            train(onRow: row == nil ? nil : onRow)
                .compositingGroup()
                .scaleEffect(metre > 0 ? place.scale / metre : 1, anchor: .topLeading)
                .modifier(TrainOffset(cars: cars, pager: pager, scale: scale, place: place))
        }
        .clipped()
        // Drawn in the window's own directions
        .environment(\.layoutDirection, .leftToRight)
    }

    private func rowPlace(of car: TrainCar, origin: CGPoint) -> TrainPlace? {
        let art = CarArt(car)
        guard let card = state.cards[opened.train.trainNumber], card.width > 0, let picture = opened.pictures[art.rawValue]
        else { return nil }
        let bounds = card.offsetBy(dx: -origin.x, dy: -origin.y)
        return TrainPlace.onCard(bounds, art: art, picture: picture, start: car.start, runsLeft: runsLeft)
    }

    private func background(in context: inout GraphicsContext, size: CGSize, rails: CGFloat) {
        var behind = context
        behind.opacity = motion.backdrop
        let railOpacity = motion.railOpacity(isClosing: isClosing)
        if colorScheme == .dark {
            behind.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.colors.secondaryBackground.color))
            context.opacity = railOpacity
            context.fill(
                Path(CGRect(x: 0, y: rails, width: size.width, height: 2)),
                with: .color(RouteColors.line(.idle, theme: theme).color))
        } else {
            Daylight.draw(in: &behind, size: size, rails: rails, railOpacity: railOpacity)
        }
    }

    private func train(onRow: Int?) -> some View {
        let place = TrainPlace(scale: metre, front: 0, rails: 0)
        let joined = motion.details
        return ZStack {
            // From the last car, as each one's end hides behind the car ahead
            ForEach(cars.indices.reversed(), id: \.self) { index in
                let art = CarArt(cars[index])
                let start = cars[index].start
                part(art, at: place, start: start).opacity(index == onRow ? 1 : joined)
                if index > 0, art.hasBellows {
                    part(.desiroBellows, at: place, start: start).opacity(joined)
                }
            }
        }
    }

    @ViewBuilder private func part(_ art: CarArt, at place: TrainPlace, start: CGFloat) -> some View {
        if let picture = opened.pictures[art.rawValue], let image = images[art] {
            let rect = place.rect(of: picture, start: start, runsLeft: runsLeft)
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
    }
}

/// During a swipe only the translation changes. SwiftUI can reuse the images and the entire background.
private struct TrainOffset: ViewModifier {
    let cars: [TrainCar]
    let pager: TrainPager
    let scale: CGFloat
    let place: TrainPlace

    func body(content: Content) -> some View {
        // Combine the opposing translations before rendering so they don't round to separate pixels.
        let x = place.front + cars.focus(at: pager.page) * scale
        content.transformEffect(CGAffineTransform(translationX: x, y: place.rails))
    }
}

/// Light mode's setting: a white train is lost on a white page, so it stands on the ground under a daytime sky.
private enum Daylight {
    // Darkest at the top as a sky is, and still dark enough behind the train for its white roof to stand out
    static let skyBase: UInt32 = 0xFFB3_D1EB
    static let groundTop: UInt32 = 0xFFE7_ECF2
    static let sky: [(CGFloat, UInt32)] = [(0, 0xFF7E_A9D6), (0.46, 0xFF96_BCE0), (0.84, 0xFFA9_CAE7), (1, skyBase)]
    static let ground: [(CGFloat, UInt32)] = [(0, groundTop), (0.18, 0xFFEE_F1F6), (1, 0xFFF1_F4F8)]
    static let rail: UInt32 = 0xFF67_7B93
    static let shadow: UInt32 = 0x0018_2A42
    static let labelOnSky = DynamicColor(.argb(0xFF26_3A4F))
    static let labelOnGround = DynamicColor(.argb(0xFF52_606F))

    /// The sky down to the `rails`, the ground under them and the train's shadow on both
    static func draw(in context: inout GraphicsContext, size: CGSize, rails: CGFloat, railOpacity: CGFloat) {
        func color(_ argb: UInt32) -> Color { DynamicColor(.argb(argb)).color }
        func band(_ top: CGFloat, _ bottom: CGFloat, _ stops: [(CGFloat, UInt32)]) {
            guard bottom > top else { return }
            let gradient = Gradient(stops: stops.map { .init(color: color($0.1), location: $0.0) })
            context.fill(
                Path(CGRect(x: 0, y: top, width: size.width, height: bottom - top)),
                with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom)))
        }
        func shade(_ opacity: Double) -> UInt32 { shadow | UInt32(opacity * 255) << 24 }
        // Soften the horizon with the track, or the boundary itself reads as a rail.
        let blend = 24 * (1 - railOpacity)
        band(0, rails - blend, sky)
        band(rails - blend, rails + blend, [(0, skyBase), (1, groundTop)])
        band(rails + blend, size.height, ground)
        guard railOpacity > 0 else { return }
        context.opacity *= railOpacity
        // Under the cars, behind their wheels
        band(rails - 9, rails, [(0, shade(0)), (1, shade(0.15))])
        context.fill(Path(CGRect(x: 0, y: rails, width: size.width, height: 2)), with: .color(color(rail)))
        band(rails + 2, rails + 7, [(0, shade(0.2)), (1, shade(0.05))])
        band(rails + 2, rails + 24, [(0, shade(0.09)), (0.45, shade(0.03)), (1, shade(0))])
    }
}

private struct TrainTitle: View {
    let train: Train

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let lastStop = Stations.app.name(train.lastStopStationId, language)
        let counts = [
            train.visaWagonData?.totalCars.flatMap { $0 > 0 ? Localized.string("routeDetails.carsCount", $0) : nil },
            train.visaWagonData?.seats.flatMap { $0 > 0 ? Localized.string("routeDetails.seatsCount", $0) : nil },
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: 0) {
            Text(Localized.string("serviceStatus.trainNumber", String(train.trainNumber)))
                .font(theme.headingFont(size: 28))
            if !lastStop.isEmpty {
                Text(Localized.string("common.toStationName", lastStop)).font(theme.subheadingFont(size: 17, weight: .medium))
            }
            if !counts.isEmpty {
                Text(counts.joined(separator: " · "))
                    .font(theme.labelFont(size: 15))
                    // The app's label grey is for white pages: it's too faint on the sky
                    .foregroundStyle(colorScheme == .dark ? theme.colors.label : Daylight.labelOnSky)
                    .padding(.top, 4)
            }
        }
        .foregroundStyle(theme.colors.text)
        .maxFontScale(1.4)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The car's name, where it is on the train and what a passenger finds on it
private struct CarDetails: View {
    let cars: [TrainCar]
    let index: Int

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let car = cars[index]
        VStack(alignment: .leading, spacing: 0) {
            Text(cars.name(of: index)).font(theme.subheadingFont(size: 22)).foregroundStyle(theme.colors.text)
            if let place {
                Text(NativeStrings.string(place))
                    .font(theme.labelFont(size: 15))
                    .foregroundStyle(colorScheme == .dark ? theme.colors.label : Daylight.labelOnGround)
            }
            // The rest is about a car's passengers
            if let wagon = car.wagon {
                VStack(alignment: .leading, spacing: 12) {
                    if wagon.handicapped {
                        fact("figure.roll", Localized.string("routeDetails.wheelchairAccessible"), standsOut: true)
                    }
                    if wagon.bicycle {
                        fact("bicycle", Localized.string("routeDetails.bicyclesAllowed"), standsOut: true)
                    }
                    fact("stairs", NativeStrings.string(car.shape.isSingleDeck ? "trainViewer.singleDeck" : "trainViewer.doubleDeck"))
                    if let closedTo { fact("nosign", NativeStrings.string("trainViewer.noWayThrough", closedTo)) }
                }
                .padding(.top, 18)
            }
        }
        .maxFontScale(1.6)
        .accessibilityElement(children: .combine)
    }

    private var place: String? {
        if index == 0 { return "trainViewer.front" }
        if index == cars.count - 1 { return "trainViewer.end" }
        return cars[index - 1].wagon == nil || cars[index + 1].wagon == nil ? "trainViewer.nextToLocomotive" : nil
    }

    /// The number of the car across the couplers, between two sets coupled nose to nose
    private var closedTo: Int? {
        guard cars[index].shape == .desiroCab else { return nil }
        if cars[index].turned { return index + 2 <= cars.count ? index + 2 : nil }
        return index > 0 ? index : nil
    }

    private func fact(_ symbol: String, _ text: String, standsOut: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(standsOut ? DynamicColor(.argb(0xFFFF_FFFF)) : theme.colors.text)
                .frame(width: 36, height: 36)
                .background(standsOut ? theme.colors.primary.color : theme.colors.text.color.opacity(0.08), in: .circle)
                .accessibilityHidden(true)
            Text(text).font(theme.labelFont(size: 16)).foregroundStyle(theme.colors.text)
        }
    }
}

/// All the cars in a strip, with where the wheelchair and bicycle ones are and which ends point north and south; a tap
/// goes to a car.
private struct WholeTrain: View {
    let cars: [TrainCar]
    let pager: TrainPager
    let settled: Int
    let heading: TrainHeading?
    let runsLeft: Bool
    let onSelect: (Int) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            FlexRow {
                ForEach(runsLeft ? Array(cars.indices) : cars.indices.reversed(), id: \.self) { index in
                    // The gap is on the car's left: ahead of it, or behind it
                    if index != (runsLeft ? 0 : cars.count - 1) {
                        Color.clear.frame(width: isBetweenSets(runsLeft ? index : index + 1) ? 6 : 2, height: 1)
                    }
                    WholeTrainCar(car: cars[index], highlight: pager.highlights[index], runsLeft: runsLeft)
                        .frame(height: 48)
                        .contentShape(.rect)
                        .onTapGesture { onSelect(index) }
                        .accessibilityElement()
                        .accessibilityLabel(facts(index))
                        .accessibilityAddTraits(index == settled ? [.isButton, .isSelected] : .isButton)
                        .accessibilitySortPriority(Double(-index))
                        .accessibilityIdentifier("train-viewer-car-\(index)")
                        .flex(cars[index].wagon == nil ? 0.67 : 1)
                }
            }
            .accessibilityElement(children: .contain)
            if let heading {
                // The front points where the train is going
                let north = Text(NativeStrings.string("trainViewer.northEnd"))
                let south = Text(NativeStrings.string("trainViewer.southEnd"))
                let isNorthOnLeft = (heading == .north) == runsLeft
                HStack {
                    isNorthOnLeft ? north : south
                    Spacer()
                    isNorthOnLeft ? south : north
                }
                .font(theme.labelFont(size: 13))
                .foregroundStyle(colorScheme == .dark ? theme.colors.label : Daylight.labelOnGround)
                .maxFontScale(1.4)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    /// Whether the car's front end is coupled to the set ahead
    private func isBetweenSets(_ index: Int) -> Bool { cars[index].shape == .desiroCab && !cars[index].turned }

    private func facts(_ index: Int) -> String {
        [
            cars.name(of: index),
            cars[index].wagon?.handicapped == true ? Localized.string("routeDetails.wheelchairAccessible") : nil,
            cars[index].wagon?.bicycle == true ? Localized.string("routeDetails.bicyclesAllowed") : nil,
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct WholeTrainCar: View {
    let car: TrainCar
    let highlight: TrainPager.Highlight
    let runsLeft: Bool

    @Environment(\.appTheme) private var theme

    var body: some View {
        // How much of the screen the car has
        let near = highlight.fraction
        let left: CGFloat = (runsLeft ? car.cabAhead : car.cabBehind) ? 14 : 3
        let right: CGFloat = (runsLeft ? car.cabBehind : car.cabAhead) ? 14 : 3
        HStack(spacing: 2) {
            if car.wagon?.handicapped == true { Image(systemName: "figure.roll") }
            if car.wagon?.bicycle == true { Image(systemName: "bicycle") }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(near > 0.5 ? DynamicColor(.argb(0xFFFF_FFFF)) : theme.colors.text)
        .accessibilityHidden(true)
        .frame(maxWidth: .infinity)
        .frame(height: 26)
        .background {
            ZStack {
                theme.colors.text.color.opacity(0.14 * (1 - near))
                theme.colors.primary.color.opacity(near)
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: left, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: right,
                    style: .continuous))
        }
    }
}

extension [TrainCar] {
    /// "Car 2 of 8", as counted from the front without the locomotive
    fileprivate func name(of index: Int) -> String {
        guard self[index].wagon != nil else { return NativeStrings.string("trainViewer.locomotive") }
        let coaches = indices.filter { self[$0].wagon != nil }
        return NativeStrings.string("trainViewer.carOfCars", (coaches.firstIndex(of: index) ?? 0) + 1, coaches.count)
    }

    /// Metres from the train's front to the middle of the car at `page`, or between two of them mid-swipe
    fileprivate func focus(at page: CGFloat) -> CGFloat {
        let index = Swift.min(Swift.max(Int(page.rounded(.down)), 0), count - 1)
        let next = Swift.min(index + 1, count - 1)
        let part = Swift.min(Swift.max(page - CGFloat(index), 0), 1)
        return self[index].center + (self[next].center - self[index].center) * part
    }
}
