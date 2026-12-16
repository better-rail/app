/**
 * Which Better Rail server the timetable search calls.
 *
 * The site calls the production API. A branch preview (`<preview>-web.<account>.workers.dev`) calls the same branch's
 * API preview (`<preview>-api.<account>.workers.dev`) when there is one, so a change that spans both Workers can be
 * tried end to end. Cloudflare only builds an API preview for a branch that touches `apps/api`, and it finishes
 * minutes after the web one, so the sibling is probed first and a branch without one keeps calling production.
 * `RAIL_API_BASE` overrides all of it.
 *
 * A preview is also served under one URL per deployment (`<deployment id>-web.<account>.workers.dev`), whose name says
 * nothing about the branch. The build knows the branch, so the API preview is looked up by that name first.
 */

// Stamped by vite.config.ts on a Workers Builds preview build: the branch being built.
declare const __PREVIEW_BRANCH__: string | undefined
const BUILD_BRANCH = typeof __PREVIEW_BRANCH__ === "string" ? __PREVIEW_BRANCH__ : ""

const PRODUCTION_ORIGIN = "https://api.better-rail.co.il"
const RAIL_API_PATH = "/api/v1/rail-api"
const OVERRIDE = process.env.RAIL_API_BASE

const PROBE_TIMEOUT_MS = 3_000
/** How long a missing API preview stays missing before it is looked for again (its build may still be running). */
const RECHECK_MISSING_MS = 60_000

/**
 * What the probes found, per API preview origin. Only settled answers are kept: a promise made while serving one
 * request cannot be awaited by another on Workers.
 */
const probed = new Map<string, { alive: boolean; at: number }>()

/** The name Cloudflare gives the Preview of a branch: wrangler's own rule, `feat/Night-Trains` → `feat-night-trains`. */
export function previewNameFor(branch: string): string {
  return branch
    .replace(/[^a-zA-Z0-9-]/g, "-")
    .replace(/-+/g, "-")
    .replace(/^-+|-+$/g, "")
    .toLowerCase()
}

/**
 * Where the API preview of the web preview serving `host` may be, likeliest first: under the name of the branch this
 * build was made from, then under the name in the host itself (a preview deployed by hand has no build branch).
 * Empty for any host that is not a web preview.
 */
export function apiPreviewOrigins(host: string | null | undefined, branch = BUILD_BRANCH): string[] {
  const match = /^([a-z0-9-]+)-web\.([a-z0-9-]+\.workers\.dev)$/.exec((host ?? "").toLowerCase())
  if (!match) return []
  const names = [previewNameFor(branch), match[1]].filter(Boolean)
  return [...new Set(names)].map((name) => `https://${name}-api.${match[2]}`)
}

/** Whether a Better Rail API answers there. A host with no Worker behind it answers too, with Cloudflare's error page. */
async function isAlive(origin: string, fetcher: typeof fetch): Promise<boolean> {
  try {
    const response = await fetcher(`${origin}/isAlive`, { signal: AbortSignal.timeout(PROBE_TIMEOUT_MS) })
    return response.ok && (await response.text()).startsWith("App is ready")
  } catch {
    return false
  }
}

type Options = { fetcher?: typeof fetch; now?: () => number; override?: string; branch?: string }

/** The rail API base URL for a request that arrived on `host`. */
export async function resolveApiBase(host: string | null | undefined, options: Options = {}): Promise<string> {
  const { fetcher = fetch, now = Date.now, override = OVERRIDE, branch = BUILD_BRANCH } = options
  if (override) return override

  for (const origin of apiPreviewOrigins(host, branch)) {
    let known = probed.get(origin)
    if (!known || (!known.alive && now() - known.at >= RECHECK_MISSING_MS)) {
      known = { alive: await isAlive(origin, fetcher), at: now() }
      probed.set(origin, known)
    }
    if (known.alive) return `${origin}${RAIL_API_PATH}`
  }
  return `${PRODUCTION_ORIGIN}${RAIL_API_PATH}`
}
