// On-demand SIRI polling (SIRI_ON_DEMAND, what Worker Previews run with): a read of the snapshot starts the
// loop and it stops once nobody has read it for a while. No feed is loaded, so a cycle fails before any request.
import { env, runDurableObjectAlarm, runInDurableObject } from "cloudflare:test"
import { afterEach, describe, expect, it } from "vitest"

import { bindRuntime, type Env } from "../../src/runtime"
import type { SiriPollerDO } from "../../src/siri/poller-do"

const VARIABLES = ["SIRI_URL", "SIRI_KEY", "SIRI_ON_DEMAND", "SIRI_IDLE_SECONDS"] as const
const LAST_READ_KEY = "siri:lastReadAt"

const poller = (name: string) => env.SIRI.getByName(name)

/** Runs `body` in the poller with these variables set (the object's own `env` is what `config` reads there). */
const inPoller = <T>(
  name: string,
  variables: Partial<Record<(typeof VARIABLES)[number], string>>,
  body: (instance: SiriPollerDO, state: DurableObjectState) => Promise<T>,
) =>
  runInDurableObject(poller(name), async (instance: SiriPollerDO, state) => {
    const bound = (instance as unknown as { env: Record<string, unknown> }).env
    for (const key of VARIABLES) delete bound[key]
    Object.assign(bound, variables)
    bindRuntime(bound as Env)
    return body(instance, state)
  })

const ON_DEMAND = { SIRI_URL: "https://siri.test/sm", SIRI_KEY: "key", SIRI_ON_DEMAND: "true" }

afterEach(() => {
  for (const key of VARIABLES) delete (env as unknown as Record<string, unknown>)[key]
  bindRuntime(env as unknown as Env)
})

describe("on-demand SIRI polling", () => {
  it("leaves the loop to the cron when it is off", async () => {
    const alarm = await inPoller(
      "off",
      { SIRI_URL: ON_DEMAND.SIRI_URL, SIRI_KEY: ON_DEMAND.SIRI_KEY },
      async (instance, state) => {
        expect(await instance.getSnapshot()).toBeNull()
        return state.storage.getAlarm()
      },
    )
    expect(alarm).toBeNull()
  })

  it("starts the loop when the snapshot is read", async () => {
    const { alarm, lastReadAt } = await inPoller("read", ON_DEMAND, async (instance, state) => {
      expect(await instance.getSnapshot()).toBeNull()
      return { alarm: await state.storage.getAlarm(), lastReadAt: await state.storage.get<number>(LAST_READ_KEY) }
    })
    expect(alarm).not.toBeNull()
    expect(lastReadAt).toBeGreaterThan(Date.now() - 5_000)
  })

  it("does not start without SIRI access, and the debug state is not a read", async () => {
    const alarm = await inPoller("unset", { SIRI_ON_DEMAND: "true" }, async (instance, state) => {
      await instance.getSnapshot()
      return state.storage.getAlarm()
    })
    expect(alarm).toBeNull()

    const debug = await inPoller("debug", ON_DEMAND, async (instance, state) => {
      await instance.getDebugState()
      return state.storage.getAlarm()
    })
    expect(debug).toBeNull()
  })

  it("keeps polling while the snapshot is read, and stops once it has not been for a while", async () => {
    await inPoller("idle", ON_DEMAND, (instance) => instance.getSnapshot())
    // A cycle ran (and failed, there being no feed), and the next one is scheduled.
    expect(await runDurableObjectAlarm(poller("idle"))).toBe(true)
    const next = await inPoller("idle", ON_DEMAND, async (_instance, state) => {
      const alarm = await state.storage.getAlarm()
      await state.storage.put(LAST_READ_KEY, Date.now() - 11 * 60_000)
      return alarm
    })
    expect(next).not.toBeNull()

    // Nobody has read it for longer than SIRI_IDLE_SECONDS: this alarm polls nothing and schedules nothing.
    expect(await runDurableObjectAlarm(poller("idle"))).toBe(true)
    const stopped = await inPoller("idle", ON_DEMAND, (_instance, state) => state.storage.getAlarm())
    expect(stopped).toBeNull()

    // The next read starts it again.
    const restarted = await inPoller("idle", ON_DEMAND, async (instance, state) => {
      await instance.getSnapshot()
      return state.storage.getAlarm()
    })
    expect(restarted).not.toBeNull()
  })
})
