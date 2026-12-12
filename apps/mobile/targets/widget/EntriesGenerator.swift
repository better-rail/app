import Foundation

struct EntriesGenerator {
  typealias Entry = TrainDetail
    
  func getTrains(originId: Int, destinationId: Int, label: String?, todayRoutes: [Route], tomorrowRoutes: [Route]) -> [Entry] {
    var entries: [Entry] = []
    
    let todayRoutes = cleanPastTrains(todayRoutes)
    let tomorrowRoutesForUpcomingTrains = getDaysDiff(tomorrowRoutes) < 2 ? tomorrowRoutes : []
    
    if todayRoutes.count == 0 && tomorrowRoutes.count == 0 {
      entries.append(getEmptyEntry(originId: originId, destinationId: destinationId, label: label))
    } else {
      if todayRoutes.count > 0 {
        entries = generateEntriesForRoutes(todayRoutes, tomorrowRoutesForUpcomingTrains, originId: originId, destinationId: destinationId, label: label)
      }
      
      let lastTrainEntryDate = todayRoutes.count > 0 ? isoDateStringToDate(todayRoutes.last!.departureTime).addMinutes(1) : .now
      
      if tomorrowRoutes.count > 0 {
        let daysDiff = getDaysDiff(tomorrowRoutes)
        
        if daysDiff < 2 {
          var tomorrowEntries = generateEntriesForRoutes(tomorrowRoutes, [], originId: originId, destinationId: destinationId, label: label)
          tomorrowEntries[0].date = lastTrainEntryDate
          
          // Add tomorrow's first entry as the last entry for today
          entries.append(tomorrowEntries[0])
        } else {
          // Tomorrow has no trains: show the empty entry once today's last train has left
          entries.append(getEmptyEntry(originId: originId, destinationId: destinationId, label: label, date: lastTrainEntryDate))
        }
      } else {
        // If there are no trains coming up tomorrow, display an empty entry at the end of today's entries
        entries.append(getEmptyEntry(originId: originId, destinationId: destinationId, label: label, date: lastTrainEntryDate))
      }
    }
    
    return entries
  }
  
  func generateEntriesForRoutes(_ routes: [Route], _ tomorrowRoutes: [Route], originId: Int, destinationId: Int, label: String?) -> [Entry] {
    var entries: [Entry] = []
    
    // Get stations for entries
    let originStation = getStationById(originId)!
    let destinationStation = getStationById(destinationId)!
      
        
    if routes.count > 0 {
      for index in 0 ..< routes.count {
        let trains = routes[index].trains
        let firstRouteTrain = trains[0]
        let lastRouteTrain = trains[trains.count - 1]

        var date: Date

        if index == 0 {
          // First entry shows up right away
          date = Date()
        } else {
          // Later entries will show up 1 minute after the last entry
          let previousTrain = routes[index - 1].trains[0]
          let lastDepartureDate = isoDateStringToDate(previousTrain.departureTime)

          date = lastDepartureDate.addMinutes(1)
        }
        
        var entry = Entry(
          date: date,
          departureDate: firstRouteTrain.departureTime,
          departureTime: firstRouteTrain.formattedDepartureTime,
          arrivalTime: lastRouteTrain.formattedArrivalTime,
          platform: firstRouteTrain.platform,
          trainNumber: firstRouteTrain.trainNumber,
          origin: originStation,
          destination: destinationStation,
          label: label,
          upcomingTrains: nil
        )
        
        let upcomingRoutes = routes + tomorrowRoutes
        if upcomingRoutes.count > 1 {
          let allUpcomingRoutes = Array(upcomingRoutes[index + 1 ..< upcomingRoutes.count ])
          
          // Keep enough for the extra large widget; smaller families take a prefix
          let routesCount = min(allUpcomingRoutes.count, 9)
          let upcomingRoutes = Array(allUpcomingRoutes[0 ..< routesCount])
          
          entry.upcomingTrains = getUpcomingTrains(entry.isTomorrow, routes: upcomingRoutes)
        }

        entries.append(entry)
      }
    }
    
    return entries
  }
  
  /// A placed widget whose configuration has no usable stations (status code 400)
  func getUnconfiguredEntry() -> TrainDetail {
    let none = Station(id: "", name: "")
    return TrainDetail(date: Date(), departureDate: "400", departureTime: "400", arrivalTime: "400", platform: 400, trainNumber: 400, origin: none, destination: none, label: nil, upcomingTrains: [])
  }

  func getEmptyEntry(originId: Int, destinationId: Int, label: String?, errorCode: Int = 300, date: Date = Date()) -> TrainDetail {
    let origin = getStationById(originId)!
    let destination = getStationById(destinationId)!

    return TrainDetail(
      date: date,
      departureDate: "\(errorCode)",
      departureTime: "\(errorCode)",
      arrivalTime: "\(errorCode)",
      platform: errorCode,
      trainNumber: errorCode,
      origin: origin,
      destination: destination,
      label: label,
      upcomingTrains: []
    )
  }
  
  /// Generate an upcoming schedule for an entry
  func getUpcomingTrains(_ isTomorrow: Bool, routes: [Route]) -> [UpcomingTrain] {
    var upcomingTrains: [UpcomingTrain] = []
    
    for route in routes.filter({ isTomorrow || shouldShowUpcomingTrain($0.isTomorrow, $0.departureTime) }) {
      let trains = route.trains
      let firstRouteTrain = trains[0]
      let lastRouteTrain = trains[trains.count - 1]
      
      let upcomingTrain = UpcomingTrain(
        departureTime: formatRouteHour(firstRouteTrain.departureTime),
        arrivalTime: formatRouteHour(lastRouteTrain.arrivalTime),
        durationMinutes: minutesBetween(firstRouteTrain.departureTime, lastRouteTrain.arrivalTime),
        platform: firstRouteTrain.platform,
        trainNumber: firstRouteTrain.trainNumber
      )
      
      upcomingTrains.append(upcomingTrain)
    }
    
    return upcomingTrains
  }

  func cleanPastTrains(_ routes: [Route]) -> [Route] {
    let now = Date()
    return routes.filter { now < isoDateStringToDate($0.trains[0].departureTime) }
  }
  
  func getDaysDiff(_ tomorrowRoutes: [Route]) -> Int {
    if tomorrowRoutes.isEmpty {
      return 0
    }
    
    let currentDateAtMidnight = Calendar.current.date(bySettingHour: 0, minute: 0, second: 0, of: Date())!
    let firstRouteDate = isoDateStringToDate(tomorrowRoutes[0].departureTime)
    return Calendar.current.dateComponents([.day], from: currentDateAtMidnight, to: firstRouteDate).day ?? 0
  }
}
