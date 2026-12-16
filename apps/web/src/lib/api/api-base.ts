/**
 * Which Better Rail server the timetable search calls.
 *
 * The site calls the production API. A branch preview (`<preview>-web.<account>.workers.dev`) calls the same branch's
 * API preview (`<preview>-api.<account>.workers.dev`) when there is one, so a change that spans both Workers can be
 * tried end to end. Cloudflare only builds an API preview for a branch that touches `apps/api`, and it finishes
 * minutes after the web one, so the sibling is probed first and a branch without one keeps calling production.
 * `RAIL_API_BASE` overrides all of it.
 */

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

/** The API preview deployed from the same branch as the web preview serving `host`; undefined for any other host. */
export function siblingApiOrigin(host: string | null | undefined): string | undefined {
  const match = /^([a-z0-9-]+)-web\.([a-z0-9-]+\.workers\.dev)$/.exec((host ?? "").toLowerCase())
  return match ? `https://${match[1]}-api.${match[2]}` : undefined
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

type Options = { fetcher?: typeof fetch; now?: () => number; override?: string }

/** The rail API base URL for a request that arrived on `host`. */
export async function resolveApiBase(host: string | null | undefined, options: Options = {}): Promise<string> {
  const { fetcher = fetch, now = Date.now, override = OVERRIDE } = options
  if (override) return override

  const sibling = siblingApiOrigin(host)
  if (!sibling) return `${PRODUCTION_ORIGIN}${RAIL_API_PATH}`

  let known = probed.get(sibling)
  if (!known || (!known.alive && now() - known.at >= RECHECK_MISSING_MS)) {
    known = { alive: await isAlive(sibling, fetcher), at: now() }
    probed.set(sibling, known)
  }
  return `${known.alive ? sibling : PRODUCTION_ORIGIN}${RAIL_API_PATH}`
}
