/**
 * Builds the catalogue's status-map.json from the RN app's rail-lines data and Service Status map model (apps/mobile is
 * the read-only source): the line catalogue, the service patterns and the map per day type, so an app draws the map
 * without re-implementing the layout's geometry. build.ts writes it, and the Android app ships it as rail-lines.json.
 *
 * It repeats the lines of lines.json, so an app holding this part alone never has a map of other lines than its list.
 *
 * Numbers are rounded to three decimals (as the path data is) and keys come in a fixed order, so the file only
 * changes when the data does.
 */
import { RETIRED_RAIL_LINES } from "../../../apps/api/src/status/lines"
import {
  BADGE_RADIUS,
  CAPSULE_RING,
  CAPSULE_WIDTH,
  CITY_FONT_SIZE,
  CORNER_RADIUS,
  FRAME_PADDING,
  FRAME_RADIUS,
  FRAME_STROKE,
  LABEL_FONT_SIZE,
  LABEL_GAP,
  LABEL_LINE_HEIGHT,
  LABEL_MAX_WIDTH,
  LABEL_MAX_WIDTH_STACKED,
  LANE_GAP,
  LATIN_SCALE,
  LINE_CASING,
  LINE_STROKE,
  NIGHT_UNTIL_MINUTES,
  TERMINAL_DOT_RADIUS,
  TICK_LENGTH,
  TICK_WIDTH,
  type Box,
  type Point,
  type RailMapModel,
  buildRailMapModel,
  routeNodes,
} from "../../../apps/mobile/src/components/rail-map/rail-map-model"
import { RAIL_MAP_PALETTE } from "../../../apps/mobile/src/components/rail-map/rail-map-theme"
import { RAIL_LINES, type RailLineId } from "../../../apps/mobile/src/data/rail-lines"
import { CELL, CITY_FRAMES, LANE_RANK, MAP_NAME_OVERRIDES, NODES, ROUTES } from "../../../apps/mobile/src/data/rail-map-layout"
import { DAY_TYPES, SERVICE_PATTERNS } from "../../../apps/mobile/src/data/rail-service-patterns"

/** What an app needs to place the names as the RN model does, which keeps these to itself: margins, slides and costs. */
const LABEL_TUNING = {
  MARGIN: { left: 3.6, right: 3.9, top: 1.6, bottom: 1.6 },
  LABEL_NARROW_FACTOR: 0.65,
  LABEL_REACH: 20,
  LABEL_CLEARANCE: 0.3,
  LABEL_SOFT_MARGIN: 0.35,
  LABEL_LINE_HARD_MARGIN: 0.1,
  LABEL_SLIDES: { left: [0, -1, 1, -2, 2], right: [0, -1, 1, -2, 2], above: [0, -1.5, 1.5, -3, 3], below: [0, -1.5, 1.5, -3, 3] },
  LABEL_COSTS: {
    outOfBounds: 10,
    line: 8,
    marker: 8,
    label: 6,
    frame: 8,
    side: 0.6,
    slideBeside: 1.6,
    slideStacked: 0.4,
    narrow: 0.5,
    goodEnough: 0.5,
  },
  CITY_CAPTION: { rtlCharWidth: 0.5, latinCharWidth: 0.55, lineHeight: 1.15 },
  END_STATION_ROOM: 3,
}

const round3 = (n: number) => Math.round(n * 1000) / 1000
const point = (p: Point) => ({ x: round3(p.x), y: round3(p.y) })
const box = (b: Box) => ({ left: round3(b.left), top: round3(b.top), right: round3(b.right), bottom: round3(b.bottom) })

/**
 * The stations a line runs through without calling, in route order, each with the calling station before it, so the
 * full corridor can be rebuilt in order.
 */
const throughStationsAfter = (lineId: RailLineId) => {
  const line = RAIL_LINES.find((l) => l.id === lineId)
  if (!line) return []
  const out: { stationId: string; after: string }[] = []
  let after: string | undefined
  for (const id of routeNodes(ROUTES[lineId])) {
    if (!NODES[id]?.label) continue
    if (line.stationIds.includes(id)) after = id
    else if (after) out.push({ stationId: id, after })
  }
  return out
}

const map = (model: RailMapModel) => ({
  bounds: { width: round3(model.bounds.width), height: round3(model.bounds.height) },
  lines: model.lines.map((line) => ({
    lineId: line.lineId,
    // The lanes' west-to-east order, which the lines are drawn in: one crossing its neighbours goes over them.
    rank: LANE_RANK[line.lineId],
    vertices: line.vertices.map(point),
    offsets: line.offsets.map(round3),
    d: line.d,
    // By station id; the index into `vertices` of the line's point at each station it passes.
    stationIndex: Object.fromEntries(line.stationIndex),
  })),
  marks: model.marks.map((mark) => ({
    stationId: mark.stationId,
    node: point(mark.node),
    centre: point(mark.centre),
    lanes: mark.lanes.map((lane) => ({ lineId: lane.lineId, point: point(lane.point), calls: lane.calls, kind: lane.kind })),
    capsules: mark.capsules.map((c) => ({ from: point(c.from), to: point(c.to) })),
    irregular: mark.irregular.map(point),
    terminals: mark.terminals.map(point),
    lone: mark.lone,
    box: box(mark.box),
    clear: box(mark.clear),
  })),
  labels: model.labels.map((label) => ({
    stationId: label.stationId,
    preferred: label.preferred,
    stationNameOnly: label.stationNameOnly,
  })),
  airport: { stationId: model.airport.stationId, height: round3(model.airport.height) },
})

/** The file's content. */
export const buildStatusMapJson = (): string => {
  const data = {
    dayTypes: DAY_TYPES,
    // Badge numbers are internal, never shown to riders, so the catalogue doesn't carry them.
    lines: RAIL_LINES.map((line) => ({
      id: line.id,
      color: line.color,
      textColor: line.textColor,
      name: { he: line.name.he, en: line.name.en, ar: line.name.ar, ru: line.name.ru },
      stationIds: line.stationIds,
    })),
    // By retired line id: the lines that took over from it, first choice first.
    retired: RETIRED_RAIL_LINES,
    servicePatterns: Object.fromEntries(
      DAY_TYPES.map((dayType) => {
        const pattern = SERVICE_PATTERNS[dayType]
        return [
          dayType,
          { lines: pattern.lines, irregular: pattern.irregular, terminals: pattern.terminals, skipped: pattern.skipped },
        ]
      }),
    ),
    // By line id.
    throughStations: Object.fromEntries(RAIL_LINES.map((line) => [line.id, throughStationsAfter(line.id)])),
    mapLayout: {
      constants: {
        ...LABEL_TUNING,
        CELL,
        LINE_STROKE: round3(LINE_STROKE),
        LINE_CASING: round3(LINE_CASING),
        LANE_GAP,
        CORNER_RADIUS,
        CAPSULE_WIDTH,
        CAPSULE_RING,
        BADGE_RADIUS,
        TERMINAL_DOT_RADIUS,
        TICK_LENGTH,
        TICK_WIDTH,
        LABEL_FONT_SIZE,
        LATIN_SCALE,
        LABEL_LINE_HEIGHT,
        LABEL_GAP,
        LABEL_MAX_WIDTH,
        LABEL_MAX_WIDTH_STACKED,
        CITY_FONT_SIZE,
        FRAME_PADDING,
        FRAME_RADIUS,
        FRAME_STROKE,
        NIGHT_UNTIL_MINUTES,
      },
      // The frames' boxes depend on the placed names, so the client works them out in placeLabels.
      cityFrames: CITY_FRAMES.map((frame) => ({
        id: frame.id,
        stations: frame.stations,
        name: { he: frame.name.he, en: frame.name.en, ar: frame.name.ar, ru: frame.name.ru },
      })),
      // By station id.
      mapNameOverrides: Object.fromEntries(
        Object.entries(MAP_NAME_OVERRIDES).map(([stationId, name]) => [
          stationId,
          { he: name.he, en: name.en, ar: name.ar, ru: name.ru },
        ]),
      ),
      // Junctions are the nodes without a label side: a station id here is never one.
      junctions: Object.entries(NODES)
        .filter(([, node]) => !node.label)
        .map(([id]) => id),
    },
    mapPalette: RAIL_MAP_PALETTE,
    maps: Object.fromEntries(DAY_TYPES.map((dayType) => [dayType, map(buildRailMapModel(dayType))])),
  }
  return `${toJson(data)}\n`
}

/**
 * JSON with two-space indents down to the map's items, each of which (a line's lane, a station's mark) is one line,
 * like any short object or list: readable diffs without a line per coordinate.
 */
const INLINE_WIDTH = 120
const ITEM_DEPTH = 4
const toJson = (value: unknown, depth = 0): string => {
  const compact = JSON.stringify(value)
  if (value === null || typeof value !== "object" || depth >= ITEM_DEPTH || compact.length <= INLINE_WIDTH) return compact
  const pad = "  ".repeat(depth + 1)
  const close = "  ".repeat(depth)
  if (Array.isArray(value)) {
    if (value.length === 0) return "[]"
    // A list of plain values (a corridor's station ids) stays on one line, however long.
    if (value.every((v) => v === null || typeof v !== "object")) return compact
    return `[\n${value.map((v) => pad + toJson(v, depth + 1)).join(",\n")}\n${close}]`
  }
  const entries = Object.entries(value as Record<string, unknown>)
  if (entries.length === 0) return "{}"
  return `{\n${entries.map(([k, v]) => `${pad}${JSON.stringify(k)}: ${toJson(v, depth + 1)}`).join(",\n")}\n${close}}`
}
