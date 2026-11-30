//
//  ActivityViewModel.swift
//  BetterRailWidgetExtension
//
//  Created by Guy Tepper on 18/04/2023.
//

import SwiftUI
import ActivityKit
import WidgetKit

class ActivityViewModel {
  let context: ActivityViewContext<BetterRailActivityAttributes>

  // context properties
  var route: Route { context.attributes.route }
  var status: ActivityStatus { context.state.status }
  var isStale: Bool { context.isStale }
  var delay: Int { context.state.delay }
  var nextStationId: Int { context.state.nextStationId }
  var activityStartDate: Date { context.attributes.activityStartDate }
  
  // route properties
  var train: Train { getTrainFromStationId(route: route, stationId: context.state.nextStationId)! }
  var nextStop: Station { getStationById(nextStationId)! }
  /// The platform to board from, preferring the server's over the one saved when the ride started (0 is unknown)
  var boardingPlatform: Int {
    if let platform = context.state.platform, platform > 0 { return platform }
    return train.originPlatform
  }
  var lastTrainStop: RouteStation { train.routeStations[train.routeStations.count - 1] }
  var destination: Station {
    if (status == .inExchange) {
      return getStationById(train.orignStation)!
    } else if (status == .inTransit && train.orignStation == nextStationId && departureDate.addMinutes(delay) > Date.now) {
      let previousTrain = getPreviousTrainFromStationId(route: route, stationId: nextStationId) ?? train
      return getStationById(train.destinationStation)!
    } else {
      return getStationById(train.destinationStation)!
    }
  }
  var progress: (Int, Int) {
    let progress = rideProgress(route: route, nextStationId: nextStationId)

    if (status == .getOff || status == .arrived) {
      /// display 100% progress
      return (progress.1, progress.1)
    }

    /// return the actual progress
    return progress
  }
  var stopsLeft: Int { progress.1 - progress.0 }
  /// When the arrival alarm rings next, while the rider isn't getting off already.
  var alarmFireDate: Date? {
    guard status != .getOff, status != .arrived else { return nil }
    return SavedArrivalAlarm.nextFireDate()
  }
  
  /// the train departure date - without added delays
  var departureDate: Date { isoDateStringToDate(train.departureTime) }
  /// the train arrival date - without added delays
  var arrivalDate: Date { isoDateStringToDate(train.arrivalTime) }


  
  // UI properties
  @Environment(\.locale) var locale
  var isEnglish: Bool { locale.language.languageCode?.identifier == "en" }
  var isRTL: Bool { NSLocale.characterDirection(forLanguage: Locale.preferredLanguages.first ?? "") == .rightToLeft }
  var isWideScreen: Bool { UIScreen.main.bounds.size.width >= 414 }

  init(context: ActivityViewContext<BetterRailActivityAttributes>) {
    self.context = context
  }
}
