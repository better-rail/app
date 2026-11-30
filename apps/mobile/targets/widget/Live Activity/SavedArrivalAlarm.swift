import Foundation

/// The arrival alarm as the app saved it in the App Group. It's the alarm the device will ring, so the Live Activity
/// reads it rather than trusting the server, which can be out of sync when the app couldn't reach it.
///
/// Mirrors the parts of `ArrivalAlarmRecord` it needs (targets/notification-service/ArrivalAlarm.swift), which the
/// widget doesn't compile since it schedules with AlarmKit. Keep the two in step.
enum SavedArrivalAlarm {
  private struct Record: Decodable {
    let state: State?
  }

  private struct State: Decodable {
    let stops: [Stop]
  }

  private struct Stop: Decodable {
    let fireDate: Date
  }

  /// When the saved alarm rings next, or nil when there's none or every stop already rang.
  /// Only one ride runs at a time, and the alarm of an earlier one already rang, so there's no ride to match.
  static func nextFireDate(after now: Date = .now) -> Date? {
    guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.il.co.better-rail"),
          // Written atomically, so it reads whole without the store's lock, which a view shouldn't wait on.
          let data = try? Data(contentsOf: directory.appendingPathComponent("arrival-alarm.json")),
          let record = try? JSONDecoder().decode(Record.self, from: data)
    else { return nil }

    return record.state?.stops.map(\.fireDate).filter { $0 > now }.min()
  }
}
