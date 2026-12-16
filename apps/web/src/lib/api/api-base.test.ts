import { describe, expect, test } from "bun:test"
import { apiPreviewOrigins, previewNameFor, resolveApiBase } from "./api-base"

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

describe("previewNameFor", () => {
  test("names a branch the way Cloudflare names its Preview", () => {
    expect(previewNameFor("night-savidor-routes")).toBe("night-savidor-routes")
    expect(previewNameFor("claude/service-status-screen-8edb88")).toBe("claude-service-status-screen-8edb88")
    expect(previewNameFor("Fix/Web__Header.")).toBe("fix-web-header")
    expect(previewNameFor("")).toBe("")
  })
})

describe("apiPreviewOrigins", () => {
  test("maps a web preview host to the same branch's API preview", () => {
    expect(apiPreviewOrigins("status-screen-web.better-rail.workers.dev", "")).toEqual([
      "https://status-screen-api.better-rail.workers.dev",
    ])
    expect(apiPreviewOrigins("Fix-Web-Header-web.better-rail.workers.dev", "")).toEqual([
      "https://fix-web-header-api.better-rail.workers.dev",
    ])
  })

  test("looks under the build's branch first, since a deployment URL does not name it", () => {
    expect(apiPreviewOrigins("563ec91e-web.better-rail.workers.dev", "night-savidor-routes")).toEqual([
      "https://night-savidor-routes-api.better-rail.workers.dev",
      "https://563ec91e-api.better-rail.workers.dev",
    ])
  })

  test("asks once when the host already names the branch", () => {
    expect(apiPreviewOrigins("feat-night-trains-web.better-rail.workers.dev", "feat/night-trains")).toEqual([
      "https://feat-night-trains-api.better-rail.workers.dev",
    ])
  })

  test("leaves every other host alone, whatever the branch", () => {
    for (const branch of ["", "night-savidor-routes"]) {
      expect(apiPreviewOrigins("better-rail.co.il", branch)).toEqual([])
      expect(apiPreviewOrigins("www.better-rail.co.il", branch)).toEqual([])
      expect(apiPreviewOrigins("web.better-rail.workers.dev", branch)).toEqual([])
      expect(apiPreviewOrigins("branch-web.better-rail.workers.dev.evil.example", branch)).toEqual([])
      expect(apiPreviewOrigins("localhost:3000", branch)).toEqual([])
      expect(apiPreviewOrigins(undefined, branch)).toEqual([])
    }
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

  test("a deployment URL calls the API preview of the branch it was built from", async () => {
    const { calls, fetcher } = probe(alive)
    const options = { fetcher, override: "", branch: "deploy/url-branch" }

    expect(await resolveApiBase("0a1b2c3d-web.better-rail.workers.dev", options)).toBe(
      "https://deploy-url-branch-api.better-rail.workers.dev/api/v1/rail-api",
    )
    expect(calls).toEqual(["https://deploy-url-branch-api.better-rail.workers.dev/isAlive"])
  })

  test("a deployment URL of a branch without an API preview tries both names, then calls production", async () => {
    const { calls, fetcher } = probe(() => new Response("error code: 1042", { status: 404 }))
    const options = { fetcher, override: "", branch: "web-only-change" }

    expect(await resolveApiBase("4d5e6f70-web.better-rail.workers.dev", options)).toBe(PRODUCTION)
    expect(calls).toEqual([
      "https://web-only-change-api.better-rail.workers.dev/isAlive",
      "https://4d5e6f70-api.better-rail.workers.dev/isAlive",
    ])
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
