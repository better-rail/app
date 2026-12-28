import { logNames, logger } from "../logs"

// JSON shared by a data centre's isolates over the Cache API. Callers must work without it: it may drop a value at any
// time, does nothing on workers.dev (Previews) and is missing in Bun (the unit tests).

const urlOf = (key: string) => `https://api.better-rail.co.il/__cache/${key}`

export const edgeCache = (): Cache | undefined => (globalThis as { caches?: { default?: Cache } }).caches?.default

export const readShared = async <T>(key: string): Promise<T | undefined> => {
  try {
    const hit = await edgeCache()?.match(urlOf(key))
    return hit ? ((await hit.json()) as T) : undefined
  } catch (error) {
    logger.warn(logNames.edgeCache.failed, { error, key })
    return undefined
  }
}

export const writeShared = async (key: string, value: unknown, maxAgeSeconds: number) => {
  try {
    const headers = { "Content-Type": "application/json", "Cache-Control": `max-age=${maxAgeSeconds}` }
    await edgeCache()?.put(urlOf(key), new Response(JSON.stringify(value), { headers }))
  } catch (error) {
    logger.warn(logNames.edgeCache.failed, { error, key })
  }
}

export const deleteShared = async (key: string) => {
  try {
    await edgeCache()?.delete(urlOf(key))
  } catch (error) {
    logger.warn(logNames.edgeCache.failed, { error, key })
  }
}
