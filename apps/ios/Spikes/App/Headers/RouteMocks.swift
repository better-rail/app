import BetterRailKit
import SwiftUI

/// `route-details-header.tsx`: the origin's photo with a dark gradient, and the two station pills overlapping its
/// bottom edge. RN pins it above the list; here it scrolls with the content, so the bar can sit over the list.
struct RouteHeaderMock: View {
    let language: AppLanguage
    let palette: Palette

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 200)
                .overlay { BundledImage(name: "tlv-center") }
                .overlay {
                    LinearGradient(
                        colors: [.black.opacity(0.75), .black.opacity(0.05)], startPoint: .top, endPoint: .bottom)
                }
                .clipped()

            ZStack {
                HStack(spacing: 20) {
                    pill(MockData.originId)
                    pill(MockData.destinationId)
                }
                Image(systemName: "arrow.forward")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .glassEffect(.regular.tint(palette.secondary), in: .circle)
            }
            .padding(.horizontal, 16)
            .padding(.top, -20)
        }
    }

    private func pill(_ id: Int) -> some View {
        Text(MockData.shortName(id, language))
            .font(.spikeHeebo(17, .medium))
            .foregroundStyle(palette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(palette.secondaryLighter, in: .capsule)
            .shadow(color: palette.dim.opacity(0.45), radius: 1, y: 1)
    }
}

/// `route-list-screen.tsx`: header, then the day's date card and route cards.
struct RouteListMock: View {
    let style: HeaderStyle
    let language: AppLanguage
    let scrolled: Bool
    @State private var position = ScrollPosition(edge: .top)
    @State private var overPhoto = true
    @State private var showFilter = SpikeConfig.screen == .filter

    var body: some View {
        Themed { palette in
            ScrollView {
                VStack(spacing: 0) {
                    RouteHeaderMock(language: language, palette: palette)
                    LazyVStack(spacing: 12) {
                        Text(MockData.routes[0].departure.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(language.locale)))
                            .font(.spikeHeebo(15, .bold))
                            .foregroundStyle(palette.label)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 14)
                            .background(palette.cardBackground.opacity(0.8), in: .capsule)
                            .padding(.top, 16)
                        ForEach(MockData.routes, id: \.train) { route in
                            RouteCardMock(
                                train: route.train, platform: route.platform, departure: route.departure,
                                arrival: route.arrival, language: language, palette: palette)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
            .scrollPosition($position)
            .background(palette.background)
            .ignoresSafeArea(edges: style == .glass ? .top : [])
            .mockHeader(style, palette: palette)
            .photoUnderBar(style, overPhoto: $overPhoto)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("favorites.title", language), systemImage: "star") {}
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu(L("routes.routeActions", language), systemImage: "ellipsis") {
                        Button(L("fares.title", language), systemImage: "shekelsign") {}
                        Button(L("routes.filter", language), systemImage: "line.3.horizontal.decrease") {}
                    }
                }
            }
            .task {
                guard scrolled else { return }
                try? await Task.sleep(for: .milliseconds(400))
                position.scrollTo(y: 560)
            }
            .sheet(isPresented: $showFilter) {
                FilterSheetMock(language: language)
                    .presentationDetents([.height(470)])
                    .presentationDragIndicator(.visible)
                    .sheetBackground(style, palette: palette)
            }
        }
    }
}

/// `route-card.tsx`: train number and platform, then departure, duration and arrival.
struct RouteCardMock: View {
    let train: Int
    let platform: Int
    let departure: Date
    let arrival: Date
    let language: AppLanguage
    let palette: Palette

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("#\(train)")
                    .font(.spikeHeebo(12, .bold))
                Spacer()
                Text("\(L("routeDetails.platform", language)) \(platform)")
                    .font(.spikeHeebo(12, .bold))
            }
            .foregroundStyle(palette.text)
            .padding(.bottom, 4)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.separator).frame(height: 0.5) }

            HStack {
                time(departure, label: L("routes.departure", language), alignment: .leading)
                dashes
                VStack(spacing: 0) {
                    Text("0:38")
                        .font(.spikeHeebo(15, .medium))
                    Text(L("routes.noChange", language))
                        .font(.spikeHeebo(12))
                        .foregroundStyle(palette.label)
                }
                .foregroundStyle(palette.text)
                dashes
                time(arrival, label: L("routes.arrival", language), alignment: .trailing)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 16)
        .background(palette.cardBackground, in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.05), radius: 2)
    }

    private var dashes: some View {
        Line()
            .stroke(palette.dim, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(maxWidth: 35, maxHeight: 1)
    }

    private func time(_ date: Date, label: String, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(label)
                .font(.spikeHeebo(12))
                .foregroundStyle(palette.label)
            Text(ClockFormat.time(date, use12Hour: language.uses12HourClock))
                .font(.spikeHeebo(24, .bold, relativeTo: .title))
                .foregroundStyle(palette.text)
        }
    }
}

extension View {
    /// A: the sheet painted in the theme background (RN's pre-glass `contentStyle`); B: the default iOS 26 sheet
    /// material (RN's transparent `contentStyle` today).
    @ViewBuilder
    func sheetBackground(_ style: HeaderStyle, palette: Palette) -> some View {
        switch style {
        case .opaque: presentationBackground(palette.background)
        case .glass: self
        }
    }

    /// In style B, while the photo is under the bar: dark glass items (RN forces a dark header theme there) and a
    /// light status bar. Once the list scrolls under the bar, both go back to the system default.
    func photoUnderBar(_ style: HeaderStyle, overPhoto: Binding<Bool>) -> some View {
        onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 150 } action: { _, value in
            overPhoto.wrappedValue = value
        }
        .toolbarColorScheme(style == .glass && overPhoto.wrappedValue ? .dark : nil, for: .navigationBar)
        .onChange(of: style == .glass && overPhoto.wrappedValue, initial: true) { _, light in
            StatusBar.light = light
        }
    }
}

struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// `route-details-screen.tsx`: header, the route timeline and the Start Ride bar.
struct RouteDetailsMock: View {
    let style: HeaderStyle
    let language: AppLanguage
    let scrolled: Bool
    @State private var overPhoto = true
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        let route = MockData.routes[0]
        Themed { palette in
            ScrollView {
                VStack(spacing: 0) {
                    RouteHeaderMock(language: language, palette: palette)
                    VStack(alignment: .leading, spacing: 0) {
                        // RN's "show full route": the train's earlier stops, greyed
                        ForEach(Array(MockData.earlierStopIds.enumerated()), id: \.element) { index, id in
                            let minutes = Double(MockData.earlierStopIds.count - index) * 8 * 60
                            stopRow(id, time: route.departure.addingTimeInterval(-minutes), palette)
                                .opacity(0.45)
                        }
                        stationCard(MockData.originId, time: route.departure, platform: route.platform, palette)
                        ForEach(Array(MockData.stopIds.enumerated()), id: \.element) { index, id in
                            stopRow(id, time: route.departure.addingTimeInterval(Double(index + 1) * 5 * 60), palette)
                        }
                        stationCard(MockData.destinationId, time: route.arrival, platform: 1, palette)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                    .padding(.bottom, 120)
                }
            }
            .scrollPosition($position)
            .background(palette.background)
            .ignoresSafeArea(edges: style == .glass ? .top : [])
            .mockHeader(style, palette: palette)
            .photoUnderBar(style, overPhoto: $overPhoto)
            .task {
                guard scrolled else { return }
                try? await Task.sleep(for: .milliseconds(400))
                position.scrollTo(y: 330)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu(L("routes.routeActions", language), systemImage: "ellipsis") {
                        Button(L("routes.share", language), systemImage: "square.and.arrow.up") {}
                        Button(L("routeDetails.addToCalendar", language), systemImage: "calendar") {}
                        Button(L("routeDetails.showAllStations", language), systemImage: "rectangle.expand.vertical") {}
                        Button(L("fares.title", language), systemImage: "shekelsign.circle") {}
                        Button(L("recurringRides.menuAction", language), systemImage: "repeat") {}
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {} label: {
                    Text(L("ride.startRide", language))
                        .font(.spikeHeebo(17, .bold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .tint(palette.primary)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
        }
    }

    private func stationCard(_ id: Int, time: Date, platform: Int, _ palette: Palette) -> some View {
        HStack(spacing: 12) {
            Text(ClockFormat.time(time, use12Hour: language.uses12HourClock))
                .font(.spikeHeebo(17, .bold))
            Circle().fill(palette.secondary).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(MockData.name(id, language))
                    .font(.spikeHeebo(17, .bold))
                Text("\(L("routeDetails.platform", language)) \(platform)")
                    .font(.spikeHeebo(13))
                    .foregroundStyle(palette.label)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(palette.text)
        .padding(14)
        .background(palette.cardBackground, in: .rect(cornerRadius: 12))
    }

    private func stopRow(_ id: Int, time: Date, _ palette: Palette) -> some View {
        HStack(spacing: 12) {
            Text(ClockFormat.time(time, use12Hour: language.uses12HourClock))
                .font(.spikeHeebo(14))
                .foregroundStyle(palette.label)
                .frame(minWidth: 64, alignment: .trailing)
            Rectangle().fill(palette.secondary).frame(width: 3, height: 44)
                .padding(.horizontal, 5.5)
            Text(MockData.name(id, language))
                .font(.spikeHeebo(15))
                .foregroundStyle(palette.text)
        }
        .padding(.leading, 0)
    }
}
