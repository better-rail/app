// Builds packages/railways/lines.json: the service lines of the catalogue as paths over network.json's tracks,
// with the lane each takes where lines share a track. See ../README.md.
// Run from the repository root, after build-network.py: `bun packages/railways/scripts/build-lines.ts`
import { readFileSync, writeFileSync } from "node:fs"
import { dirname, join } from "node:path"
import { RAIL_LINES } from "../../../apps/mobile/src/data/rail-lines"
import { LANE_RANK } from "../../../apps/mobile/src/data/rail-map-layout"

type Network = {
  timestamp: string
  stations: Record<string, number>
  vertices: [number, number][]
  edges: { from: number; to: number; length: number; coordinates: [number, number][] }[]
}

/** One edge of the network as a line runs it: `reversed` is against the edge's stored direction; `leg` counts its stops. */
type Step = { edge: number; reversed: boolean; leg: number }

const directory = join(dirname(import.meta.path), "..")
const network: Network = JSON.parse(readFileSync(join(directory, "network.json"), "utf8"))

const connections: { node: number; edge: number }[][] = network.vertices.map(() => [])
network.edges.forEach((edge, index) => {
  connections[edge.from].push({ node: edge.to, edge: index })
  connections[edge.to].push({ node: edge.from, edge: index })
})

/**
 * A track another line already runs costs this much of its length, so lines along one corridor gather on one of
 * its parallel tracks instead of each taking the one a few meters shorter for its own stops. Small enough that no
 * line leaves its corridor for another.
 */
const SHARED_TRACK_COST = 0.85
/** A there-and-back this short is a crossover reached past a platform, not a train turning around. */
const MAX_SPUR_METERS = 1500

/** The cheapest track between two vertices, as steps. */
function route(from: number, to: number, cost: (edge: number) => number): Step[] | null {
  const distances = new Float64Array(network.vertices.length).fill(Infinity)
  const via = new Int32Array(network.vertices.length).fill(-1)
  const previous = new Int32Array(network.vertices.length).fill(-1)
  const done = new Uint8Array(network.vertices.length)
  distances[from] = 0
  // The network is small (under a thousand vertices): a linear scan for the nearest open vertex is enough
  for (;;) {
    let node = -1
    for (let i = 0; i < distances.length; i++) {
      if (!done[i] && distances[i] < Infinity && (node < 0 || distances[i] < distances[node])) node = i
    }
    if (node < 0 || node === to) break
    done[node] = 1
    for (const connection of connections[node]) {
      const next = distances[node] + cost(connection.edge)
      if (next < distances[connection.node]) {
        distances[connection.node] = next
        previous[connection.node] = node
        via[connection.node] = connection.edge
      }
    }
  }
  if (distances[to] === Infinity) return null
  const steps: Step[] = []
  for (let node = to; node !== from; node = previous[node]) {
    steps.push({ edge: via[node], reversed: network.edges[via[node]].from === node, leg: 0 })
  }
  return steps.reverse()
}

/** Drops short there-and-backs: the same tracks run one way and straight back. A long one is a train turning around, and stays. */
function withoutSpurs(steps: Step[]): Step[] {
  const kept = [...steps]
  for (let turn = 0; turn + 1 < kept.length; turn++) {
    // The spur's far end is between `turn` and the step after it; it reaches back as far as the two sides mirror
    let depth = 0
    let length = 0
    while (
      turn - depth >= 0 &&
      turn + 1 + depth < kept.length &&
      kept[turn - depth].edge === kept[turn + 1 + depth].edge &&
      kept[turn - depth].reversed !== kept[turn + 1 + depth].reversed
    ) {
      length += network.edges[kept[turn - depth].edge].length
      depth++
    }
    if (depth === 0 || length > MAX_SPUR_METERS) continue
    kept.splice(turn - depth + 1, depth * 2)
    turn = Math.max(-1, turn - depth - 1)
  }
  return kept
}

const lines = RAIL_LINES.map((line) => ({
  ...line,
  steps: [] as Step[],
  stops: line.stationIds.filter((id) => network.stations[id] !== undefined),
  missing: line.stationIds.filter((id) => network.stations[id] === undefined),
}))

/** Every line through its stations, each taking shared tracks where the others (as last routed) run. */
function routeLines(): boolean {
  let changed = false
  for (const line of lines) {
    const others = new Set<number>()
    for (const other of lines) if (other !== line) for (const step of other.steps) others.add(step.edge)
    const cost = (edge: number) => network.edges[edge].length * (others.has(edge) ? SHARED_TRACK_COST : 1)

    const stops = line.stops
    let steps: Step[] = []
    for (let i = 1; i < stops.length; i++) {
      const leg = route(network.stations[stops[i - 1]], network.stations[stops[i]], cost)
      if (!leg) throw new Error(`Line ${line.id}: no track between ${stops[i - 1]} and ${stops[i]}`)
      steps.push(...leg.map((step) => ({ ...step, leg: i - 1 })))
    }
    steps = withoutSpurs(steps)
    if (steps.length !== line.steps.length || steps.some((s, i) => s.edge !== line.steps[i].edge)) changed = true
    line.steps = steps
  }
  return changed
}

for (let pass = 0; pass < 8 && routeLines(); pass++);

// ---------------------------------------------------------------------------
// Lanes
// ---------------------------------------------------------------------------
// Where lines share a track they run side by side, centered on it, in the order of the Service Status map's lanes
// (LANE_RANK: west to east going away from Nahariya), so every line joins and leaves at the edge of its bundle. Lines
// of one rank share a lane (5 and 25, which share a colour). Sides need a direction to be told by: each track takes
// the travel direction of the first line on it, and lines are first turned to run the way the lines before them do,
// so two lines keep their sides along everything they share.

/**
 * Where a line's lane differs from LANE_RANK, between the listed stops; these follow the map's own overrides. The
 * Sharon loop leaves the coast on the east; line 5 turns east for Bet Shemesh, and crosses over at Lod Ganei Aviv:
 * crossing at Lod itself, where the Ashkelon lines leave the other way, makes a knot; line 7 runs south of line 1,
 * which turns north for Modi'in; and line 10 stays inside that fork.
 */
const RANK_OVERRIDES: { lineId: string; stops: string[]; rank: number }[] = [
  { lineId: "6", stops: ["3500", "2940"], rank: 100 },
  { lineId: "5", stops: ["5010", "6300"], rank: 2.5 },
  { lineId: "7", stops: ["8600", "680"], rank: 2.5 },
  { lineId: "10", stops: ["400", "300"], rank: 2.9 },
]

function rank(line: (typeof lines)[number], step: Step): number {
  const [from, to] = [line.stops[step.leg], line.stops[step.leg + 1]]
  const override = RANK_OVERRIDES.find(
    (o) => o.lineId === line.id && o.stops.includes(from) && o.stops.indexOf(to) === o.stops.indexOf(from) + 1,
  )
  return override?.rank ?? LANE_RANK[line.id]
}

/** The ranks of the lines on each edge, in order: each is a lane. */
const lanesOnEdge = new Map<number, number[]>()
for (const line of lines) {
  for (const step of line.steps) {
    const ranks = lanesOnEdge.get(step.edge) ?? []
    if (!ranks.includes(rank(line, step))) ranks.push(rank(line, step))
    lanesOnEdge.set(step.edge, ranks)
  }
}
for (const ranks of lanesOnEdge.values()) ranks.sort((a, b) => a - b)

/** +1: sides are told facing the edge's stored direction; -1: facing against it. */
const facing = new Map<number, 1 | -1>()
for (const line of lines) {
  let agree = 0
  let disagree = 0
  for (const step of line.steps) {
    const known = facing.get(step.edge)
    if (known === undefined) continue
    if (known === (step.reversed ? -1 : 1)) agree += network.edges[step.edge].length
    else disagree += network.edges[step.edge].length
  }
  const turned = disagree > agree
  for (const step of line.steps) {
    if (!facing.has(step.edge)) facing.set(step.edge, (step.reversed ? -1 : 1) * (turned ? -1 : 1) === 1 ? 1 : -1)
  }
}

/**
 * The line's place across a track, in half lanes to the left of its own travel direction: 0 is on the track, ±2 a
 * whole lane to either side.
 */
function halfLanes(line: (typeof lines)[number], step: Step): number {
  const ranks = lanesOnEdge.get(step.edge)!
  const position = 2 * ranks.indexOf(rank(line, step)) - (ranks.length - 1)
  const travel = step.reversed ? -1 : 1
  return position * facing.get(step.edge)! * travel
}

const output = {
  source: "OpenStreetMap contributors / Geofabrik",
  license: "ODbL-1.0",
  // The edges are network.json's of this timestamp: the two files are built, and copied, together
  network: network.timestamp,
  lines: lines.map((line) => ({
    id: line.id,
    color: line.color,
    stations: line.stops,
    // [edge, reversed (0/1), half lanes] for every edge along the line
    path: line.steps.flatMap((step) => [step.edge, step.reversed ? 1 : 0, halfLanes(line, step)]),
  })),
}

const body = output.lines.map((line) => `    ${JSON.stringify(line)}`).join(",\n")
const { lines: _, ...head } = output
writeFileSync(
  join(directory, "lines.json"),
  `${JSON.stringify(head).slice(0, -1)},"lines":[\n${body}\n]}\n`.replace(/^\{/, "{\n  ").replace(/,"lines"/, ',\n  "lines"'),
)

for (const line of lines) {
  const meters = line.steps.reduce((sum, step) => sum + network.edges[step.edge].length, 0)
  const widest = Math.max(...line.steps.map((step) => lanesOnEdge.get(step.edge)!.length))
  const missing = line.missing.length ? `; not on the network: ${line.missing.join(", ")}` : ""
  console.log(
    `${line.id.padStart(2)} ${line.name.en}: ${line.steps.length} edges, ${(meters / 1000).toFixed(1)} km, up to ${widest} abreast${missing}`,
  )
}
