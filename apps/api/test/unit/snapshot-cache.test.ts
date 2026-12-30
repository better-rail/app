import { afterEach, beforeEach, expect, mock, setSystemTime, test } from "bun:test"

import { createSnapshotCache } from "../../src/utils/snapshot-cache"

type Board = { generatedAt: string; stationId: string }

const MAX_AGE_MS = 10_000
const START = Date.parse("2026-12-30T08:00:00Z")

/** An in-memory stand-in for a data centre's cache. */
const memoryCache = () => {
  const store = new Map<string, Response>()
  return {
    store,
    cache: {
      match: async (key: string) => store.get(key)?.clone(),
      put: async (key: string, response: Response) => void store.set(key, response),
      delete: async (key: string) => store.delete(key),
    } as unknown as Cache,
  }
}

const realCaches = (globalThis as any).caches
let dataCentre: ReturnType<typeof memoryCache>

/** One isolate's cache, and how many boards it derived. */
const isolate = () => {
  const derive = mock(async (stationId: string): Promise<Board | null> => ({
    generatedAt: new Date().toISOString(),
    stationId,
  }))
  return { derive, cache: createSnapshotCache<Board>("boards", MAX_AGE_MS, derive) }
}

const after = (ms: number) => setSystemTime(new Date(START + ms))

beforeEach(() => {
  dataCentre = memoryCache()
  ;(globalThis as any).caches = { default: dataCentre.cache }
  after(0)
})

afterEach(() => {
  ;(globalThis as any).caches = realCaches
  setSystemTime()
})

test("an isolate derives a snapshot once while it is fresh", async () => {
  const { cache, derive } = isolate()
  const first = await cache.get("3700", { shared: true })
  after(9_000)
  expect(await cache.get("3700", { shared: true })).toEqual(first)
  expect(derive).toHaveBeenCalledTimes(1)

  after(10_000)
  expect((await cache.get("3700", { shared: true }))?.generatedAt).toBe(new Date(START + 10_000).toISOString())
  expect(derive).toHaveBeenCalledTimes(2)
})

test("another isolate takes the snapshot instead of deriving its own, each station apart", async () => {
  const first = isolate()
  const second = isolate()
  const board = await first.cache.get("3700", { shared: true })

  after(4_000)
  expect(await second.cache.get("3700", { shared: true })).toEqual(board)
  expect(second.derive).not.toHaveBeenCalled()

  expect((await second.cache.get("2300", { shared: true }))?.stationId).toBe("2300")
  expect(second.derive).toHaveBeenCalledTimes(1)
})

test("a snapshot taken from another isolate is kept only for what is left of its time", async () => {
  const first = isolate()
  const second = isolate()
  await first.cache.get("3700", { shared: true })

  after(9_000)
  await second.cache.get("3700", { shared: true })
  // Ten seconds after it was derived, not after it was taken.
  after(10_000)
  expect((await second.cache.get("3700", { shared: true }))?.generatedAt).toBe(new Date(START + 10_000).toISOString())
  expect(second.derive).toHaveBeenCalledTimes(1)
})

test("a snapshot in the data centre's cache past its time is derived again", async () => {
  const first = isolate()
  const second = isolate()
  await first.cache.get("3700", { shared: true })

  after(10_000)
  expect((await second.cache.get("3700", { shared: true }))?.generatedAt).toBe(new Date(START + 10_000).toISOString())
  expect(second.derive).toHaveBeenCalledTimes(1)
})

test("without `shared` the data centre's cache is neither read nor written", async () => {
  const first = isolate()
  const second = isolate()
  await first.cache.get("3700")
  expect(dataCentre.store.size).toBe(0)

  await first.cache.get("3700", { shared: true })
  after(1_000)
  await second.cache.get("3700")
  expect(second.derive).toHaveBeenCalledTimes(1)
})

test("nothing to derive from is not shared, and a failure is not kept", async () => {
  let answer: () => Promise<Board | null> = async () => null
  const cache = createSnapshotCache<Board>("boards", MAX_AGE_MS, () => answer())
  expect(await cache.get("3700", { shared: true })).toBeNull()
  expect(dataCentre.store.size).toBe(0)

  await cache.clear()
  answer = async () => {
    throw new Error("D1 is down")
  }
  await expect(cache.get("3700", { shared: true })).rejects.toThrow("D1 is down")
  answer = async () => ({ generatedAt: new Date().toISOString(), stationId: "3700" })
  expect((await cache.get("3700", { shared: true }))?.stationId).toBe("3700")
})

test("clearing starts over, in the data centre's cache too unless told otherwise", async () => {
  const { cache, derive } = isolate()
  await cache.get("3700", { shared: true })

  await cache.clear({ shared: false })
  await cache.get("3700", { shared: true })
  expect(derive).toHaveBeenCalledTimes(1)

  await cache.clear()
  expect(dataCentre.store.size).toBe(0)
  await cache.get("3700", { shared: true })
  expect(derive).toHaveBeenCalledTimes(2)
})

test("works where there is no data centre cache", async () => {
  ;(globalThis as any).caches = undefined
  const { cache, derive } = isolate()
  await cache.get("3700", { shared: true })
  await cache.get("3700", { shared: true })
  expect(derive).toHaveBeenCalledTimes(1)
})
