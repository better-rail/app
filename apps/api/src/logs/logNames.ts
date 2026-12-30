export const logNames = {
  server: {
    listening: "App listening",
    dataSource: "Serving timetable data from",
    ridesDisabled: "Ride tracking is disabled",
    unhandled: "Unhandled request error",
    cron: "Cron trigger",
    stationAlertsDisabled: "Station alerts are disabled, subscriptions are not taken or watched",
  },
  stationAlerts: {
    started: "Station alerts watcher started",
    checkFailed: "Station alerts check failed",
    recovered: "Station alerts watcher recovered",
    pushed: "Pushed a station alert",
    sendFailed: "Failed to push a station alert",
    dropped: "Dropped a station alerts subscription whose device is gone",
    subscribed: "Registered a station alerts subscription",
    unsubscribed: "Removed a station alerts subscription",
    storeFailed: "Failed to store a station alerts subscription",
    recordFailed: "Failed to record the station alerts sent",
    corruptSubscription: "Skipped a station alerts subscription that could not be read",
  },
  redis: {
    connect: {
      success: "Connected to the store",
      failed: "Couldn't connect to the store",
      skipped: "REDIS_URL is not set, skipping redis",
    },
    rides: {
      get: {
        success: "Got ride from the store",
        failed: "Failed to get ride from the store",
      },
      getAll: {
        success: "Got all rides from the store",
        failed: "Failed to get all rides from the store",
      },
      add: {
        success: "Added ride to the store",
        failed: "Failed to add ride to the store",
      },
      delete: {
        success: "Deleted ride from the store",
        failed: "Failed to delete ride from the store",
      },
      updateNotificationId: {
        success: "Updated last notification id in the store",
        failed: "Failed to update last notification id in the store",
      },
      updateToken: {
        success: "Updated token for ride in the store",
        failed: "Failed to update token for ride in the store",
      },
      updateAlarm: {
        success: "Updated arrival alarm for ride in the store",
        failed: "Failed to update arrival alarm for ride in the store",
      },
    },
  },
  scheduler: {
    scheduleExisting: "Scheduled existing rides",
    rideInPast: "The requested ride is in the past",
    rideInFuture: "The requested ride is in the future",
    rideOverdue: "Dropped a ride still tracked long after its arrival",
    scheduleRide: {
      success: "Scheduled notifications for ride",
      failed: "Failed to register notifications for ride",
    },
    rescheduleRide: {
      success: "Rescheduled notifications for ride",
      failed: "Failed to re-register notifications for ride",
    },
    updateDelay: {
      register: "Registered delay updater",
      updated: "Updated delay for ride",
      cancel: "Canceled delay updater for ride",
    },
    cancelRide: {
      success: "Canceled notifications for ride",
      failed: "Failed to cancel notifications for ride",
    },
    updateRideToken: {
      success: "Updated ride token for ride",
      failed: "Failed to update ride token for ride",
    },
    setAlarm: {
      success: "Set arrival alarm for ride",
      failed: "Failed to set arrival alarm for ride",
    },
    removeAlarm: {
      success: "Removed arrival alarm for ride",
      failed: "Failed to remove arrival alarm for ride",
    },
  },
  notifications: {
    log: "Got notification",
    notConfigured: "Push credentials are missing, notifications are disabled",
    apnTokenMinted: "Signed a new APNs provider token",
    apple: {
      success: "Sent notification to APN successully!",
      failed: "Failed to send notificaiton to APN",
    },
    android: {
      success: "Sent notification to FCM successully!",
      failed: "Failed to send notificaiton to FCM",
    },
    alarm: {
      success: "Sent arrival alarm update",
      failed: "Failed to send arrival alarm update",
    },
    resend: {
      scheduled: "Ride notification push failed, resending it on the next tick",
      gaveUp: "Ride notification push kept failing, dropped it",
    },
  },
  routeApi: {
    getRoutes: {
      success: "Got route successfully",
      failed: "Failed to get route",
    },
  },
  edgeCache: {
    failed: "Failed to use the data centre's shared cache",
  },
  railApi: {
    notConfigured: "RAIL_DATA_SOURCE is 'rail' but RAIL_URL / RAIL_API_KEY are unset",
    proxy: {
      failed: "Failed to proxy a request to the Israel Railways API",
      timedOut: "Israel Railways API request timed out",
      notJson: "Israel Railways API answered with a non-JSON body",
    },
    outage: {
      started: "Israel Railways API is down, serving GTFS",
      ended: "Israel Railways API is back",
      // Sentry's alert "Timetable searches falling back to GTFS" (email and Discord) matches this text: update it there too.
      alert: "Israel Railways API failed a timetable search, answered it from GTFS",
    },
    shortcutFailed: "Failed to add a change the rail API misses to a search",
    viaNextDayFailed: "Left the next day's connections out of a change-station search",
    afterLastTrainFailed: "Left the next day's trains out of a search after the day's last train",
    alternativeFailed: "Left the alternative station's trains out of a search",
    cache: {
      readFailed: "Failed to read a timetable answer from the cache",
      writeFailed: "Failed to store a timetable answer in the cache",
    },
  },
  db: {
    pool: {
      error: "D1 query failed",
    },
  },
  stationBuses: {
    unavailable: "Failed to fetch a station's buses from SIRI",
    cacheFailed: "Failed to read or store a station's buses in the cache",
  },
  fares: {
    pulled: "Pulled fares from the Israel Railways API into KV",
    pullFailed: "Failed to pull fares from the Israel Railways API",
    readFailed: "Failed to read the fares snapshot from KV",
    notAvailable: "No fares snapshot in KV — run the fares pull",
  },
  platforms: {
    writeFailed: "Failed to record SIRI-observed platforms",
  },
  siri: {
    started: "SIRI poller started",
    disabled: "SIRI poller disabled (SIRI_URL / SIRI_KEY not set)",
    idle: "SIRI poller stopped until the snapshot is read again",
    pollFailed: "SIRI poll cycle failed",
    outage: "SIRI poller keeps failing — live data is stale",
    recovered: "SIRI poller recovered",
    notAuthorized: "SIRI API key is not authorized — check the egress IP allow-list",
    badStop: "SIRI rejected a stop code; evicting it for this feed",
    unmatchedJourneys: "SIRI journeys didn't match any GTFS trip",
    feedSwap: "SIRI poller reloaded stop codes for a new active feed",
    emptyStopCodes: "No stop codes available for SIRI monitoring in the active feed",
    snapshotReadFailed: "Failed to read the SIRI snapshot",
    snapshotWriteFailed: "Failed to write the SIRI snapshot",
  },
  serviceStatus: {
    failed: "Failed to compute service status",
    started: "Service-status gatherer started",
    disabled: "Service-status gatherer idle (RAIL_URL / RAIL_API_KEY not set)",
  },
  trainHistory: {
    failed: "Failed to read a train's history",
  },
  stationDepartures: {
    failed: "Failed to compute a station's departures",
  },
  stationInfo: {
    fetchFailed: "Failed to fetch a station's page from the Israel Railways API",
    cacheReadFailed: "Failed to read a station's page from KV",
    cacheWriteFailed: "Failed to write a station's page to KV",
  },
  announcements: {
    started: "Announcements poller started",
    skipped: "Announcements poll skipped: Claude is not set up",
    fetchFailed: "Failed to fetch Israel Railways service updates",
    extractFailed: "Failed to extract disruptions from Israel Railways service updates",
    extracted: "Extracted disruptions from Israel Railways service updates",
    unchanged: "Israel Railways service updates unchanged since the last extraction",
    dropped: "Dropped an extracted disruption that does not fit the line catalogue",
    updatesExtracted: "Extracted announced changes from Israel Railways service updates",
    updateDropped: "Dropped an extracted service update",
    popupsFailed: "Failed to fetch the pop-ups of Israel Railways' site; using the last ones seen",
    pagesFailed: "Failed to fetch the pages of Israel Railways service updates; using the last ones seen",
    addedStopsFailed: "Failed to look up the trains of an announced extra stop in the timetable",
    linesUnnamed: "An extracted disruption named no line that runs its stations; applying it to every line through them",
    recovered: "Announcements poller recovered",
    readFailed: "Failed to read the announcements state",
    writeFailed: "Failed to write the announcements state",
  },
  timetableCheck: {
    started: "Timetable check started",
    disabled: "Timetable check idle (RAIL_URL / RAIL_API_KEY not set)",
    failed: "Timetable check cycle failed",
    recovered: "Timetable check recovered",
    checked: "Compared Israel Railways' timetable with the schedule",
    requestFailed: "A timetable search failed; its trains were not checked",
    distrusted: "Too many trains missing from a timetable search; not trusting it",
    readFailed: "Failed to read the timetable check",
    writeFailed: "Failed to write the timetable check",
  },
  statusHistory: {
    failed: "Failed to record the service status history",
    recovered: "Service status history recorder recovered",
    noticesFailed: "Failed to record Israel Railways' notices",
    noticesRecovered: "Israel Railways' notices recorder recovered",
    gap: "The service status went unrecorded for a while; closed the open periods where the record stops",
  },
  devices: {
    sync: {
      failed: "Failed to sync device state",
    },
    delete: {
      failed: "Failed to delete device state",
    },
    reminder: {
      success: "Sent recurring ride reminder",
      failed: "Failed to send recurring ride reminder",
      tokenGone: "Dropped a push token the push service rejected",
    },
    autoStart: {
      success: "Auto-started a recurring ride",
      failed: "Failed to auto-start a recurring ride",
    },
    pushStart: {
      success: "Push-started a ride the app asked for",
      failed: "Failed to push-start a ride the app asked for",
    },
  },
  gtfs: {
    noActiveFeed: "No active GTFS feed in the database",
    feedExpiring: "Active GTFS feed is within 2 days of its validity end date",
    unmappedStation: "GTFS rail stop has no station mapping",
    search: {
      failed: "Failed to run GTFS timetable search",
      invalidParams: "Rejected a GTFS timetable search with a missing or invalid date or station",
    },
    ingest: {
      start: "Started GTFS ingest",
      unchanged: "GTFS feed unchanged since last ingest (checksum match)",
      loaded: "Loaded new GTFS feed",
      swapped: "Activated new GTFS feed",
      failed: "GTFS ingest failed",
      mappingDrift: "Station mapping drifted from the committed baseline",
      mappingIncomplete: "Station mapping is incomplete; keeping previous feed",
    },
  },
}
