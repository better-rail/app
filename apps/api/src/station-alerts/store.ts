/**
 * store.ts — the station alert subscriptions and what each device was last told
 * (see watcher.ts). See utils/subscription-store.ts.
 */
import type { StoredSubscription } from "../types/station-alerts"
import { type SubscriptionStore, createSubscriptionStore } from "../utils/subscription-store"
import type { AnnouncedMemory } from "./announced"
import type { SevereMemory } from "./severe"

/** What a device was told, kept between checks. Memories from before 2027 were by station, and count as empty. */
export type SubscriptionMemory = {
  severe?: SevereMemory
  /** The station the alert of severe delays goes by. */
  severeStationId?: string
  /** Missing until the device's first check, which takes what is already announced as known. */
  announced?: AnnouncedMemory
  /** The last evening with notices of tomorrow's works, and the ids of the works and the feed's items dealt with. */
  evening?: { date: string; told: string[] }
}

export type StationAlertStore = SubscriptionStore<StoredSubscription, SubscriptionMemory>

export const createStationAlertStore = (storage: DurableObjectStorage): StationAlertStore =>
  createSubscriptionStore<StoredSubscription, SubscriptionMemory>(storage, "station-alerts")
