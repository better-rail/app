import { describe, expect, test } from "bun:test"
import { readFileSync } from "node:fs"
import { join } from "node:path"

import { catalogueFiles } from "../../../../packages/catalogue/scripts/build"

const root = join(import.meta.dir, "../../../..")
const read = (path: string) => readFileSync(join(root, path), "utf8")

// The catalogue is committed as built, and the apps ship copies of it with the manifest of their versions. A copy that
// is behind its manifest would look current to the app, which then never downloads the part.
describe("the railway catalogue", () => {
  test("packages/catalogue is what its sources build: run `bun packages/catalogue/scripts/build.ts`", () => {
    for (const [name, content] of Object.entries(catalogueFiles)) {
      expect(read(`packages/catalogue/${name}`) === content, name).toBe(true)
    }
  })

  test("the iOS app ships the catalogue as built: run `bun apps/ios/scripts/generate.ts`", () => {
    const kit = "apps/ios/Packages/BetterRailKit/Sources"
    for (const [source, copy] of [
      ["packages/catalogue/stations.json", `${kit}/BetterRailKit/Resources/stations.json`],
      ["packages/catalogue/lines.json", `${kit}/BetterRailKit/Resources/lines.json`],
      ["packages/catalogue/manifest.json", `${kit}/BetterRailKit/Resources/catalogue-manifest.json`],
      ["packages/railways/network.json", `${kit}/BetterRailTracks/Resources/railway-network.json`],
      ["packages/railways/lines.json", `${kit}/BetterRailTracks/Resources/service-lines.json`],
    ]) {
      expect(read(copy) === read(source), copy).toBe(true)
    }
  })

  test("the Android app ships the stations and the status map as built: run `bun apps/android/scripts/generate.ts`", () => {
    const assets = "apps/android/app/src/main/assets"
    expect(read(`${assets}/catalogue-manifest.json`)).toBe(read("packages/catalogue/manifest.json"))
    expect(read(`${assets}/rail-lines.json`) === catalogueFiles["status-map.json"], "rail-lines.json").toBe(true)
    // Its own list has each photo's file name and no longitude; the rest is the catalogue's
    const shipped = JSON.parse(read(`${assets}/stations.json`)) as Record<string, unknown>[]
    const built = JSON.parse(catalogueFiles["stations.json"]!) as { stations: Record<string, unknown>[] }
    const comparable = ({ image: _image, lon: _lon, ...rest }: Record<string, unknown>) => rest
    expect(shipped.map(comparable)).toEqual(built.stations.map(comparable))
  })
})
