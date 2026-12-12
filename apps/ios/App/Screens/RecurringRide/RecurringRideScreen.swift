import BetterRailKit
import BetterRailUI
import SwiftUI
import UserNotifications

/// `recurring-ride-screen.tsx`: auto-starts a route's ride every week on the chosen days, or once on a date. Opened from
/// a route's menu (its stations and departure) or from Settings > Live (a saved ride's id).
struct RecurringRideScreen: View {
    let params: RecurringRideParams

    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        if let context = RecurringRideContext(params: params, state: environment.recurringRides.state, now: .now) {
            RecurringRideEditor(context: context)
        }
    }
}

/// What the sheet was opened for: the trip, and the saved ride it starts from
struct RecurringRideContext {
    /// The ride Settings opened; a saved ride keeps its kind
    var saved: RecurringRide?
    var trip: RecurringTrip
    var departureAt: Date
    /// The date of the train the sheet was opened from
    var openedDate: String?
    /// The saved ride, or the one the route menu shows for this train
    var initial: RecurringRide?
    /// Debug fixtures: nothing is saved or removed
    var isFixture = false

    init?(params: RecurringRideParams, state: RecurringRidesState, now: Date) {
        var params = params
        var fixture: RecurringRide?
        #if DEBUG
        if params == RecurringRideParams(), let demo = RecurringRideDemo.current {
            params = demo.params(now: now)
            fixture = demo.ride(now: now)
            isFixture = true
        }
        #endif
        let saved = fixture ?? params.rideId.flatMap { id in state.rides.first { $0.id == id } }
        // Deleting the ride re-renders with neither a saved ride nor a departure before the sheet closes
        let departureAt: Date? =
            if let saved {
                RecurringRideEditing.departure(on: saved.date?.isEmpty == false ? saved.date : nil, at: saved.departureTime)
            } else {
                // An RN timestamp, as RN's links carry it
                params.departureAt.flatMap { Double($0) }.flatMap { IsraelTime.date(fromLegacyMillis: $0) }
            }
        guard
            let departureAt,
            let originId = saved?.originId ?? params.originId.flatMap(Int.init),
            let destinationId = saved?.destinationId ?? params.destinationId.flatMap(Int.init),
            Stations.app[originId] != nil, Stations.app[destinationId] != nil
        else { return nil }
        // A route searched through a via station keeps it: without it the server could start a different itinerary
        let viaStationId = saved != nil ? saved?.viaStationId : params.viaStationId.flatMap(Int.init).flatMap { $0 == 0 ? nil : $0 }
        self.saved = saved
        self.departureAt = departureAt
        trip = RecurringTrip(
            originId: originId, destinationId: destinationId, viaStationId: viaStationId,
            departureTime: saved?.departureTime ?? ClockFormat.time(departureAt, use12Hour: false))
        openedDate = saved != nil ? saved?.date : RecurringRideEditing.dateKey(departureAt)
        initial = saved ?? state.findRide(trip, date: openedDate)
    }
}

/// The sheet's choices, seeded from the ride it opened with
private struct RecurringRideEditor: View {
    let context: RecurringRideContext

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock

    @State private var once: Bool
    @State private var onceDate: String
    @State private var days: [Int]
    @State private var leadMinutes: Int
    @State private var touchedDays = false
    @State private var availability: [Bool?] = []
    @State private var onceHasTrain: Bool?
    @State private var alert: EditorAlert?
    @State private var isSaving = false

    init(context: RecurringRideContext) {
        self.context = context
        let now = Date.now
        let initial = context.initial
        let firstOnceDate = RecurringRideEditing.firstOnceDate(departureTime: context.trip.departureTime, now: now)
        _once = State(initialValue: initial?.date?.isEmpty == false)
        let opened = context.openedDate
        _onceDate = State(
            initialValue: opened.flatMap { initial?.date?.isEmpty == false || $0 >= firstOnceDate ? $0 : nil }
                ?? firstOnceDate)
        _days = State(initialValue: RecurringRideEditing.initialDays(initial, departureAt: context.departureAt))
        _leadMinutes = State(initialValue: initial?.leadMinutes ?? RecurringRideEditing.defaultLeadMinutes)
    }

    var body: some View {
        let now = Date.now
        let state = environment.recurringRides.state
        let trip = context.trip
        let onceDepartureAt = RecurringRideEditing.departure(on: onceDate, at: trip.departureTime) ?? context.departureAt
        // The ride a save replaces follows what's picked, so a trip never gets two rides of a kind on one date
        let editing = context.saved ?? state.rideToSaveOver(trip, date: once ? onceDate : nil)
        // Once, only start times still ahead of the train; a passed one falls back to the earliest still ahead
        let leadOptions =
            once ? RecurringRideEditing.leadsAhead(onceDepartureAt, now: now) : RecurringRideEditing.leadMinutes
        let lead = RecurringRideEditing.pickLead(leadOptions, wanted: leadMinutes)
        let firstOnceDate = RecurringRideEditing.firstOnceDate(departureTime: trip.departureTime, now: now)
        let lastOnceDate = RecurringRideEditing.dateKey(
            IsraelTime.calendar.date(byAdding: .day, value: RecurringRideEditing.maxOnceDaysAhead, to: now) ?? now)

        RecurringRideContent(
            originId: trip.originId, destinationId: trip.destinationId, departureAt: context.departureAt,
            departureTime: trip.departureTime, showsFrequency: context.saved == nil, once: $once, onceDate: $onceDate,
            dateRange: min(onceDate, firstOnceDate)...max(onceDate, lastOnceDate), days: days,
            availability: availability, lead: Binding(get: { lead ?? leadMinutes }, set: { leadMinutes = $0 }),
            leadOptions: lead == nil ? [leadMinutes] : leadOptions, onceHasTrain: once ? onceHasTrain : nil,
            canSave: once ? onceHasTrain != false && lead != nil : !days.isEmpty, isEditing: editing != nil,
            toggleDay: toggleDay, save: { save(onceDepartureAt: onceDepartureAt) },
            remove: { if editing != nil { alert = .removeConfirm } }
        )
        .task(id: [trip.originId, trip.destinationId, trip.viaStationId ?? 0, trip.departureTime] as [AnyHashable]) {
            await loadAvailability(trip)
        }
        .task(id: [once, onceDepartureAt] as [AnyHashable]) {
            onceHasTrain = nil
            guard once else { return }
            onceHasTrain = await dateHasTrain(trip, departureAt: onceDepartureAt)
        }
        .alert(
            alert?.title(uses12HourClock: uses12HourClock, language: language) ?? "",
            isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }), presenting: alert
        ) { alert in
            alertButtons(alert, editing: editing)
        } message: { alert in
            if let message = alert.message(departureTime: trip.departureTime, uses12HourClock: uses12HourClock) {
                Text(message)
            }
        }
    }

    @ViewBuilder private func alertButtons(_ alert: EditorAlert, editing: RecurringRide?) -> some View {
        switch alert {
        case .removeConfirm:
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("common.delete"), role: .destructive) {
                if let editing, !context.isFixture {
                    try? environment.recurringRides.remove(id: editing.id)
                    environment.telemetry.track("recurring_ride_removed")
                }
                dismiss()
            }
        case .notificationsOff:
            // The ride is saved; the sheet closes with the alert
            Button(Localized.string("common.close"), role: .cancel) { dismiss() }
            Button(Localized.string("settings.title")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                dismiss()
            }
        case .dayUnavailable, .limitReached, .tooLate:
            Button(Localized.string("common.ok")) {}
        }
    }

    private func toggleDay(_ day: Int) {
        touchedDays = true
        if availability.indices.contains(day), availability[day] == false {
            // A saved ride's day that lost its train can still be turned off
            days.removeAll { $0 == day }
            alert = .dayUnavailable(day)
            return
        }
        days = days.contains(day) ? days.filter { $0 != day } : (days + [day]).sorted()
    }

    private func loadAvailability(_ trip: RecurringTrip) async {
        let routeAPI = environment.routeAPI
        let key = RecurringRideDaysKey(trip: trip)
        let result = try? await environment.queryClient.fetch(key, options: QueryOptions(staleTime: 60 * 60)) {
            await DayAvailability(routeAPI: routeAPI).availability(
                originId: String(trip.originId), destinationId: String(trip.destinationId),
                departureTime: trip.departureTime, viaStationId: trip.viaStationId, now: .now)
        }
        guard let result, !Task.isCancelled else { return }
        availability = result
        // A new ride starts without the days that have no train, unless the rider already changed the days
        guard context.initial?.days.isEmpty != false, !touchedDays, !result.isEmpty else { return }
        let available = days.filter { result.indices.contains($0) ? result[$0] != false : true }
        if available.count != days.count { days = available }
    }

    private func dateHasTrain(_ trip: RecurringTrip, departureAt: Date) async -> Bool? {
        let routeAPI = environment.routeAPI
        let key = RecurringRideDateKey(trip: trip, departureAt: departureAt)
        return try? await environment.queryClient.fetch(key, options: QueryOptions(staleTime: 60 * 60, retry: .count(1))) {
            try await DayAvailability(routeAPI: routeAPI).hasTrain(
                originId: String(trip.originId), destinationId: String(trip.destinationId), departureAt: departureAt,
                viaStationId: trip.viaStationId)
        }
    }

    private func save(onceDepartureAt: Date) {
        // Set before the task: a second tap during the notification prompt would save the trip again under another id
        guard !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            if isLimitReached(rideToReplace()) {
                alert = .limitReached
                return
            }
            guard !context.isFixture else { return dismiss() }

            let granted =
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]))
                ?? false

            // The rides may have changed during the prompt
            let editing = rideToReplace()
            if isLimitReached(editing) {
                alert = .limitReached
                return
            }

            // The sheet may have stayed open past the start time it shows, so check it against the clock now
            let startLead =
                once
                ? RecurringRideEditing.pickLead(RecurringRideEditing.leadsAhead(onceDepartureAt, now: .now), wanted: leadMinutes)
                : leadMinutes
            guard let startLead else {
                alert = .tooLate
                return
            }

            let trip = context.trip
            let ride = RecurringRide(
                id: editing?.id ?? UUID().uuidString.lowercased(), originId: trip.originId,
                destinationId: trip.destinationId, viaStationId: trip.viaStationId, departureTime: trip.departureTime,
                days: once ? [] : days, date: once ? onceDate : nil, leadMinutes: startLead, mode: .auto,
                // Saving changes doesn't resume a paused ride
                enabled: editing?.enabled ?? true, skipDates: once ? [] : editing?.skipDates ?? [])
            // Saving changes the rides, which syncs the device. Success only once it's on disk.
            do {
                try await environment.recurringRides.saveDurably(ride)
            } catch {
                environment.telemetry.capture(error, tags: ["feature": "recurring_ride"])
                OverlayToast.show(
                    Toast(Localized.string("voucher.genericError"), preset: .error, duration: 3), theme: theme,
                    language: language)
                return
            }
            environment.telemetry.track(
                editing != nil ? "recurring_ride_updated" : "recurring_ride_created",
                ["days": once ? 0 : days.count, "leadMinutes": startLead, "once": once])

            if granted {
                OverlayToast.show(Toast(Localized.string("recurringRides.saved")), theme: theme, language: language)
                dismiss()
            } else {
                alert = .notificationsOff
            }
        }
    }

    private func rideToReplace() -> RecurringRide? {
        environment.recurringRides.state.rideToReplace(saved: context.saved, trip: context.trip, date: once ? onceDate : nil)
    }

    /// A new ride past the limit; a one-time ride whose train left no longer takes a place
    private func isLimitReached(_ editing: RecurringRide?) -> Bool {
        editing == nil
            && environment.recurringRides.rides.filter { !$0.isPastOneTimeRide(at: .now) }.count
                >= RecurringRidesState.maxRides
    }
}

private enum EditorAlert: Identifiable {
    case dayUnavailable(Int)
    case limitReached
    case tooLate
    case notificationsOff
    case removeConfirm

    var id: String { "\(self)" }

    func title(uses12HourClock: Bool, language: AppLanguage) -> String {
        switch self {
        case .dayUnavailable(let day):
            Localized.string("recurringRides.dayUnavailableTitle", RecurringRideFormat.weekdayFullName(day, language: language))
        case .limitReached: Localized.string("recurringRides.limitReached", RecurringRidesState.maxRides)
        case .tooLate: Localized.string("recurringRides.tooLate")
        case .notificationsOff: Localized.string("recurringRides.notificationsOff")
        case .removeConfirm: Localized.string("recurringRides.removeConfirm")
        }
    }

    func message(departureTime: String, uses12HourClock: Bool) -> String? {
        switch self {
        case .dayUnavailable:
            Localized.string(
                "recurringRides.dayUnavailableMessage",
                ClockFormat.clockTime(departureTime, use12Hour: uses12HourClock) ?? departureTime)
        case .notificationsOff: Localized.string("recurringRides.notificationsOffMessage")
        case .limitReached, .tooLate, .removeConfirm: nil
        }
    }
}

struct RecurringRideContent: View {
    let originId: Int
    let destinationId: Int
    let departureAt: Date
    let departureTime: String
    /// A saved ride keeps its kind
    let showsFrequency: Bool
    @Binding var once: Bool
    @Binding var onceDate: String
    let dateRange: ClosedRange<String>
    let days: [Int]
    /// Per weekday: false when it has no train at this time
    let availability: [Bool?]
    @Binding var lead: Int
    let leadOptions: [Int]
    /// Once: whether the date has a train at this time; nil while loading or unreadable
    let onceHasTrain: Bool?
    let canSave: Bool
    let isEditing: Bool
    let toggleDay: (Int) -> Void
    let save: () -> Void
    let remove: () -> Void

    @State private var frequencyHaptic = 0
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Localized.string("recurringRides.title"))
                .font(theme.headingFont(size: 24))
                .foregroundStyle(theme.colors.text)
                .padding(.bottom, Spacing[3])
                .accessibilityAddTraits(.isHeader)

            // The rule follows the stations and departure time, not today's train, so no train number or arrival
            VoucherHero(
                departureTime: departureAt, fromStationId: originId, toStationId: destinationId, height: nil,
                departureLabel: false)
                .padding(.bottom, Spacing[3])

            if showsFrequency {
                Picker(Localized.string("recurringRides.title"), selection: $once) {
                    Text(Localized.string("recurringRides.weekly")).tag(false)
                    Text(Localized.string("recurringRides.once")).tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: once) { frequencyHaptic += 1 }
                .haptic(.impactLight, trigger: frequencyHaptic)
                .padding(.bottom, Spacing[4])
                .accessibilityIdentifier("recurring-ride-frequency")
            }

            if once {
                SettingsGroup { dateRow }
            } else {
                SettingsGroupTitle(text: Localized.string("recurringRides.days"), bottomPadding: Spacing[2])
                dayButtons.padding(.bottom, Spacing[5])
            }

            SettingsGroup {
                SettingsMenuPickerRow(
                    label: Localized.string("recurringRides.remindMe"), selection: $lead,
                    options: leadOptions.map { ($0, RecurringRideFormat.leadTimeLabel($0)) },
                    identifier: "recurring-ride-lead")
            }

            summary
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Spacing[2])
                .padding(.top, -Spacing[2])
                .padding(.bottom, Spacing[4])
                .accessibilityIdentifier("recurring-ride-summary")

            Button(Localized.string(isEditing ? "recurringRides.update" : "recurringRides.save"), action: save)
                .buttonStyle(.themedGlass())
                .disabled(!canSave)
                .accessibilityIdentifier("recurring-ride-save")

            if isEditing {
                Button(action: remove) {
                    Text(Localized.string("recurringRides.remove"))
                        .font(.heebo(16))
                        .foregroundStyle(theme.colors.destroy)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing[3])
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.top, Spacing[2])
                .accessibilityIdentifier("recurring-ride-remove")
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.top, Spacing[5])
        .padding(.horizontal, Spacing[4])
        .padding(.bottom, Spacing[4])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recurring-ride-screen")
    }

    /// `RideDatePicker`: the compact system picker, in the app's language
    private var dateRow: some View {
        let calendar = IsraelTime.calendar
        let bounds = (RecurringRideEditing.date(dateRange.lowerBound) ?? .now)...(RecurringRideEditing.date(dateRange.upperBound) ?? .now)
        return HStack(spacing: 0) {
            Text(Localized.string("recurringRides.date"))
                .font(.heebo(16.5))
                .foregroundStyle(theme.colors.text)
                .padding(.trailing, Spacing[2])
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            DatePicker(
                Localized.string("recurringRides.date"),
                selection: Binding(
                    get: { RecurringRideEditing.date(onceDate) ?? .now },
                    set: { onceDate = RecurringRideEditing.dateKey($0) }),
                in: bounds, displayedComponents: .date
            )
            .datePickerStyle(.compact)
            .labelsHidden()
            .environment(\.calendar, calendar)
            .environment(\.timeZone, IsraelTime.timeZone)
            // Themed accents tint it; the classic look keeps the system blue
            .tint(theme.hasOwnColors ? theme.colors.primary.color : nil)
            .accessibilityIdentifier("recurring-ride-date")
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(minHeight: 52)
    }

    private var dayButtons: some View {
        HStack(spacing: 0) {
            ForEach(RecurringRideFormat.weekdays, id: \.self) { day in
                if day > 0 { Spacer(minLength: 0) }
                dayButton(day)
            }
        }
    }

    private func dayButton(_ day: Int) -> some View {
        let selected = days.contains(day)
        // Still tappable, to explain why
        let unavailable = availability.indices.contains(day) && availability[day] == false
        return Button { toggleDay(day) } label: {
            Text(RecurringRideFormat.weekdayName(day, language: language))
                .font(.heebo(15, weight: .medium))
                .strikethrough(unavailable)
                .foregroundStyle(selected ? Color.white : theme.colors.text.color)
                .frame(width: 42, height: 42)
                .background(selected ? theme.colors.primary : theme.colors.secondaryBackground, in: .circle)
                .opacity(unavailable ? 0.35 : 1)
                .padding(4)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(-4)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityLabel(RecurringRideFormat.weekdayFullName(day, language: language))
        .accessibilityAddTraits(selected ? [.isToggle, .isSelected] : .isToggle)
        .accessibilityIdentifier("recurring-ride-day-\(day)\(selected ? "-selected" : "")")
    }

    @ViewBuilder private var summary: some View {
        if once, onceHasTrain == false {
            summaryTitle(
                Localized.string(
                    "recurringRides.noTrainOnDate",
                    ClockFormat.clockTime(departureTime, use12Hour: uses12HourClock) ?? departureTime))
        } else if once {
            summaryNote(Localized.string("recurringRides.onceNote"))
        } else if !days.isEmpty {
            summaryNote(Localized.string("recurringRides.skipNote"))
        } else {
            summaryTitle(Localized.string("recurringRides.chooseDay"))
        }
    }

    private func summaryTitle(_ text: String) -> some View {
        Text(text)
            .font(.heebo(15, weight: .semibold))
            .foregroundStyle(theme.colors.text)
            .multilineTextAlignment(.center)
    }

    private func summaryNote(_ text: String) -> some View {
        Text(text)
            .font(.heebo(13))
            .foregroundStyle(theme.colors.text)
            .opacity(0.6)
            .multilineTextAlignment(.center)
    }
}

/// The sheet's rules (`recurring-ride-screen.tsx`), on Israel's clock
enum RecurringRideEditing {
    static let leadMinutes = [15, 30, 45, 60]
    static let defaultLeadMinutes = 15
    /// How far ahead a one-time ride can be set: the timetable isn't published much further
    static let maxOnceDaysAhead = 30
    static let workweek = [0, 1, 2, 3, 4]

    /// The "YYYY-MM-DD" a one-time ride keeps
    static func dateKey(_ date: Date) -> String {
        VoucherHelpers.voucherDate(departure: date)
    }

    /// A "YYYY-MM-DD" date's start, in Israel
    static func date(_ key: String) -> Date? {
        IsraelTime.day(fromAPI: key)
    }

    /// The departure at an "HH:mm" time on a "YYYY-MM-DD" date, or today (`departureOn`)
    static func departure(on date: String?, at time: String, now: Date = .now) -> Date? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        let day: Date? = if let date { self.date(date) } else { IsraelTime.calendar.startOfDay(for: now) }
        guard parts.count == 2, let day else { return nil }
        return IsraelTime.calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day)
    }

    /// The start times still ahead of a departure
    static func leadsAhead(_ departureAt: Date, now: Date) -> [Int] {
        leadMinutes.filter { departureAt.addingTimeInterval(-Double($0) * 60) > now }
    }

    /// The wanted start time if it's an option, else the earliest one listed; nil when none is
    static func pickLead(_ options: [Int], wanted: Int) -> Int? {
        options.contains(wanted) ? wanted : options.last
    }

    /// A one-time ride runs from today, while today's train is still far enough ahead
    static func firstOnceDate(departureTime: String, now: Date) -> String {
        let today = dateKey(now)
        if let todayDeparture = departure(on: today, at: departureTime), !leadsAhead(todayDeparture, now: now).isEmpty {
            return today
        }
        return dateKey(IsraelTime.calendar.date(byAdding: .day, value: 1, to: now) ?? now)
    }

    /// A weekend ride is likely a one-day habit; a weekday one, the workweek
    static func initialDays(_ initial: RecurringRide?, departureAt: Date) -> [Int] {
        if let days = initial?.days, !days.isEmpty { return days }
        let weekday = IsraelTime.calendar.component(.weekday, from: departureAt) - 1
        return workweek.contains(weekday) ? workweek : [weekday]
    }
}

private struct RecurringRideDaysKey: QueryKey {
    typealias Value = [Bool?]
    static let queryName = "recurringRideDays"
    var trip: RecurringTrip
}

private struct RecurringRideDateKey: QueryKey {
    typealias Value = Bool
    static let queryName = "recurringRideDate"
    var trip: RecurringTrip
    var departureAt: Date
}

#if DEBUG
/// `-RecurringRideDemo new|weekly|once`: the sheet opened without params (the placeholder planner's link) shows a
/// fixture ride on Tel Aviv Savidor → Jerusalem at 07:45. Nothing it shows is saved or synced.
enum RecurringRideDemo: String {
    case new, weekly, once

    static var current: RecurringRideDemo? {
        UserDefaults.standard.string(forKey: "RecurringRideDemo").flatMap(RecurringRideDemo.init)
    }

    func params(now: Date) -> RecurringRideParams {
        let tomorrow = IsraelTime.calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let departure = RecurringRideEditing.departure(on: RecurringRideEditing.dateKey(tomorrow), at: "07:45") ?? now
        return RecurringRideParams(
            originId: "3700", destinationId: "680",
            departureAt: IsraelTime.legacyMillis(of: departure).map { String(Int64($0)) })
    }

    func ride(now: Date) -> RecurringRide? {
        let tomorrow = IsraelTime.calendar.date(byAdding: .day, value: 1, to: now) ?? now
        switch self {
        case .new: return nil
        case .weekly:
            return RecurringRide(
                id: "fixture", originId: 3700, destinationId: 680, departureTime: "07:45", days: [0, 2, 4],
                leadMinutes: 30, mode: .auto)
        case .once:
            return RecurringRide(
                id: "fixture", originId: 3700, destinationId: 680, departureTime: "07:45", days: [],
                date: RecurringRideEditing.dateKey(tomorrow), leadMinutes: 15, mode: .auto)
        }
    }
}

#Preview("Recurring ride") {
    @Previewable @State var once = false
    @Previewable @State var date = "2026-12-14"
    @Previewable @State var lead = 15
    RecurringRideContent(
        originId: 3700, destinationId: 680, departureAt: .now, departureTime: "07:45", showsFrequency: true,
        once: $once, onceDate: $date, dateRange: "2026-12-12"..."2027-01-11", days: [0, 1, 2, 3, 4],
        availability: [true, true, true, true, true, false, false], lead: $lead, leadOptions: [15, 30, 45, 60],
        onceHasTrain: nil, canSave: true, isEditing: true, toggleDay: { _ in }, save: {}, remove: {}
    )
    .appLanguage(.hebrew)
}
#endif
