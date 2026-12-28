// The railway catalogue the apps download (routes/catalogue.ts).
import { SELF } from "cloudflare:test"
import { describe, expect, it } from "vitest"

const api = "https://api.test/api/v1"

type Manifest = { schemaVersion: number; parts: Record<string, { version: string }> }

describe("catalogue", () => {
  it("lists the parts with their versions", async () => {
    const response = await SELF.fetch(`${api}/catalogue`)
    expect(response.status).toBe(200)
    expect(response.headers.get("cache-control")).toBe("public, max-age=300")
    const manifest = (await response.json()) as Manifest
    expect(manifest.schemaVersion).toBe(1)
    expect(Object.keys(manifest.parts).sort()).toEqual(["lines", "network", "serviceLines", "stations", "statusMap"])
    for (const part of Object.values(manifest.parts)) expect(part.version).toMatch(/^[0-9a-f]{16}$/)
  })

  it("serves each part, for good under its version", async () => {
    const manifest = (await (await SELF.fetch(`${api}/catalogue`)).json()) as Manifest
    const { version } = manifest.parts.lines

    const pinned = await SELF.fetch(`${api}/catalogue/lines?v=${version}`)
    expect(pinned.status).toBe(200)
    expect(pinned.headers.get("content-type")).toContain("application/json")
    expect(pinned.headers.get("etag")).toBe(`"${version}"`)
    expect(pinned.headers.get("cache-control")).toBe("public, max-age=31536000, immutable")
    const lines = (await pinned.json()) as { lines: { id: string }[]; patterns: Record<string, unknown>; retired: object }
    expect(lines.lines.length).toBeGreaterThan(10)
    expect(Object.keys(lines.patterns)).toEqual(["weekday", "weekend", "night"])
    expect(lines.retired).toEqual({})

    // Without the version, or under an old one, the answer may change with the next deploy.
    for (const url of [`${api}/catalogue/lines`, `${api}/catalogue/lines?v=0000000000000000`]) {
      expect((await SELF.fetch(url)).headers.get("cache-control")).toBe("public, max-age=300")
    }

    const stations = (await (await SELF.fetch(`${api}/catalogue/stations`)).json()) as { stations: { id: string }[] }
    expect(stations.stations.some((station) => station.id === "3700")).toBe(true)

    // The map draws the lines the catalogue lists.
    const statusMap = (await (await SELF.fetch(`${api}/catalogue/statusMap`)).json()) as {
      lines: { id: string }[]
      maps: Record<string, { lines: { lineId: string }[] }>
    }
    expect(statusMap.lines.map((line) => line.id)).toEqual(lines.lines.map((line) => line.id))
    expect(Object.keys(statusMap.maps)).toEqual(["weekday", "weekend", "night"])

    // The tracks and the lines over them go together.
    const network = (await (await SELF.fetch(`${api}/catalogue/network`)).json()) as { timestamp: string }
    const serviceLines = (await (await SELF.fetch(`${api}/catalogue/serviceLines`)).json()) as { network: string }
    expect(serviceLines.network).toBe(network.timestamp)
  })

  it("answers 304 to a copy that is current and 404 to a part it does not have", async () => {
    const manifest = (await (await SELF.fetch(`${api}/catalogue`)).json()) as Manifest
    const current = await SELF.fetch(`${api}/catalogue/stations`, {
      headers: { "if-none-match": `"${manifest.parts.stations.version}"` },
    })
    expect(current.status).toBe(304)
    expect(await current.text()).toBe("")

    const unknown = await SELF.fetch(`${api}/catalogue/timetable`)
    expect(unknown.status).toBe(404)
    // Not a property of the manifest's prototype either.
    expect((await SELF.fetch(`${api}/catalogue/constructor`)).status).toBe(404)
  })
})
