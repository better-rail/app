import { deleteShared, readShared, writeShared } from "./edge-cache"

/**
 * snapshot-cache.ts — a derived snapshot recomputed at most every `maxAgeMs`, for the routes many riders read at once.
 *
 * Each isolate keeps the promise of its last one, so a burst collapses onto one derivation. A data centre runs many
 * isolates though, and a rider's next request often lands on another: measured in December 2026 (from Vienna), two
 * requests for the service status five seconds apart were each derived, 0.4–1.2 seconds a time. Asked with `shared`, an isolate
 * without a snapshot of its own first takes the one another isolate put in the data centre's cache (edge-cache.ts),
 * and puts there the one it derives.
 *
 * A snapshot is judged by its own `generatedAt` wherever it came from, so a shared one is never served for longer
 * than the isolate that derived it would serve it.
 */

type Snapshot = { generatedAt: string }

type Entry<T> = { promise: Promise<T | null>; expiresAt: number }

export type SnapshotOptions = {
  /** Also read and write the data centre's cache. For the routes: a watcher or a recorder derives its own. */
  shared?: boolean
}

/** `name` is the snapshots' key in the data centre's cache, `derive` makes the one of `id`; null (nothing to derive from) is never shared. */
export const createSnapshotCache = <T extends Snapshot>(
  name: string,
  maxAgeMs: number,
  derive: (id: string) => Promise<T | null>,
) => {
  const entries = new Map<string, Entry<T>>()
  /** Every id asked for with `shared`, for `clear`. */
  const sharedIds = new Set<string>()
  const keyOf = (id: string) => `${name}/${id}`

  const load = async (id: string, entry: Entry<T>, shared: boolean): Promise<T | null> => {
    if (!shared) return derive(id)

    sharedIds.add(id)
    const stored = await readShared<T>(keyOf(id))
    const expiresAt = stored ? Date.parse(stored.generatedAt) + maxAgeMs : Number.NaN
    if (stored && expiresAt > Date.now()) {
      // It was derived a while ago: this isolate keeps it only for what is left of its time.
      entry.expiresAt = Math.min(entry.expiresAt, expiresAt)
      return stored
    }

    const snapshot = await derive(id)
    if (snapshot) await writeShared(keyOf(id), snapshot, Math.ceil(maxAgeMs / 1000))
    return snapshot
  }

  return {
    get: (id: string, { shared = false }: SnapshotOptions = {}): Promise<T | null> => {
      const now = Date.now()
      const cached = entries.get(id)
      if (cached && cached.expiresAt > now) return cached.promise

      const entry = { expiresAt: now + maxAgeMs } as Entry<T>
      entry.promise = load(id, entry, shared)
      // Don't cache failures.
      entry.promise.catch(() => {
        if (entries.get(id) === entry) entries.delete(id)
      })
      entries.set(id, entry)
      return entry.promise
    },

    /** Tests: start as a new isolate, and with `shared` as a data centre that has none of its snapshots either. */
    clear: async ({ shared = true }: SnapshotOptions = {}) => {
      entries.clear()
      if (!shared) return
      const ids = [...sharedIds]
      sharedIds.clear()
      await Promise.all(ids.map((id) => deleteShared(keyOf(id))))
    },
  }
}
