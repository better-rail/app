#if DEBUG
import BetterRailKit
import Foundation

/// What the service status previews show: a network with three disrupted lines, and a station's page with two
/// entrances. Decoded from the server's JSON, as the screens get it.
enum StatusFixtures {
    static let snapshot: ServiceStatusSnapshot = decode(snapshotJSON)
    static let stationInfo: StationInfo = decode(stationInfoJSON)

    /// A station's card over the fixture's network, at ten on a Monday morning
    static func card(_ stationId: String, info: Fetched<StationInfo> = .loaded(stationInfo)) -> StationCardStatus {
        StationCardStatus(
            snapshot: snapshot, stationId: stationId, dayType: .weekday, departures: .unavailable, info: info,
            now: IsraelTime.date(fromAPI: "2026-09-14T10:00:00") ?? .now)
    }

    private static func decode<Value: Decodable>(_ json: String) -> Value {
        do {
            return try JSONDecoder().decode(Value.self, from: Data(json.utf8))
        } catch {
            fatalError("Preview fixture: \(error)")
        }
    }

    private static func line(_ id: String, _ level: String, _ disruptions: String = "") -> String {
        """
        {"lineId": "\(id)", "level": "\(level)", "disruptions": [\(disruptions)],
         "trains": {"active": 8, "delayed": 0, "cancelled": 0, "maxDelayMinutes": 0}}
        """
    }

    private static let lateTrains = """
        {"id": "1-delays", "kind": "delays", "level": "minorDelays", "section": null, "source": "realtime",
         "trains": [
           {"trainNumber": 114, "status": "delayed", "originStationId": "1600", "destinationStationId": "400",
            "departureTime": "2026-09-14T09:43:00", "arrivalTime": "2026-09-14T11:13:00", "delayMinutes": 7},
           {"trainNumber": 116, "status": "cancelled", "originStationId": "1600", "destinationStationId": "400",
            "departureTime": "2026-09-14T10:13:00", "arrivalTime": "2026-09-14T11:43:00", "delayMinutes": 0}]}
        """

    private static let lateStretch = """
        {"id": "5-delays", "kind": "delays", "level": "severeDelays", "source": "realtime", "trains": [],
         "section": {"fromStationId": "5000", "toStationId": "6300", "stationIds": ["5000", "5010", "6300"]}}
        """

    private static let works = """
        {"id": "6-works", "kind": "suspension", "level": "partSuspended", "source": "announcement", "trains": [],
         "section": {"fromStationId": "9800", "toStationId": "5900", "stationIds": ["9800", "9000", "5800", "5900"]},
         "reason": {"he": "עבודות תשתית", "en": "Infrastructure works", "ru": "", "ar": ""},
         "alternatives": [{"mode": "shuttle", "free": true,
           "description": {"he": "אוטובוסים בין יבנה מערב לאשקלון",
                           "en": "Shuttle buses run between Yavne West and Ashkelon", "ru": "", "ar": ""}}],
         "link": "https://www.rail.co.il/updates",
         "validity": {"from": "2026-09-14T04:00:00", "to": "2026-09-20T04:00:00"}}
        """

    /// A day of protests on the Herzliya – Be'er Sheva line: trains that leave out its northern end, a cancelled one
    /// and late ones
    static let busyLine: LineStatus = decode(line("6", "partSuspended", busyDay))

    private static func train(_ number: Int, _ status: String, _ from: String, _ to: String, _ time: String, _ more: String = "")
        -> String
    {
        """
        {"trainNumber": \(number), "status": "\(status)", "originStationId": "\(from)", "destinationStationId": "\(to)",
         "departureTime": "2026-09-14T\(time):00", "arrivalTime": "2026-09-14T23:00:00"\(more.isEmpty ? #", "delayMinutes": 0"# : ", " + more)}
        """
    }

    private static let busyDay = """
        {"id": "6-partly", "kind": "skippedStops", "level": "partSuspended", "section": null, "source": "realtime",
         "partlyCancelled": true, "trains": [
           \(train(660, "curtailed", "7320", "3500", "16:02", #""delayMinutes": 0, "actualDestinationStationId": "2940", "notRunning": {"fromStationId": "2940", "toStationId": "3500"}"#)),
           \(train(663, "skippingStops", "3500", "7320", "17:05", #""delayMinutes": 8, "actualOriginStationId": "8800", "actualDepartureTime": "2026-09-14T17:31:00", "notRunning": {"fromStationId": "3500", "toStationId": "8800"}"#))]},
        {"id": "6-cancelled", "kind": "cancellations", "level": "severeDelays", "section": null, "source": "realtime",
         "trains": [\(train(665, "cancelled", "3500", "7320", "18:05"))]},
        {"id": "6-delays", "kind": "delays", "level": "severeDelays", "section": null, "source": "realtime",
         "trains": [\(train(667, "delayed", "3500", "7320", "19:05", #""delayMinutes": 19"#)),
                    \(train(662, "delayed", "7320", "3500", "16:32", #""delayMinutes": 9"#))]}
        """

    private static let lines = [
        line("1", "minorDelays", lateTrains), line("2", "goodService"), line("3", "goodService"),
        line("4", "goodService"), line("5", "severeDelays", lateStretch), line("6", "partSuspended", works),
        line("7", "goodService"), line("8", "noService"),
    ].joined(separator: ",")

    private static func words(_ he: String, _ en: String) -> String {
        #"{"he": "\#(he)", "en": "\#(en)", "ru": "", "ar": ""}"#
    }

    /// A fault no line can show, a new entrance, and the works of a Friday to come
    private static let updates = """
        {"id": "fault", "category": "disruption", "status": "current", "prominent": true,
         "title": \(words("שינויים בתנועת הרכבות", "Changes to train service")),
         "reason": \(words("תקלה בחשמול", "Electrification fault")),
         "summary": \(words("ייתכנו עיכובים בכל הקווים.", "Trains on every line may be delayed.")),
         "details": [], "lineIds": [], "closures": [], "closedStationIds": [], "validity": {"from": "2026-09-14T07:08:00", "to": "2026-09-14T13:00:00"}},
        {"id": "entrance", "category": "station", "status": "current", "prominent": false,
         "title": \(words("כניסה חדשה לתחנת ירושלים יצחק נבון", "New entrance at Jerusalem Yitzhak Navon")),
         "summary": \(words("נפתחה כניסה נוספת לתחנה.", "Another entrance to the station has opened.")),
         "details": [], "lineIds": [], "closures": [], "closedStationIds": [], "stationIds": ["680"], "validity": {"from": "2026-08-22T00:00:00", "to": null},
         "link": "https://www.rail.co.il/updates"},
        {"id": "works", "category": "disruption", "status": "upcoming", "prominent": false,
         "title": \(words("שינויים בקו החוף", "Changes on the coastal line")),
         "reason": \(words("עבודות תשתית", "Infrastructure works")),
         "summary": \(words("תחנות בנימינה וקיסריה-פרדס חנה ייסגרו.", "Binyamina and Caesarea-Pardes Hanna stations will be closed.")),
         "details": [
           \(words("רכבות נהריה – מודיעין יפעלו בשני חלקים: עד חדרה מערב, ומחיפה חוף הכרמל.", "Nahariya – Modi'in trains run in two parts: up to Hadera West, and from Haifa Hof HaCarmel.")),
           \(words("היסעים יפעלו ללא עלות.", "Shuttle buses run free of charge."))],
         "lineIds": ["1", "2", "3"], "closedStationIds": ["2800", "2820"], "stationIds": ["2800", "2820", "3100", "3700"],
         "closures": [
           {"lineId": "1", "section": {"fromStationId": "2300", "toStationId": "3100", "stationIds": ["2300", "3100"]}},
           {"lineId": "2", "section": {"fromStationId": "2800", "toStationId": "3100", "stationIds": ["2800", "3100"]}},
           {"lineId": "3", "section": {"fromStationId": "2300", "toStationId": "3500", "stationIds": ["2300", "3500"]}}],
         "validity": {"from": "2026-09-18T00:00:00", "to": "2026-09-19T04:00:00"},
         "link": "https://www.rail.co.il/updates"}
        """

    private static let snapshotJSON = """
        {"schemaVersion": 1, "generatedAt": "2026-09-14T07:00:00.000Z", "serviceDate": "2026-09-14",
         "realtime": {"available": true, "updatedAt": "2026-09-14T07:00:00.000Z"},
         "network": {"level": "partSuspended", "counts": {}}, "lines": [\(lines)], "updates": [\(updates)]}
        """

    private static let stationInfoJSON = """
        {"schemaVersion": 1, "stationId": "3700", "locale": "en", "name": "Tel Aviv Savidor Center", "closed": null,
         "notices": [{"id": "n1", "date": "14.09.2026", "header": "Works on the northern entrance",
                      "content": "The northern entrance is closed until further notice. Please use the main entrance.",
                      "link": null, "type": "Special"}],
         "parking": {"car": "350 spaces", "carCost": "Free for passengers", "bike": "40 racks", "bikeCost": null},
         "entrances": [
           {"id": 1, "name": "Main entrance", "address": "1 Station Road", "location": {"lat": 32.0842, "lon": 34.7985},
            "hours": [
              {"kind": "entrance", "days": [1, 2, 3, 4, 5], "opens": "05:00", "closes": "00:30", "allDay": false, "closed": false},
              {"kind": "entrance", "days": [6], "opens": "05:00", "closes": "15:00", "allDay": false, "closed": false},
              {"kind": "entrance", "days": [7], "opens": "20:30", "closes": "00:30", "allDay": false, "closed": false,
               "note": "After Shabbat"}],
            "services": ["Ticket machines", "Public toilets", "Kiosk"],
            "inactiveElevators": "Elevator to platform 2 is out of service"},
           {"id": 2, "name": "Northern entrance", "address": null, "location": null,
            "hours": [
              {"kind": "entrance", "days": [1, 2, 3, 4, 5], "opens": "06:00", "closes": "09:00", "allDay": false, "closed": false}],
            "services": ["Ticket machines"], "inactiveElevators": null}],
         "link": "https://www.rail.co.il/stations/3700", "fetchedAt": "2026-09-14T07:00:00.000Z"}
        """
}
#endif
