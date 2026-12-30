export type RailApiGetRoutesResult = {
  result: {
    travels: RailApiRouteItem[]
    /** The travel the asked hour falls on: the one before the first leaving (or arriving, by arrival) at or after it. */
    startFromIndex?: number
  }
}

export type RailApiRouteItem = {
  departureTime: string
  arrivalTime: string
  freeSeats: number
  travelMessages: any[]
  trains: Train[]
  /**
   * True on a change the server added to the rail API's own travels (requests/rail-shortcuts.ts), absent on the rail
   * API's. "Asked after the last train" is decided on the rail API's own (requests/rail-api.ts `asksAfterTheLastTrain`),
   * so an app that works out which hours an answer stands for leaves these out. Other clients ignore it.
   */
  isAdded?: boolean
}

export interface Train {
  trainNumber: number
  orignStation: number
  destinationStation: number
  originPlatform: number
  destPlatform: number
  freeSeats: number
  arrivalTime: string
  departureTime: string
  stopStations: StopStation[]
  handicap: number
  crowded: number
  trainPosition: any
  /** The live delay (minutes) at some stations of the run; where the rail API now sends delays (requests/rail-delays.ts). */
  etaDiffTimes?: { stationId: number; difMin: number }[]
  routeStations: RouteStation[]
  /** The train's cars; the rail API has them from about an hour before departure until the run is over. */
  visaWagonData?: WagonData | null
  // Realtime (SIRI) additions — optional so the shape stays a superset of the
  // legacy API's; absent on schedule-only responses and ignored by old clients.
  /** The whole run is cancelled. */
  isCancelled?: boolean
  /** The train now terminates at a different station than scheduled. */
  actualLastStationId?: number
  /** Live platform differs from the scheduled one at the boarding/alighting station. */
  originPlatformChanged?: boolean
  destPlatformChanged?: boolean
}

export interface WagonData {
  /** Cars in the train. */
  totkr?: number
  seatplaces?: number
  wagons?: Wagon[]
}

export interface Wagon {
  /** The car's own number. */
  krsid: number
  /** Its place in the train. */
  shurA2: number
  /** Its type (DD, EMU, …) and model (NS81, …). */
  krsG3?: string
  kvsgkr?: string
  handicapped?: boolean
  bicycle?: boolean
}

export interface StopStation {
  stationId: number
  arrivalTime: string
  departureTime: string
  platform: number
  crowded: number
  /** Realtime: live platform differs from the scheduled one. */
  platformChanged?: boolean
  /** Realtime: the train will skip this stop. */
  cancelled?: boolean
}

export interface RouteStation {
  stationId: number
  arrivalTime: string
  crowded: number
  platform: number
  /** Realtime: live platform differs from the scheduled one. */
  platformChanged?: boolean
  /** Realtime: the train will skip this stop. */
  cancelled?: boolean
}
