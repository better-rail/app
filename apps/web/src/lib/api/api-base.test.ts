import { describe, expect, test } from "bun:test"
import { resolveApiBase, siblingApiOrigin } from "./api-base"

const PRODUCTION = "https://api.better-rail.co.il/api/v1/rail-api"

/** A fetch that answers `/isAlive` the way `respond` says and counts how often it was asked. */
function probe(respond: () => Response | Promise<Response>) {
  const calls: string[] = []
  const fetcher = (async (input: RequestInfo | URL) => {
    calls.push(String(input))
    return respond()
  }) as typeof fetch
  return { calls, fetcher }
}

const alive = () => new Response("App is ready! 🚂")

describe("siblingApiOrigin", () => {
  test("maps a web preview host to the same branch's API preview", () => {
    expect(siblingApiOrigin("status-screen-web.better-rail.workers.dev")).toBe(
      "https://status-screen-api.better-rail.workers.dev",
    )
    expect(siblingApiOrigin("Fix-Web-Header-web.better-rail.workers.dev")).toBe(
      "https://fix-web-header-api.better-rail.workers.dev",
    )
  })

  test("leaves every other host alone", () => {
    expect(siblingApiOrigin("better-rail.co.il")).toBeUndefined()
    expect(siblingApiOrigin("www.better-rail.co.il")).toBeUndefined()
    expect(siblingApiOrigin("web.better-rail.workers.dev")).toBeUndefined()
    expect(siblingApiOrigin("branch-web.better-rail.workers.dev.evil.example")).toBeUndefined()
    expect(siblingApiOrigin("localhost:3000")).toBeUndefined()
    expect(siblingApiOrigin(undefined)).toBeUndefined()
  })
})

describe("resolveApiBase", () => {
  test("production hosts call the production API without probing", async () => {
    const { calls, fetcher } = probe(alive)
    expect(await resolveApiBase("better-rail.co.il", { fetcher, override: "" })).toBe(PRODUCTION)
    expect(calls).toEqual([])
  })

  test("a preview calls its branch's API preview once that answers, and asks only once", async () => {
    const { calls, fetcher } = probe(alive)
    const host = "with-api-web.better-rail.workers.dev"
    const base = "https://with-api-api.better-rail.workers.dev/api/v1/rail-api"

    expect(await resolveApiBase(host, { fetcher, override: "" })).toBe(base)
    expect(await resolveApiBase(host, { fetcher, override: "" })).toBe(base)
    expect(calls).toEqual(["https://with-api-api.better-rail.workers.dev/isAlive"])
  })

  test("a preview without an API preview calls production, and looks again a minute later", async () => {
    const host = "web-only-web.better-rail.workers.dev"
    let time = 1_000_000
    const now = () => time

    const missing = probe(() => new Response("error code: 1042", { status: 404 }))
    expect(await resolveApiBase(host, { fetcher: missing.fetcher, now, override: "" })).toBe(PRODUCTION)
    time += 30_000
    expect(await resolveApiBase(host, { fetcher: missing.fetcher, now, override: "" })).toBe(PRODUCTION)
    expect(missing.calls).toHaveLength(1)

    time += 30_000
    const deployed = probe(alive)
    expect(await resolveApiBase(host, { fetcher: deployed.fetcher, now, override: "" })).toBe(
      "https://web-only-api.better-rail.workers.dev/api/v1/rail-api",
    )
  })

  test("a page that merely answers 200 there is not taken for the API", async () => {
    const { fetcher } = probe(() => new Response("<html>Preview URLs are disabled</html>"))
    expect(await resolveApiBase("info-page-web.better-rail.workers.dev", { fetcher, override: "" })).toBe(PRODUCTION)
  })

  test("a probe that fails outright falls back to production", async () => {
    const { fetcher } = probe(() => Promise.reject(new Error("network")))
    expect(await resolveApiBase("unreachable-web.better-rail.workers.dev", { fetcher, override: "" })).toBe(PRODUCTION)
  })

  test("RAIL_API_BASE wins over everything", async () => {
    const { calls, fetcher } = probe(alive)
    const override = "http://localhost:8787/api/v1/rail-api"
    expect(await resolveApiBase("override-web.better-rail.workers.dev", { fetcher, override })).toBe(override)
    expect(calls).toEqual([])
  })
})
