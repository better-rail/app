// The buses leaving a train station's stops around a train's arrival, from the Better Rail server's
// `/stations/:id/buses` (Israel Railways' onward-transport data), and what the route details make of them. The native
// apps have the same logic (iOS `BusLines`, Android `data/buses`); times here are real epoch milliseconds, not the
// timetable's naive ones.

export interface BusStop {
  /** The stop's public code, as printed on its sign */
  code: string
  name: string
  /** Metres from the train station in a straight line; null when the stop has no coordinates */
  distance: number | null
  lat: number
  lon: number
}

export interface BusDeparture {
  /** The same for every departure of a line in one direction */
  lineId: string
  /** The line number as riders know it ("60א") */
  line: string
  operator: string | null
  /** The operator's brand colour, "#RRGGBB" */
  color?: string | null
  /** Where the bus ends; empty when unknown */
  destination: string
  stopCode: string
  /** The expected departure, epoch ms */
  time: number
  scheduledTime: number | null
  /** The bus is on the road, so `time` follows its position */
  live: boolean
}

export interface StationBuses {
  stationId: number
  /** The start of the window the departures cover, epoch ms */
  time: number
  /** The stops with a departure, nearest first */
  stops: BusStop[]
  /** By time */
  departures: BusDeparture[]
}

/** A line the rider keeps for a station: enough to show it when it has no departure in the window. */
export interface SavedBusLine {
  /** `BusDeparture.lineId` */
  id: string
  line: string
  destination: string
}

/** A line's departures from one of the station's stops. */
export interface BusLine {
  id: string
  line: string
  operator: string | null
  color: string | null
  destination: string
  /** The stop its departures leave from; empty for a saved line without one */
  stopCode: string
  /** By time */
  departures: BusDeparture[]
}

/** One of the rider's lines in route details: only its number and next departure. */
export interface BusChip {
  id: string
  line: string
  color: string | null
  time: number
  live: boolean
}

/** What route details shows under the destination station. */
export type InlineBuses =
  /** Nothing: still loading, failed, or the server lists no bus around then */
  | { kind: "hidden" }
  /** Buses leave, and the rider hasn't chosen lines yet: asks them to, rather than listing every line */
  | { kind: "prompt" }
  | { kind: "lines"; chips: BusChip[] }
  /** Buses leave in the window, but none of the rider's lines */
  | { kind: "noDepartures" }

/** How many of the rider's lines route details lists, two to a row */
export const INLINE_LIMIT = 6
/** A train that arrived longer ago than this has no buses worth showing */
const PAST_LIMIT_MS = 30 * 60_000
/** The server has nothing further ahead than this */
const HORIZON_MS = 24 * 60 * 60_000

const lineOf = (departures: BusDeparture[]): BusLine => {
  const sorted = [...departures].sort((a, b) => a.time - b.time)
  const first = sorted[0]
  return {
    id: first.lineId,
    line: first.line,
    operator: first.operator,
    color: first.color ?? null,
    destination: first.destination,
    stopCode: first.stopCode,
    departures: sorted,
  }
}

/** The departures as lines, by each line's next departure, in the order the server listed them on a tie. */
function linesOf(departures: BusDeparture[]): BusLine[] {
  const byLine = new Map<string, BusDeparture[]>()
  for (const departure of departures) {
    const list = byLine.get(departure.lineId)
    if (list) list.push(departure)
    else byLine.set(departure.lineId, [departure])
  }
  // Array.prototype.sort is stable, so ties keep the server's order
  return [...byLine.values()].map(lineOf).sort((a, b) => a.departures[0].time - b.departures[0].time)
}

/** Each stop with a departure, in the server's order (nearest first), and its lines by their next departure. */
export function stopSections(buses: StationBuses): { stop: BusStop; lines: BusLine[] }[] {
  return buses.stops
    .map((stop) => ({ stop, lines: linesOf(buses.departures.filter((departure) => departure.stopCode === stop.code)) }))
    .filter((section) => section.lines.length > 0)
}

/**
 * The rider's saved lines: the ones leaving in the window by their next departure, then the rest in the order saved,
 * without departures. A line that calls at several of the station's stops is listed from the nearest one: the same bus
 * passes them a minute apart, and would otherwise count as two departures. Two lines leaving the same minute keep
 * the order they were saved in.
 */
export function myLines(buses: StationBuses | null | undefined, saved: SavedBusLine[]): BusLine[] {
  const stopOrder = new Map<string, number>()
  buses?.stops.forEach((stop, index) => {
    if (!stopOrder.has(stop.code)) stopOrder.set(stop.code, index)
  })
  const rank = (code: string) => stopOrder.get(code) ?? Number.MAX_SAFE_INTEGER

  const running: BusLine[] = []
  const idle: BusLine[] = []
  for (const line of saved) {
    const departures = (buses?.departures ?? []).filter((departure) => departure.lineId === line.id)
    if (departures.length === 0) {
      idle.push({
        id: line.id,
        line: line.line,
        operator: null,
        color: null,
        destination: line.destination,
        stopCode: "",
        departures: [],
      })
      continue
    }
    // The stops come nearest first; one the server didn't list counts as the farthest
    const nearest = departures.reduce(
      (best, departure) => (rank(departure.stopCode) < rank(best) ? departure.stopCode : best),
      departures[0].stopCode,
    )
    running.push(lineOf(departures.filter((departure) => departure.stopCode === nearest)))
  }
  return [...running.sort((a, b) => a.departures[0].time - b.departures[0].time), ...idle]
}

/** Removes the line when it's saved, else adds it at the end. */
export function toggleSaved(saved: SavedBusLine[], line: Pick<BusLine, "id" | "line" | "destination">): SavedBusLine[] {
  if (saved.some((entry) => entry.id === line.id)) return saved.filter((entry) => entry.id !== line.id)
  return [...saved, { id: line.id, line: line.line, destination: line.destination }]
}

/** The time to ask the server for: the train's arrival (epoch ms), or null when buses then aren't worth asking about. */
export function askTime(arrival: number, now: number): number | null {
  const ahead = arrival - now
  return ahead < -PAST_LIMIT_MS || ahead > HORIZON_MS ? null : arrival
}

export function inlineBuses(buses: StationBuses | null | undefined, saved: SavedBusLine[]): InlineBuses {
  // An empty answer says nothing about the rider's lines: the server has no times that far ahead
  if (!buses || buses.departures.length === 0) return { kind: "hidden" }
  if (saved.length === 0) return { kind: "prompt" }
  const chips = myLines(buses, saved)
    .filter((line) => line.departures.length > 0)
    .slice(0, INLINE_LIMIT)
    .map((line) => ({
      id: line.id,
      line: line.line,
      color: line.color,
      time: line.departures[0].time,
      live: line.departures[0].live,
    }))
  return chips.length === 0 ? { kind: "noDepartures" } : { kind: "lines", chips }
}

/**
 * The answer narrowed to what the rider typed: lines whose number starts with it, or whose destination or operator
 * has it. An empty search keeps everything.
 */
export function searchBuses(buses: StationBuses, query: string): StationBuses {
  const text = query.trim().toLowerCase()
  if (!text) return buses
  return {
    ...buses,
    departures: buses.departures.filter(
      (departure) =>
        departure.line.toLowerCase().startsWith(text) ||
        departure.destination.toLowerCase().includes(text) ||
        (departure.operator?.toLowerCase().includes(text) ?? false),
    ),
  }
}

/** A badge's fill from the server's "#RRGGBB" and the text that reads on it; null for a missing or odd colour. */
export function badgeColors(hex: string | null | undefined): { background: string; text: string } | null {
  if (!hex || !/^#[0-9a-fA-F]{6}$/.test(hex)) return null
  const rgb = Number.parseInt(hex.slice(1), 16)
  const red = ((rgb >> 16) & 0xff) / 255
  const green = ((rgb >> 8) & 0xff) / 255
  const blue = (rgb & 0xff) / 255
  // Perceived brightness: dark text on a yellow, white on the rest
  return { background: hex, text: 0.299 * red + 0.587 * green + 0.114 * blue > 0.68 ? "#000000" : "#ffffff" }
}
