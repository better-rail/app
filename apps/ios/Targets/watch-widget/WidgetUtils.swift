import SwiftUI
import WidgetKit

/// Drops the part after the hyphen ("Tel Aviv - Savidor Center" → "Tel Aviv")
func formatStationName(_ stationName: String) -> String {
  guard let hyphenIndex = stationName.firstIndex(of: "-"), hyphenIndex > stationName.startIndex else { return stationName }
  return String(stationName[..<stationName.index(before: hyphenIndex)])
}

func shouldShowUpcomingTrain(_ isTomorrow: Bool, _ departureDate: Date?) -> Bool {
  guard isTomorrow else { return true }
  guard let futureDate = Calendar.current.date(byAdding: .hour, value: 23, to: .now) else { return false }
  return (departureDate ?? Date()) <= futureDate
}

func getNoTrainsMessage(status: TrainDetail.Status, date: Date) -> String? {
  switch status {
  case .train:
    return nil
  case .noTrains:
    if NSCalendar(identifier: .hebrew)?.isDateInWeekend(date) == true {
      return String(localized: "No trains for today.")
    }
    return String(localized: "No more trains for today.")
  case .failed:
    return String(localized: "Something went wrong.")
  case .unconfigured:
    return String(localized: "Edit the widget to choose your stations.")
  }
}

extension View {
  func widgetBackground(_ content: some View) -> some View {
    containerBackground(for: .widget) {
      content
    }
  }
}
