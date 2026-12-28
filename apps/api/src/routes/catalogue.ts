/**
 * catalogue.ts — the railway catalogue the apps keep a copy of (packages/catalogue).
 *
 * Stations, lines and tracks change a few times a year, and an app must not wait
 * for a store release to learn of it. Each app ships the catalogue it was built
 * with, asks for the manifest when it opens, and downloads the parts whose
 * version differs from the one it holds:
 *
 * - GET /catalogue: `{ schemaVersion, parts: { <part>: { version } } }`.
 * - GET /catalogue/:part?v=<version>: the part, as JSON. With the version it is
 *   served under it never changes, so it is cached for good; without, briefly.
 *
 * The parts are `stations`, `lines` (the line catalogue, its service patterns
 * and the retired lines), `statusMap` (the Service Status map as laid out, with
 * the lines it draws: the Android app takes it in place of `lines`), `network`
 * (the tracks) and `serviceLines` (the lines' paths over those tracks). An app
 * takes `network` and `serviceLines` together.
 */
import { Elysia } from "elysia"

import lines from "../../../../packages/catalogue/lines.json"
import manifest from "../../../../packages/catalogue/manifest.json"
import stations from "../../../../packages/catalogue/stations.json"
import statusMap from "../../../../packages/catalogue/status-map.json"
import serviceLines from "../../../../packages/railways/lines.json"
import network from "../../../../packages/railways/network.json"
import { createRateLimiter } from "../utils/rate-limiter"
import { json, rateLimited } from "./helpers"

type PartName = keyof typeof manifest.parts

const content: Record<PartName, unknown> = { stations, lines, statusMap, network, serviceLines }

// Serialized once per isolate: the tracks are half a megabyte.
const bodies = new Map<PartName, string>()
const bodyOf = (part: PartName) => {
  let body = bodies.get(part)
  if (body === undefined) {
    body = JSON.stringify(content[part])
    bodies.set(part, body)
  }
  return body
}

const isPart = (name: string): name is PartName => Object.hasOwn(manifest.parts, name)

const limiter = createRateLimiter(60 * 1000, 60)

export const catalogueRoutes = new Elysia({ prefix: "/catalogue" })
  .get(
    "/",
    (ctx) => {
      ctx.set.headers["cache-control"] = "public, max-age=300"
      return manifest
    },
    { beforeHandle: rateLimited(limiter) },
  )
  .get(
    "/:part",
    (ctx) => {
      const { part } = ctx.params
      if (!isPart(part)) return json(ctx, 404, { error: "Unknown catalogue part" })
      const { version } = manifest.parts[part]
      const etag = `"${version}"`
      const headers = {
        "content-type": "application/json; charset=utf-8",
        etag,
        "cache-control": ctx.query.v === version ? "public, max-age=31536000, immutable" : "public, max-age=300",
      }
      if (ctx.request.headers.get("if-none-match") === etag) return new Response(null, { status: 304, headers })
      return new Response(bodyOf(part), { headers })
    },
    { beforeHandle: rateLimited(limiter) },
  )
