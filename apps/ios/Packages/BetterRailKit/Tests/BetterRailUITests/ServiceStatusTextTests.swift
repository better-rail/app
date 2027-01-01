import BetterRailKit
import Foundation
import SwiftUI
import Testing

@testable import BetterRailUI

/// `service-status-text.ts` and `service-status-theme.ts`, against the compiled String Catalog
struct ServiceStatusTextTests {
    @Test func haShalomsMallEntranceNamesAzrieli() {
        let entrance = StationEntrance(
            id: 639, name: "כניסת קניון", location: .init(lat: 32.073829, lon: 34.791027),
            hours: [StationHours(kind: .entrance, days: [1, 2, 3, 4, 5], opens: "05:00", closes: "01:00")])
        let bridge = entrance.forDisplay(at: "4600", language: .hebrew)
        #expect(bridge.name == "כניסה דרך עזריאלי")
        #expect(bridge.id == entrance.id && bridge.hours == entrance.hours)
        #expect(entrance.forDisplay(at: "4600", language: .english).name == "Entrance via Azrieli")
        #expect(entrance.forDisplay(at: "3700", language: .hebrew) == entrance)
        let north = StationEntrance(id: 638, name: "North", hours: [])
        #expect(north.forDisplay(at: "4600", language: .hebrew) == north)
    }

    @Test func haMifratsMallEntranceSaysItsFloor() {
        let entrance = StationEntrance(id: 769, name: "כניסת קניון לב המפרץ", hours: [])
        #expect(entrance.forDisplay(at: "1220", language: .hebrew).name == "קניון לב המפרץ, קומה\u{A0}2")
        #expect(entrance.forDisplay(at: "1220", language: .english).name == "Lev HaMifratz Mall, floor\u{A0}2")
        #expect(entrance.forDisplay(at: "4600", language: .hebrew) == entrance)
    }

    private func text(_ language: AppLanguage = .english) throws -> ServiceStatusText {
        ServiceStatusText(language: language, stations: try Stations.current.get())
    }

    private func decode<T: Decodable>(_ json: String, as type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private func line(_ json: String) throws -> LineStatus { try decode(json) }

    private func disruption(_ fields: String) throws -> Disruption {
        try decode(#"{"id": "d", "trains": [], \#(fields)}"#)
    }

    private func train(_ fields: String) throws -> AffectedTrain {
        try decode(
            #"""
            {"trainNumber": 221, "originStationId": "1600", "destinationStationId": "5900",
             "departureTime": "2026-09-10T08:30:00", "arrivalTime": "2026-09-10T10:40:00", \#(fields)}
            """#)
    }

    @Test func aPartlyCancelledTrainSaysWhereItDoesNotRunAndWhatRunsThere() throws {
        let partly = try disruption(
            #"""
            "kind": "skippedStops", "level": "minorDelays", "partlyCancelled": true,
            "section": {"fromStationId": "2200", "toStationId": "2200", "stationIds": ["2200"]}
            """#)
        let fields = #""status": "curtailed", "delayMinutes": 0, "actualDestinationStationId": "2100""#
        let replaced = try train(
            #"""
            \#(fields), "notRunning": {"fromStationId": "2100", "toStationId": "2300"},
            "replacement": {"trainNumber": 8121, "originStationId": "2300", "destinationStationId": "400",
                            "departureTime": "2026-09-10T15:36:00"}
            """#)
        let english = try text()
        #expect(english.disruptionTitle(partly) == "Route change")
        #expect(english.disruptionSummary(partly) == nil)
        let (center, carmel) = (english.stationName("2100"), english.stationName("2300"))
        #expect(
            english.trainDetails(replaced, of: partly) == [
                "Departs \(english.stationName("1600")) 08:30", "Not running from \(center) to \(carmel)",
                "Replacement train 8121 leaves \(carmel) at 15:36",
            ])
        // One that starts late goes by where and when it really sets out, and says how late it runs
        let late = try train(
            #"""
            "status": "skippingStops", "delayMinutes": 17, "actualOriginStationId": "2300",
            "actualDepartureTime": "2026-09-10T09:05:00", "notRunning": {"fromStationId": "1600", "toStationId": "2300"}
            """#)
        #expect(
            english.trainDetails(late, of: partly) == [
                "Departs \(carmel) 09:05 · 17 min late", "Not running from \(english.stationName("1600")) to \(carmel)",
            ])
        // Without a single stretch to name, what became of it; any other disruption's train has only that
        #expect(english.trainDetails(try train(fields), of: partly).last == "Terminates at \(center)")
        let skipped = try disruption(#""kind": "skippedStops", "level": "minorDelays", "section": null"#)
        #expect(english.trainDetails(replaced, of: skipped) == ["Terminates at \(center)"])
        #expect(english.trainDetails(late, of: skipped).last == "17 min late")

        #expect(english.stopNote(LineStop(stationId: "2200", level: .minorDelays, missedBy: [121])) == "Not stopping here: 121")
        #expect(english.stopNote(LineStop(stationId: "2200", level: .minorDelays)) == "Minor delays")
        #expect(english.stopNote(LineStop(stationId: "2200")) == nil)
    }

    @Test func anAnnouncedChangeSaysWhenInAsFewWordsAsItTakes() throws {
        func dates(
            _ status: String, _ from: String?, _ to: String?, given: [String] = [], in language: AppLanguage = .english
        ) throws -> String? {
            let givenTimes = given.map { #", "\#($0)TimeGiven": true"# }.joined()
            let update: ServiceUpdate = try decode(
                #"""
                {"id": "u", "status": "\#(status)", "prominent": false, "details": [], "lineIds": ["1", "999"], "closures": [], "closedStationIds": [],
                 "title": {"he": "א", "en": "A", "ru": "", "ar": ""}, "summary": {"he": "א", "en": "A", "ru": "", "ar": ""},
                 "validity": {"from": \#(from.map { "\"\($0)\"" } ?? "null"), "to": \#(to.map { "\"\($0)\"" } ?? "null")\#(givenTimes)}}
                """#)
            let text = try text(language)
            #expect(text.updateLines(update).map(\.id) == ["1"])
            return text.updateDates(update)
        }
        // One day of service, which ends in the small hours of the next
        #expect(try dates("upcoming", "2027-01-08T00:00:00", "2027-01-09T04:00:00") == "Fri, 8 Jan")
        #expect(try dates("upcoming", "2027-01-08T00:00:00", "2027-01-08T23:59:00") == "Fri, 8 Jan")
        #expect(try dates("upcoming", "2027-01-08T05:00:00", "2027-01-09T04:00:00") == "Fri, 8 Jan")
        // The end of Shabbat, which the feed has begin at 16:00
        #expect(try dates("upcoming", "2027-01-02T16:00:00", "2027-01-03T04:00:00") == "Sat evening, 2 Jan")
        #expect(try dates("upcoming", "2027-01-02T16:00:00", "2027-01-03T04:00:00", in: .hebrew) == "מוצאי שבת, 2 ינו׳")
        #expect(try dates("upcoming", "2027-01-08T18:00:00", "2027-01-09T04:00:00", in: .hebrew) == "יום ו׳ בערב, 8 ינו׳")
        #expect(try dates("current", nil, "2027-01-09T18:00:00", in: .hebrew) == "עד \u{2068}מוצאי שבת, 9 ינו׳\u{2069}")
        #expect(try dates("upcoming", "2027-01-02T16:00:00", "2027-01-03T04:00:00", in: .russian) == "суб вечером, 2 янв.")
        // Some of a day
        #expect(try dates("upcoming", "2027-01-08T00:00:00", "2027-01-08T12:00:00") == "Fri, 8 Jan, morning–midday")
        #expect(try dates("upcoming", "2027-01-07T14:00:00", "2027-01-08T04:00:00", in: .hebrew) == "יום ה׳, 7 ינו׳, אחה״צ–לילה")
        #expect(try dates("upcoming", "2027-01-07T08:00:00", "2027-01-07T11:00:00") == "Thu morning, 7 Jan")
        #expect(try dates("upcoming", "2027-01-07T20:00:00", "2027-01-07T23:15:00") == "Thu evening, 7 Jan")
        #expect(try dates("upcoming", "2027-01-07T22:00:00", "2027-01-08T04:00:00") == "Thu night, 7 Jan")
        // The small hours are the night of the day before
        #expect(try dates("upcoming", "2027-01-08T01:00:00", "2027-01-08T03:00:00") == "Thu night, 7 Jan")
        #expect(try dates("upcoming", "2027-01-08T00:00:00", "2027-01-08T04:00:00") == "Thu night, 7 Jan")
        #expect(try dates("upcoming", "2027-01-08T00:00:00", "2027-01-09T18:00:00") == "Fri, 8 Jan – Sat evening, 9 Jan")
        #expect(try dates("upcoming", "2027-01-07T22:00:00", "2027-01-10T04:00:00") == "Thu night, 7 Jan – Sat, 9 Jan")
        #expect(try dates("upcoming", "2027-01-10T00:00:00", nil) == "From Sun, 10 Jan")
        #expect(try dates("upcoming", "2027-01-09T16:00:00", nil) == "From Sat evening, 9 Jan")
        // In force: only its end matters, or since when it has been when it has none
        #expect(try dates("current", "2027-01-08T00:00:00", "2027-01-09T04:00:00") == "Until Fri, 8 Jan")
        #expect(try dates("current", "2027-01-02T16:00:00", "2027-01-03T04:00:00") == "Until Sat night, 2 Jan")
        #expect(try dates("current", "2027-01-02T16:00:00", "2027-01-03T04:00:00", in: .hebrew) == "עד \u{2068}מוצאי שבת, 2 ינו׳\u{2069}")
        #expect(try dates("current", "2026-12-30T07:08:07", "2026-12-30T13:00:00") == "Until Wed midday, 30 Dec")
        #expect(try dates("current", "2026-12-26T18:00:00", nil) == "Since Sat, 26 Dec")
        #expect(try dates("current", "2026-12-22T00:00:00", nil, in: .hebrew) == "החל מ\u{2068}יום ג׳, 22 דצמ׳\u{2069}")
        // The hours Israel Railways gave, as it gave them
        #expect(try dates("upcoming", "2027-01-07T20:00:00", "2027-01-07T23:30:00", given: ["from", "to"]) == "Thu, 7 Jan \u{2066}20:00–23:30\u{2069}")
        #expect(try dates("upcoming", "2027-01-07T22:00:00", "2027-01-10T04:00:00", given: ["from", "to"]) == "Thu, 7 Jan 22:00 – Sun, 10 Jan 04:00")
        #expect(try dates("upcoming", "2027-01-07T22:00:00", "2027-01-10T04:00:00", given: ["from"]) == "Thu, 7 Jan 22:00 – Sat, 9 Jan")
        #expect(try dates("upcoming", "2027-01-07T22:00:00", "2027-01-08T04:00:00", given: ["from"]) == "Thu, 7 Jan from 22:00")
        #expect(try dates("upcoming", "2027-01-08T01:00:00", "2027-01-08T04:00:00", given: ["from"]) == "Fri, 8 Jan from 01:00")
        #expect(try dates("upcoming", "2027-01-08T00:00:00", "2027-01-08T12:00:00", given: ["to"]) == "Fri, 8 Jan until 12:00")
        #expect(try dates("upcoming", "2027-01-02T16:00:00", "2027-01-02T23:00:00", given: ["to"], in: .hebrew)
            == "\u{2068}מוצאי שבת, 2 ינו׳\u{2069} עד \u{2068}23:00\u{2069}")
        #expect(try dates("upcoming", "2027-01-10T14:00:00", nil, given: ["from"]) == "From Sun, 10 Jan 14:00")
        #expect(try dates("current", "2026-12-30T07:08:07", "2026-12-30T14:30:00", given: ["to"]) == "Until Wed, 30 Dec 14:30")
        #expect(try dates("current", "2026-12-30T07:00:00", "2026-12-31T04:00:00", given: ["from"]) == "Until Wed night, 30 Dec")
        #expect(try dates("current", "2026-12-30T07:00:00", nil, given: ["from"]) == "Since Wed, 30 Dec 07:00")
        // A fault past midnight that ends before the first trains
        #expect(try dates("current", "2027-01-08T01:00:00", "2027-01-08T03:00:00") == "Until Thu night, 7 Jan")
        #expect(try dates("current", "soon", nil) == nil)
        // Nobody said since when
        #expect(try dates("current", nil, nil) == nil)
        #expect(try dates("current", nil, "2027-01-09T04:00:00") == "Until Fri, 8 Jan")
        #expect(try dates("current", nil, "2027-01-09T18:00:00") == "Until Sat evening, 9 Jan")
    }

    @Test func aRowOfTheTrainListSaysWhatBecameOfTheTrainInFewWords() throws {
        typealias Entry = LineTrains.Entry
        typealias Note = ServiceStatusText.TrainNote
        let english = try text()
        let hebrew = try text(.hebrew)
        let (nahariya, center, carmel) = (english.stationName("1600"), english.stationName("2100"), english.stationName("2300"))

        let delayed = Entry(train: try train(#""status": "delayed", "delayMinutes": 9"#), kind: .delayed)
        #expect(english.trainHeading(delayed) == "To \(english.stationName("5900"))")
        #expect(hebrew.trainHeading(delayed) == "ל\u{2068}\(hebrew.stationName("5900"))\u{2069}")
        // The catalog isolates what it is given in a right-to-left sentence
        #expect(english.trainLateness(delayed) == "9 min late")
        #expect(hebrew.trainLateness(delayed) == "איחור \u{2068}9\u{2069} דק׳")
        // How late it is says it all
        #expect(english.trainNote(delayed) == Note())
        #expect(english.trainSummary(delayed) == "9 min late")

        let cancelled = Entry(train: try train(#""status": "cancelled", "delayMinutes": 0"#), kind: .cancelled)
        #expect(english.trainNote(cancelled) == Note())
        #expect(english.trainLateness(cancelled) == nil)
        // Where it was due to set out, which the line's stations beside it don't tell
        let scheduled = "08:30 from \(nahariya)"
        #expect(english.trainScheduled(cancelled) == scheduled)
        #expect(english.trainScheduled(delayed) == nil)
        #expect(
            english.trainDescription(cancelled) == "Train 221, To \(english.stationName("5900")), \(scheduled), Cancelled")

        // Where a train starts instead is the news, when it leaves and where it doesn't run are for who asks
        let lateStart = Entry(
            train: try train(
                #"""
                "status": "skippingStops", "delayMinutes": 8, "actualOriginStationId": "2300",
                "actualDepartureTime": "2026-09-10T09:05:00", "notRunning": {"fromStationId": "1600", "toStationId": "2300"}
                """#), kind: .partlyCancelled)
        #expect(
            english.trainNote(lateStart)
                == Note(
                    news: ["Starts at \(carmel)", "8 min late"],
                    details: ["Departs \(carmel) 09:05", "Not running from \(nahariya) to \(carmel)"]))
        #expect(hebrew.trainNote(lateStart).news.first == "מתחילה ב\u{2068}\(hebrew.stationName("2300"))\u{2069}")
        #expect(english.trainLateness(lateStart) == "8 min late")
        #expect(english.trainDescription(lateStart).hasSuffix(", Starts at \(carmel) · 8 min late"))

        let endsEarly = Entry(
            train: try train(
                #"""
                "status": "curtailed", "delayMinutes": 3, "actualDestinationStationId": "2100",
                "notRunning": {"fromStationId": "2100", "toStationId": "5900"},
                "replacement": {"trainNumber": 8121, "originStationId": "2300", "destinationStationId": "400",
                                "departureTime": "2026-09-10T15:36:00"}
                """#), kind: .partlyCancelled)
        #expect(
            english.trainNote(endsEarly)
                == Note(
                    news: ["Terminates at \(center)"],
                    details: [
                        "Not running from \(center) to \(english.stationName("5900"))",
                        "Replacement train 8121 leaves \(carmel) at 15:36",
                    ]))
        // A few minutes aren't worth a line on a train whose news is its route
        #expect(english.trainLateness(endsEarly) == nil)

        let both = Entry(
            train: try train(
                #"""
                "status": "skippingStops", "delayMinutes": 0, "actualOriginStationId": "2300",
                "actualDestinationStationId": "2100"
                """#), kind: .partlyCancelled)
        // Either end of its route is news of its own
        #expect(english.trainSummary(both) == "Starts at \(carmel) · Terminates at \(center)")

        let added = Entry(train: try train(#""status": "added", "delayMinutes": 0"#), kind: .added)
        #expect(english.trainSummary(added) == "Extra train")
        #expect(english.trainRowStatus(cancelled) == "Cancelled")
        #expect(english.trainRowStatus(lateStart) == "Route change")
        #expect(english.trainRowStatus(delayed) == "9 min late")
        #expect(english.trainRowStatus(added) == "Extra train")

        #expect(LineTrains.Kind.allCases.map(english.trainKindLabel) == ["Route change", "Cancelled", "Delayed", "Extra"])
        #expect(english.trainKindTitle(.delayed) == english.disruptionTitle(try disruption(#""kind": "delays", "level": "minorDelays""#)))
        // With one kind of trains, the list's heading says which
        let several = LineTrains(entries: [delayed, cancelled])
        #expect(english.trainListTitle(several) == "Affected trains")
        #expect(english.trainListTitle(LineTrains(entries: [cancelled])) == english.trainKindTitle(.cancelled))
        var late = delayed
        late.train.trainNumber = 223
        #expect(english.trainListTitle(LineTrains(entries: [delayed, late])) == english.trainKindTitle(.delayed))
    }

    @Test func aLongRowOfSkippedStationsGoesByItsTwoEnds() throws {
        let english = try text()
        let line = try #require(RailLines.line("6"))
        let (herzliya, kfarSava) = (english.stationName("3500"), english.stationName("8700"))
        let row = #"["3500", "2940", "2960", "9200", "8700"]"#
        let skipping = try train(#""status": "skippingStops", "delayMinutes": 0, "skippedStationIds": \#(row)"#)
        let entry = LineTrains.Entry(train: skipping, kind: .partlyCancelled)
        // How many they are is the news, and where they are is for who asks
        #expect(
            english.trainNote(entry, on: line)
                == ServiceStatusText.TrainNote(news: ["Skips 5 stations"], details: ["Skips \(herzliya) to \(kfarSava)"]))
        // Without the line there is no telling they are in a row
        #expect(english.trainNote(entry).news.first?.hasPrefix("Skips \(herzliya), ") == true)
        #expect(english.trainNote(entry).details.isEmpty)
        let section = #"{"fromStationId": "3500", "toStationId": "8700", "stationIds": \#(row)}"#
        let skipped = try disruption(#""kind": "skippedStops", "level": "minorDelays", "section": \#(section)"#)
        #expect(
            english.disruptionSummary(skipped, on: line) == "Trains are not calling at 5 stations, \(herzliya) to \(kfarSava)")
        // Two stations, or ones apart on the line, are named
        #expect(line.run(of: ["3500", "2940"]) == nil)
        #expect(line.run(of: ["3500", "2960", "8700"]) == nil)
        #expect(line.run(of: ["8700", "9200", "2960"]).map { [$0.from, $0.to] } == ["8700", "2960"])
    }

    @Test func aTrainThatStartsLateTellsOfTheStationsItSkipsOnTheWay() throws {
        let english = try text()
        let line = try #require(RailLines.line("2"))
        let name = english.stationName
        let entry = { (fields: String) in
            LineTrains.Entry(
                train: try self.decode(
                    #"""
                    {"trainNumber": 236, "originStationId": "5900", "destinationStationId": "2800", "delayMinutes": 7,
                     "departureTime": "2026-12-28T08:31:00", "arrivalTime": "2026-12-28T10:20:00", \#(fields)}
                    """#), kind: .partlyCancelled)
        }
        let starts = #""status": "skippingStops", "actualOriginStationId": "5800""#
        // Ashkelon, before where it starts, goes without saying; a long row goes by its two ends
        let many = try entry(
            #"""
            \#(starts), "skippedStationIds": ["5900", "5150", "4800", "3500", "3400", "3310", "3300", "3100", "2820"]
            """#)
        #expect(
            english.trainNote(many, on: line)
                == ServiceStatusText.TrainNote(
                    news: ["Starts at Ashdod", "Skips 8 stations"],
                    details: [
                        "Departs \(name("5800")) 08:31",
                        "Skips \(name("5150")), \(name("4800")), \(name("3500")) to \(name("2820"))",
                        "7 min late",
                    ]))
        let one = try entry(#"\#(starts), "skippedStationIds": ["5900", "3500"]"#)
        #expect(english.trainNote(one, on: line).news == ["Starts at Ashdod", "Skips \(name("3500"))"])
        let early = try entry(
            #""status": "curtailed", "actualDestinationStationId": "3500", "skippedStationIds": ["4800", "3400", "3310", "3300", "3100", "2820", "2800"]"#)
        #expect(
            english.trainNote(early, on: line).news == ["Terminates at \(name("3500"))", "Skips \(name("4800"))"])
    }

    @Test func aLineGoesByItsNameAndAnUnknownOneByWhatTheServerSent() throws {
        let known = try line(
            #"{"lineId": "1", "level": "goodService", "disruptions": [], "trains": {"active": 1, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0}}"#
        )
        #expect(try text().lineName(known) == "Nahariya – Modi'in")
        #expect(try text(.hebrew).lineName(known) == "נהריה – מודיעין")

        let unknown = try line(
            #"""
            {"lineId": "99", "level": "minorDelays", "disruptions": [],
             "trains": {"active": 1, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0},
             "line": {"badge": "99", "color": "#123456", "name": {"he": "קו חדש", "en": "A new line"}, "stationIds": []}}
            """#)
        #expect(try text(.hebrew).lineName(unknown) == "קו חדש")
        #expect(try text(.russian).lineName(unknown) == "A new line")
        #expect(unknown.line?.fill == ThemeColor(argb: 0xFF12_3456))
    }

    @Test func theOtherLinesAreGoodOnlyWhenEveryRunningOneIs() throws {
        func summary(_ levels: String...) throws -> String {
            try text().otherLinesSummary(
                levels.map { level in
                    try line(
                        #"{"lineId": "1", "level": "\#(level)", "disruptions": [], "trains": {"active": 1, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0}}"#
                    )
                })
        }
        #expect(try summary("goodService", "goodService") == "Good service on the other lines")
        #expect(try summary("goodService", "noService") == "Good service on the other running lines")
        #expect(try summary("noService", "noService") == text().levelLabel(.noService))
        #expect(try summary("goodService", "unknown") == text().levelLabel(.unknown))
        #expect(try summary("unknown", "minorDelays") == "Disruption on 1 line")
    }

    @Test func whatIsWrongOnTheLineWorstFirstOrItsLevelAlone() throws {
        let status = try line(
            #"""
            {"lineId": "2", "level": "partSuspended",
             "trains": {"active": 4, "delayed": 1, "cancelled": 0, "maxDelayMinutes": 7},
             "disruptions": [
               {"id": "a", "kind": "suspension", "level": "partSuspended", "trains": [],
                "section": {"fromStationId": "5800", "toStationId": "5900", "stationIds": ["5800", "5900"]}},
               {"id": "b", "kind": "delays", "level": "minorDelays", "section": null, "trains": []},
               {"id": "c", "kind": "delays", "level": "minorDelays", "section": null, "trains": []},
               {"id": "d", "kind": "extraTrains", "level": "goodService", "section": null, "trains": []}]}
            """#)
        #expect(try text().lineLevels(status) == "Part suspended, Minor delays")
        var quiet = status
        quiet.disruptions = []
        quiet.level = .goodService
        #expect(try text().lineLevels(quiet) == "Good service")
        #expect(try text().levelDescription(.suspended) == "Service halted on this line")
        #expect(try text().levelDescription(.goodService) == "No disruptions reported")
        #expect(try text(.hebrew).levelLabel(.unknown) == Localized.string("serviceStatus.levels.unknown", bundle: Localized.bundle(for: .hebrew)))
    }

    @Test func cancelledTrainsGoByNameAndNotAsDelays() throws {
        func levels(_ level: String, _ disruptions: (kind: String, level: String)...) throws -> String {
            let list = disruptions.enumerated().map {
                #"{"id": "\#($0)", "kind": "\#($1.kind)", "level": "\#($1.level)", "section": null, "trains": []}"#
            }
            return try text().lineLevels(
                line(
                    #"""
                    {"lineId": "2", "level": "\#(level)", "disruptions": [\#(list.joined(separator: ", "))],
                     "trains": {"active": 4, "delayed": 0, "cancelled": 1, "maxDelayMinutes": 0}}
                    """#))
        }
        #expect(try levels("severeDelays", ("cancellations", "severeDelays")) == "Cancelled trains")
        #expect(try levels("partSuspended", ("cancellations", "partSuspended")) == "Cancelled trains")
        #expect(
            try levels("severeDelays", ("delays", "severeDelays"), ("cancellations", "severeDelays")) == "Cancelled trains")
        #expect(
            try levels("partSuspended", ("curtailment", "partSuspended"), ("cancellations", "severeDelays"))
                == "Part suspended, Cancelled trains")
        #expect(try levels("severeDelays", ("delays", "severeDelays")) == "Severe delays")
    }

    @Test func theNetworksHeadlineIsOnlyGoodWhileTrainsRun() throws {
        func headline(_ levels: String...) throws -> String {
            let lines = levels.enumerated().map {
                #"{"lineId": "\#($0 + 1)", "level": "\#($1)", "disruptions": [], "trains": {"active": 0, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0}}"#
            }
            return try text().networkHeadline(
                decode(#"{"schemaVersion": 1, "generatedAt": "", "lines": [\#(lines.joined(separator: ", "))]}"#))
        }
        #expect(try headline("noService", "noService") == "No service on any line")
        #expect(try headline("noService", "goodService") == "Good service on all lines")
        #expect(try headline("goodService", "unknown") == text().levelLabel(.unknown))
        #expect(
            try headline("goodService", "minorDelays")
                == Localized.string("serviceStatus.disruptedLine", bundle: Localized.bundle(for: .english)))
    }

    @Test func aDisruptionsTitleAndTheStretchItNames() throws {
        let section = #""section": {"fromStationId": "5800", "toStationId": "5900", "stationIds": ["5800", "5900"]}"#
        let suspension = try disruption(#""kind": "suspension", "level": "partSuspended", \#(section)"#)
        let english = try text()
        let (ashdod, ashkelon) = (english.stationName("5800"), english.stationName("5900"))
        #expect(english.disruptionTitle(suspension) == "No service")
        #expect(english.disruptionSummary(suspension) == "No service between \(ashdod) and \(ashkelon)")
        let stretch = try #require(suspension.section)
        #expect(english.disruptionStretch(stretch) == "Between \(ashdod) and \(ashkelon)")
        let hebrew = try text(.hebrew)
        #expect(
            hebrew.disruptionStretch(stretch)
                == "בין \u{2068}\(hebrew.stationName("5800"))\u{2069} ל\u{2068}\(hebrew.stationName("5900"))\u{2069}"
                || hebrew.disruptionStretch(stretch) == "בין \(hebrew.stationName("5800")) ל\(hebrew.stationName("5900"))"
        )
        let singleStop = try #require(
            try disruption(
                #""kind": "suspension", "level": "partSuspended", "section": {"fromStationId": "5800", "toStationId": "5800", "stationIds": ["5800"]}"#
            ).section)
        #expect(english.disruptionStretch(singleStop) == ashdod)

        let skipped = try disruption(#""kind": "skippedStops", "level": "minorDelays", \#(section)"#)
        #expect(english.disruptionSummary(skipped) == "Trains are not calling at \(ashdod), \(ashkelon)")
        let delays = try disruption(#""kind": "delays", "level": "minorDelays", \#(section)"#)
        #expect(english.disruptionSummary(delays) == "Affected: \(ashdod) – \(ashkelon)")
        #expect(english.disruptionSummary(try disruption(#""kind": "delays", "level": "minorDelays", "section": null"#)) == nil)

        // A kind this build doesn't know goes by its level
        let newer = try disruption(#""kind": "strike", "level": "suspended", "section": null"#)
        #expect(english.disruptionTitle(newer) == "Suspended")
        // A station this build doesn't know goes by its id
        #expect(english.stationName("1234") == "1234")
    }

    @Test func whyUntilWhenAndTheWayAround() throws {
        let works = try disruption(
            #"""
            "kind": "suspension", "level": "suspended", "section": null, "source": "announcement",
            "reason": {"he": "עבודות תשתית", "en": "Infrastructure works", "ru": "", "ar": ""},
            "validity": {"from": "2026-08-20T22:00:00", "to": "2026-08-23T04:00:00"},
            "alternatives": [
              {"mode": "shuttle", "free": true, "description": {"he": "אוטובוסים", "en": "", "ru": "", "ar": ""}},
              {"mode": "hovercraft", "free": false, "description": {"he": "", "en": "By sea", "ru": "", "ar": ""}}]
            """#)
        #expect(try text().disruptionReason(works) == "Infrastructure works")
        // English before Hebrew when the rider's language has none
        #expect(try text(.russian).disruptionReason(works) == "Infrastructure works")
        #expect(try text().disruptionUntil(works) == "Until Sat, 22 Aug")

        let alternatives = try #require(works.alternatives)
        #expect(try text().alternativeLabel(alternatives[0]) == "Shuttle buses · free of charge")
        #expect(try text().alternativeDescription(alternatives[0]) == "אוטובוסים")
        #expect(try text().alternativeLabel(alternatives[1]) == "Other")

        let openEnded = try disruption(
            #""kind": "suspension", "level": "suspended", "section": null, "validity": {"from": "2026-08-20T22:00:00", "to": null}"#)
        #expect(try text().disruptionUntil(openEnded) == nil)
        #expect(try text().disruptionReason(openEnded) == nil)
    }

    @Test func theOneLineConsequenceForATrain() throws {
        let english = try text()
        #expect(english.trainConsequence(try train(#""status": "delayed", "delayMinutes": 7"#)) == "7 min late")
        #expect(english.trainConsequence(try train(#""status": "cancelled", "delayMinutes": 0"#)) == "Cancelled")
        let curtailed = try train(#""status": "curtailed", "delayMinutes": 0, "actualDestinationStationId": "3700""#)
        #expect(english.trainConsequence(curtailed) == "Terminates at \(english.stationName("3700"))")
        let skipping = try train(#""status": "skippingStops", "delayMinutes": 0, "skippedStationIds": ["3500", "3600"]"#)
        #expect(
            english.trainConsequence(skipping)
                == "Skips \(english.stationName("3500")), \(english.stationName("3600"))")
        #expect(english.trainConsequence(try train(#""status": "added", "delayMinutes": 0"#)) == "Departs 08:30")
        // A status this build doesn't know reads as its delay
        #expect(english.trainConsequence(try train(#""status": "rerouted", "delayMinutes": 12"#)) == "12 min late")

        #expect(ServiceStatusText.clockTime("2026-09-10T08:30:00") == "08:30")
        // A time that isn't a wall-clock one still shows its hour and minute
        #expect(ServiceStatusText.clockTime("2026-09-10T09:15") == "09:15")
    }

    @Test func theStationsHoursInWords() throws {
        let english = try text()
        let weekdays = StationHours(kind: .entrance, days: [1, 2, 3, 4, 5], opens: "04:45", closes: "00:15")
        #expect(english.dayRangeLabel(weekdays) == "Sun–Thu")
        #expect(english.hoursLabel(weekdays) == "\u{2066}04:45–00:15\u{2069}")
        let allDay = StationHours(kind: .entrance, days: [6], allDay: true, note: "Holiday eves")
        #expect(english.hoursLabel(allDay) == "24 hours · Holiday eves")
        #expect(english.hoursLabel(StationHours(kind: .ticketOffice, days: [7], closed: true)) == "Closed")
        #expect(english.hoursKindLabel(.ticketOffice) == "Ticket office")
        #expect(english.hoursKindLabel(.other) == nil)
        #expect(try text(.hebrew).dayName(7) == "שבת")

        let noon = WallClock(day: 2, minutes: 12 * 60)
        #expect(english.openStateDetail(.open(until: "22:30"), today: 2) == "until 22:30")
        #expect(english.openStateDetail(.open(until: nil), today: 2) == nil)
        #expect(english.openStateDetail(.closed(opensAt: OpenState.Opening(day: 2, time: "05:00")), today: 2) == "opens 05:00")
        #expect(english.openStateDetail(.closed(opensAt: OpenState.Opening(day: 1, time: "05:00")), today: 2) == "opens Sun 05:00")
        #expect(english.openStateDetail(.closed(opensAt: nil), today: 2) == nil)

        #expect(english.openBadgeText(.open(until: "22:30"), at: noon) == "Open until 22:30")
        #expect(english.openBadgeText(.open(until: nil), at: noon) == "Open now")
        #expect(english.openBadgeText(.open(until: "12:20"), at: noon) == "Closing soon")
        #expect(
            english.openBadgeText(.closed(opensAt: OpenState.Opening(day: 3, time: "05:00")), at: noon)
                == "Closed · opens Tue 05:00")
        #expect(english.openBadgeText(.closed(opensAt: nil), at: noon) == "Closed")
        #expect(english.openBadgeText(.unknown, at: noon) == nil)
    }

    @Test func everyLevelKindAndDayTypeHasItsWordsInEveryLanguage() throws {
        for language in AppLanguage.allCases {
            let text = try text(language)
            for level in ServiceStatusLevel.allCases {
                #expect(!text.levelLabel(level).hasPrefix("serviceStatus."))
                #expect(!text.levelDescription(level).hasPrefix("serviceStatus."))
            }
            for kind in StationStatusKind.allCases { #expect(!text.kindLabel(kind).hasPrefix("serviceStatus.")) }
            for dayType in DayType.allCases { #expect(!text.dayTypeLabel(dayType).hasPrefix("serviceStatus.")) }
        }
        #expect(try text().kindLabel(.planned) == "Planned works")
        #expect(try text().dayTypeLabel(.weekend) == "Fri–Sat")
    }

    @Test func theStatusColoursAndTheirInks() {
        #expect(ServiceStatusLevel.goodService.fill == DynamicColor(light: .argb(0xFF2E_9E4F), dark: .argb(0xFF4C_D964)))
        // Text in a level's colour is darkened on light backgrounds only
        #expect(ServiceStatusLevel.minorDelays.ink == DynamicColor(light: .argb(0xFF9C_6300), dark: .argb(0xFFFF_B020)))
        #expect(ServiceStatusLevel.suspended.ink == ServiceStatusLevel.suspended.fill)
        #expect(ServiceStatusLevel.unknown.fill == ServiceStatusLevel.noService.fill)

        #expect(StationStatusKind.delays.fill == ServiceStatusLevel.minorDelays.fill)
        #expect(StationStatusKind.cancellations.ink == ServiceStatusLevel.severeDelays.ink)
        #expect(StationStatusKind.planned.fill == DynamicColor(light: .argb(0xFF3F_51B5), dark: .argb(0xFF8C_9EFF)))
        #expect(StationStatusKind.planned.ink == StationStatusKind.planned.fill)
        #expect(StationStatusKind.closed.fill == ServiceStatusLevel.noService.fill)
        // A card still waiting on its headline is grey
        #expect(StationStatusKind?.none.fill == StationStatusKind.unknown.fill)
    }

    @Test func aLinesColourAndTheTextThatReadsOnIt() throws {
        #expect(ThemeColor(hex: "#E11B22") == ThemeColor(argb: 0xFFE1_1B22))
        #expect(ThemeColor(hex: "#E11B2280") == ThemeColor(argb: 0x80E1_1B22))
        #expect(ThemeColor(hex: "red") == nil)
        #expect(ThemeColor(hex: "#12345") == nil)
        #expect(ThemeColor(argb: 0xFFFF_E066).contrastingText == ThemeColor(argb: 0xFF1D_1D1F))
        #expect(ThemeColor(argb: 0xFF7B_1FA2).contrastingText == ThemeColor(argb: 0xFFFF_FFFF))
        for line in RailLines.all {
            #expect(ThemeColor(hex: line.color) == line.fill)
            #expect(ThemeColor(hex: line.textColor) == line.textOnFill)
        }
    }
}
