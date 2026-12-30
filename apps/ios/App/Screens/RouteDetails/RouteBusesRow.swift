import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving the destination station: an inset group under its own title, as the settings are. "All lines"
/// opens the departure board; the group holds the next departure of each line the rider starred there, and a line
/// opens in place, as on the board. A starred line that doesn't leave in the hour keeps its row, saying so. Before any
/// are starred, it asks the rider to choose. Every state keeps the title and the group, so the answer fills them in
/// place rather than pushing the screen down. RN has no such section; the Android app's is `RouteBusesRow` in
/// `ui/buses/DestinationBuses.kt`.
struct RouteBusesRow: View {
    let summary: BusSummary
    var actions = RouteBusesActions()
    /// Names the station in the title, for when it isn't the one right above
    var stationName: String?

    private var transitApp: TransitApp? { actions.transitApp }
    private var installedTransitApps: [TransitApp] { actions.installedTransitApps }
    private var onOpenBoard: () -> Void { actions.onOpenBoard }
    private var onExpand: () -> Void { actions.onExpand }
    private var onOpenLine: (BusLine, BusStop?, TransitApp, Bool) -> Void { actions.onOpenLine }

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A starred line opens in place, with what the board's row would show; its `BoardRow.id`
    @State private var expandedLine: String?

    var body: some View {
        switch summary {
        case .hidden:
            EmptyView()
        case .loading(let favorites):
            section {
                header(opensBoard: favorites > 0)
                group {
                    // Before any line is starred the answer is the same row, which opens the board whatever it holds
                    if favorites == 0 {
                        choose
                    } else {
                        ForEach(0..<favorites, id: \.self) { index in
                            BusSkeletonRow()
                                .padding(.horizontal, Spacing[3])
                                .overlay(alignment: .top) {
                                    if index > 0 { BusSeparator().padding(.leading, Spacing[3]) }
                                }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(NativeStrings.string("buses.row.loading"))
                    }
                }
            }
        case .later, .none, .unavailable:
            section {
                // Too far ahead for bus times, the board would hold nothing yet
                header(opensBoard: summary != .later)
                group {
                    caption(
                        summary == .later
                            ? "buses.row.later" : summary == .none ? "buses.row.none" : "buses.unavailable")
                }
            }
            .transition(.opacity)
        case .departures(let next, let favorites, let quiet):
            let several = BusLines.linesAtSeveralStops(next: next, quiet: quiet)
            section {
                header(opensBoard: favorites > 0)
                group {
                    if favorites == 0 { choose }
                    ForEach(Array(next.enumerated()), id: \.element.id) { index, row in
                        departure(row, stopName: several.contains(row.line.id) ? row.stop?.name : nil)
                            .overlay(alignment: .top) {
                                if index > 0 { BusSeparator().padding(.leading, Spacing[3]) }
                            }
                    }
                    ForEach(Array(quiet.enumerated()), id: \.element.rowId) { index, line in
                        BusQuietRow(line: line, stopName: several.contains(line.id) ? line.stopName : nil)
                            .padding(.horizontal, Spacing[3])
                            .overlay(alignment: .top) {
                                if index > 0 || !next.isEmpty { BusSeparator().padding(.leading, Spacing[3]) }
                            }
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private func departure(_ row: BoardRow, stopName: String?) -> some View {
        let isExpanded = expandedLine == row.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    expandedLine = isExpanded ? nil : row.id
                }
                if !isExpanded { onExpand() }
            } label: {
                BusRow(row: row, isExpanded: isExpanded, stopName: stopName)
                    .padding(.horizontal, Spacing[3])
                    .contentShape(.rect)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(BusRowText.spoken(row, uses12HourClock: uses12HourClock, stopName: stopName))
            .accessibilityValue(NativeStrings.string(isExpanded ? "buses.expanded" : "buses.collapsed"))
            .accessibilityHint(isExpanded ? "" : NativeStrings.string("buses.expandHint"))
            .accessibilityIdentifier("route-bus-\(row.id)")
            if isExpanded {
                BusRowDetails(
                    row: row, transitApp: transitApp, installedTransitApps: installedTransitApps,
                    onOpen: { onOpenLine(row.line, row.stop, $0, $1) }
                )
                .transition(.opacity)
            }
        }
    }

    private func section(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[4])
    }

    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16, style: .continuous))
    }

    /// The title, and a link to the whole board whenever it has bus times to show: its own button, so a press shows on
    /// the link alone
    private func header(opensBoard: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(stationName.map { NativeStrings.string("buses.titleFrom", $0) } ?? NativeStrings.string("buses.title"))
                .contentTransition(.identity)
                .font(theme.subheadingFont(size: 17))
                .foregroundStyle(theme.colors.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing[3])
            if opensBoard { allLines }
        }
        .padding(.leading, Spacing[1])
        .padding(.bottom, Spacing[2])
        .frame(minHeight: 36)
    }

    private var allLines: some View {
        Button(action: onOpenBoard) {
            Text(NativeStrings.string("buses.row.all"))
                .font(theme.labelFont(size: 15))
                .foregroundStyle(theme.colors.accentText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .accessibilityHint(NativeStrings.string("buses.row.hint"))
        .accessibilityIdentifier("route-buses")
    }

    /// As tall as the "Choose your lines" row, so a caption in its place moves nothing
    private func caption(_ key: String) -> some View {
        Text(NativeStrings.string(key))
            .font(theme.labelFont(size: 14.5))
            .foregroundStyle(theme.colors.label)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing[3])
            .padding(.vertical, Spacing[3])
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
    }

    /// Before any line is starred: opens the board, where they are starred
    private var choose: some View {
        Button(action: onOpenBoard) {
            HStack(spacing: Spacing[3]) {
                chooseBadge
                Text(NativeStrings.string("buses.row.choose"))
                    .font(theme.labelFont(size: 16, weight: .semibold))
                    .foregroundStyle(theme.colors.text)
                Spacer(minLength: 0)
            }
            .padding(Spacing[3])
            .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .accessibilityHint(NativeStrings.string("buses.row.hint"))
        .accessibilityIdentifier("route-buses-choose")
    }

    private var chooseBadge: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.colors.accentText.color.opacity(0.12))
                .frame(width: 42, height: 42)
                .overlay {
                    Image(systemName: "bus.fill")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(theme.colors.accentText)
                }
            Circle()
                .fill(theme.colors.secondaryBackground.color)
                .frame(width: 18, height: 18)
                .shadow(color: Color.black.opacity(0.12), radius: 2, y: 1)
                .overlay {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Palette.orangeMuted.color)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(width: 45, height: 45)
        .accessibilityHidden(true)
    }
}

/// What route details' buses section opens, and the app it opens lines in
struct RouteBusesActions {
    /// The app the rider opens lines in; nil until they pick
    var transitApp: TransitApp?
    /// The transit apps installed on this phone; defaults to all for previews
    var installedTransitApps: [TransitApp] = TransitApp.allCases
    /// Opens the departure board
    var onOpenBoard: () -> Void = {}
    /// A line opened in place
    var onExpand: () -> Void = {}
    /// The line, from the stop it leaves from; Bool is true when explicitly chosen from the app menu
    var onOpenLine: (BusLine, BusStop?, TransitApp, Bool) -> Void = { _, _, _, _ in }
}

/// A starred line that doesn't leave in the hour, while others do: its row as a departure's, dimmed, with a dash where
/// the time goes. VoiceOver says why.
private struct BusQuietRow: View {
    let line: FavoriteBusLine
    /// As on `BusRow`
    var stopName: String?

    @Environment(\.appTheme) private var theme

    var body: some View {
        let quiet = NativeStrings.string("buses.row.quiet")
        HStack(spacing: 12) {
            BusLineBadge(line: line.line, color: line.color, size: 15)
                .opacity(0.45)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: line.destination)
                    .font(theme.labelFont(size: 16.5))
                    .foregroundStyle(theme.colors.label)
                    .lineLimit(1)
                    .maxFontScale(1.25)
                if let stopName { BusRowStop(name: stopName) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            dash
        }
        .frame(minHeight: BusRow.lineHeight)
        .padding(.vertical, Spacing[3])
        .frame(minHeight: BusRow.oneLineHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [NativeStrings.string("buses.line", line.line), line.destination.isEmpty ? nil : line.destination, stopName]
                .compactMap { $0 }.joined(separator: ", ") + ". " + quiet)
    }

    /// In the time's face (`BusClock`), dimmed
    @ViewBuilder private var dash: some View {
        let dash = Text(verbatim: "—").foregroundStyle(theme.colors.label)
        if theme.timeFont != nil {
            dash.font(theme.routeTimeFont(size: 18, weight: .bold))
        } else {
            dash.systemFont(size: 18, weight: .bold)
        }
    }
}

/// A departure's row while the times load: the same frame as `BusRow`, with bars where its words go
private struct BusSkeletonRow: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        let fill = theme.colors.label.color.opacity(0.18)
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(fill)
                .frame(width: BusLineBadge.width(size: 15), height: BusRow.lineHeight)
            Capsule().fill(fill).frame(width: 130, height: 14)
            Spacer(minLength: 0)
            Capsule().fill(fill).frame(width: 56, height: 16)
        }
        .padding(.vertical, Spacing[3])
        .frame(minHeight: BusRow.oneLineHeight)
        .opacity(dim ? 0.5 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}
