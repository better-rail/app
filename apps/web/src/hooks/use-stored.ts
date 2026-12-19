import { useSyncExternalStore } from "react"
import {
  recentRoutes,
  hideSlowTrainsPreference,
  recentTrayPreference,
  appBannerDismissed,
  routePlan,
  busLines,
  subscribeToStorage,
  type StoredBusLine,
  type StoredRoute,
  type StoredRoutePlan,
} from "@/lib/storage"

const EMPTY: StoredRoute[] = []
let recentCache: { raw: string; value: StoredRoute[] } | null = null

/** Memoises by serialised value so `useSyncExternalStore` receives a stable reference. */
function stable(cache: typeof recentCache, next: StoredRoute[]) {
  const raw = JSON.stringify(next)
  if (cache && cache.raw === raw) return cache
  return { raw, value: next }
}

export function useRecentRoutes(): StoredRoute[] {
  return useSyncExternalStore(
    subscribeToStorage,
    () => (recentCache = stable(recentCache, recentRoutes.get())).value,
    () => EMPTY,
  )
}

export function useHideSlowTrains(): [boolean, (value: boolean) => void] {
  const value = useSyncExternalStore(subscribeToStorage, hideSlowTrainsPreference.get, () => false)
  return [value, hideSlowTrainsPreference.set]
}

export function useRecentTrayOpen(): [boolean, (value: boolean) => void] {
  const value = useSyncExternalStore(subscribeToStorage, recentTrayPreference.get, () => true)
  return [value, recentTrayPreference.set]
}

/** Dismissed reads as true during SSR and before hydration, so the banner only ever appears on the client. */
export function useAppBannerDismissed(): [boolean, (value: boolean) => void] {
  const value = useSyncExternalStore(subscribeToStorage, appBannerDismissed.get, () => true)
  return [value, appBannerDismissed.set]
}

const EMPTY_PLAN: StoredRoutePlan = {}
let planCache: { raw: string; value: StoredRoutePlan } | null = null

/** The persisted planner selection; empty during SSR and until hydration. */
export function useStoredRoutePlan(): StoredRoutePlan {
  return useSyncExternalStore(
    subscribeToStorage,
    () => {
      const next = routePlan.get()
      const raw = JSON.stringify(next)
      if (!planCache || planCache.raw !== raw) planCache = { raw, value: next }
      return planCache.value
    },
    () => EMPTY_PLAN,
  )
}

const NO_BUS_LINES: StoredBusLine[] = []
const busLinesCache = new Map<string, { raw: string; value: StoredBusLine[] }>()

/** The bus lines the rider keeps for a train station, and a setter; empty during SSR and until hydration. */
export function useSavedBusLines(stationId: string): [StoredBusLine[], (lines: StoredBusLine[]) => void] {
  const value = useSyncExternalStore(
    subscribeToStorage,
    () => {
      const next = busLines.get()[stationId] ?? NO_BUS_LINES
      const raw = JSON.stringify(next)
      const cached = busLinesCache.get(stationId)
      if (cached && cached.raw === raw) return cached.value
      busLinesCache.set(stationId, { raw, value: next })
      return next
    },
    () => NO_BUS_LINES,
  )
  return [value, (lines) => busLines.set(stationId, lines)]
}
