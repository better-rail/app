// Builds the railway catalogue the API serves and the apps bundle, into packages/catalogue. See ../README.md.
// Run from the repository root, after the sources changed: `bun packages/catalogue/scripts/build.ts`
// The API's tests fail while the files are not what this builds (apps/api/test/unit/catalogue.test.ts).
import { createHash } from "node:crypto"
import { readFileSync, writeFileSync } from "node:fs"
import { dirname, join, relative } from "node:path"
import { RAIL_LINES as SERVER_LINES, RETIRED_RAIL_LINES } from "../../../apps/api/src/status/lines"
import { RAIL_LINES } from "../../../apps/mobile/src/data/rail-lines"
import { DAY_TYPES, SERVICE_PATTERNS } from "../../../apps/mobile/src/data/rail-service-patterns"
import { stations } from "../../stations/src/index"
import { buildStatusMapJson } from "./status-map"

/** Raised when a part changes shape in a way an app that only knows the older shape could not read. */
const SCHEMA_VERSION = 1

const root = join(dirname(import.meta.path), "../../..")
// Beside the README, not in a dist folder: the repository ignores those, and these files are committed
const output = join(root, "packages/catalogue")
const railways = join(root, "packages/railways")

/** The built files, by name. */
const files: Record<string, string> = {}
const write = (name: string, content: string) => {
  files[name] = content
  return content
}

/** One entry per line keeps diffs readable. */
const rows = (items: unknown[], indent = "    ") => items.map((item) => `${indent}${JSON.stringify(item)}`).join(",\n")

// --- stations -------------------------------------------------------------------------------------
const stationsJson = write(
  "stations.json",
  `{\n  "stations": [\n${rows(
    stations.map((station) => ({
      id: station.id,
      hebrew: station.hebrew,
      english: station.english,
      russian: station.russian,
      arabic: station.arabic,
      ...(station.shortName ? { shortName: station.shortName } : {}),
      // Photo key: the file name under packages/stations/images without its extension
      ...(station.image ? { image: station.image } : {}),
      alias: station.alias ?? [],
      lat: station.lat,
      lon: station.lon,
    })),
  )}\n  ]\n}\n`,
)

// --- lines ----------------------------------------------------------------------------------------
// The lines' names, colours and corridors (rail-lines.ts), which lines run, call, run through or end short per day
// type (rail-service-patterns.ts), and the lines that are gone with the ones that took over (the server's lines.ts).
// Badge numbers are internal, never shown to riders, so the catalogue doesn't carry them.
const known = new Set<string>(RAIL_LINES.map((line) => line.id))
const serverIds = SERVER_LINES.map((line) => line.id)
if (serverIds.join() !== RAIL_LINES.map((line) => line.id).join()) {
  throw new Error(`rail-lines.ts and the server's lines.ts list different lines: ${[...known]} / ${serverIds}`)
}
for (const line of RAIL_LINES) {
  for (const hex of [line.color, line.textColor]) {
    if (!/^#[0-9A-F]{6}$/i.test(hex)) throw new Error(`rail-lines.ts: line ${line.id} has the colour ${hex}`)
  }
  const server = SERVER_LINES.find((other) => other.id === line.id)
  if (server?.stationIds.join() !== line.stationIds.join()) {
    throw new Error(`rail-lines.ts and the server's lines.ts disagree on line ${line.id}'s stations`)
  }
}
if (DAY_TYPES.join() !== "weekday,weekend,night") throw new Error(`rail-service-patterns.ts: the day types are now ${DAY_TYPES}`)
for (const dayType of DAY_TYPES) {
  const unknown = SERVICE_PATTERNS[dayType].lines.filter((id) => !known.has(id))
  if (unknown.length) throw new Error(`rail-service-patterns.ts: ${dayType} runs lines the catalogue lacks: ${unknown}`)
}
for (const [retired, successors] of Object.entries(RETIRED_RAIL_LINES)) {
  if (known.has(retired)) throw new Error(`lines.ts: line ${retired} is both in the catalogue and retired`)
  const unknown = successors.filter((id) => !known.has(id))
  if (unknown.length) throw new Error(`lines.ts: retired line ${retired} is replaced by lines the catalogue lacks: ${unknown}`)
}

const pattern = (dayType: (typeof DAY_TYPES)[number]) => {
  const { lines, irregular, terminals, skipped } = SERVICE_PATTERNS[dayType]
  const pairs = (list: { lineId: string; stationId: string }[]) => (list.length ? `[\n${rows(list, "        ")}\n      ]` : "[]")
  return [
    `    ${JSON.stringify(dayType)}: {`,
    `      "lines": ${JSON.stringify(lines)},`,
    `      "irregular": ${pairs(irregular)},`,
    `      "terminals": ${pairs(terminals)},`,
    `      "skipped": ${pairs(skipped)}`,
    "    }",
  ].join("\n")
}

const linesJson = write(
  "lines.json",
  [
    "{",
    '  "lines": [',
    rows(
      RAIL_LINES.map((line) => ({
        id: line.id,
        color: line.color,
        textColor: line.textColor,
        name: { he: line.name.he, en: line.name.en, ru: line.name.ru, ar: line.name.ar },
        stationIds: line.stationIds,
      })),
    ),
    "  ],",
    '  "patterns": {',
    DAY_TYPES.map(pattern).join(",\n"),
    "  },",
    `  "retired": ${JSON.stringify(RETIRED_RAIL_LINES)}`,
    "}",
    "",
  ].join("\n"),
)

// --- status map -----------------------------------------------------------------------------------
// The Service Status map as laid out per day type, with the lines it draws: what the Android app reads.
const statusMapJson = write("status-map.json", buildStatusMapJson())

// --- tracks ---------------------------------------------------------------------------------------
// packages/railways' network.json and lines.json (the service lines' paths over that network) are parts as they are.
const networkJson = readFileSync(join(railways, "network.json"), "utf8")
const serviceLinesJson = readFileSync(join(railways, "lines.json"), "utf8")
const network = JSON.parse(networkJson) as { timestamp: string }
const serviceLines = JSON.parse(serviceLinesJson) as { network: string; lines: { id: string }[] }
if (serviceLines.network !== network.timestamp) {
  throw new Error("packages/railways: lines.json was built for another network.json; run build-lines.ts")
}
if (serviceLines.lines.map((line) => line.id).join() !== [...known].join()) {
  throw new Error("packages/railways: lines.json lists other lines than the catalogue; run build-lines.ts")
}

// --- manifest -------------------------------------------------------------------------------------
// A part's version is a hash of its content: an app downloads a part when the version it holds differs.
const version = (content: string) => createHash("sha256").update(content).digest("hex").slice(0, 16)
write(
  "manifest.json",
  `${JSON.stringify(
    {
      schemaVersion: SCHEMA_VERSION,
      parts: {
        stations: { version: version(stationsJson) },
        lines: { version: version(linesJson) },
        statusMap: { version: version(statusMapJson) },
        network: { version: version(networkJson) },
        serviceLines: { version: version(serviceLinesJson) },
      },
    },
    null,
    2,
  )}\n`,
)

/** What packages/catalogue holds when it is up to date. */
export const catalogueFiles: Readonly<Record<string, string>> = files

if (import.meta.main) {
  for (const [name, content] of Object.entries(files)) {
    writeFileSync(join(output, name), content)
    console.log(`wrote ${relative(root, join(output, name))}`)
  }
}
