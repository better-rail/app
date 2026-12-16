import AsyncStorage from "@react-native-async-storage/async-storage"

const STORAGE_KEY = "posthog_user_properties"
const SENT_STORAGE_KEY = "posthog_user_properties_sent"

let cache: Record<string, string> = {}
let sent: Record<string, string> = {}
let hydrated = false
let dirtyBeforeHydration = false
let hydrationPromise: Promise<void> | null = null

const persist = () => {
  AsyncStorage.setItem(STORAGE_KEY, JSON.stringify(cache)).catch((error) => {
    if (__DEV__) {
      console.warn("Failed to persist PostHog user properties", error)
    }
  })
}

type Properties = Record<string, string>

const applyMerge = (updates: Properties): Properties => {
  const changedEntries = Object.entries(updates).filter(([key, value]) => cache[key] !== value)

  if (changedEntries.length === 0) {
    return {}
  }

  const merged: Properties = {}

  changedEntries.forEach(([key, value]) => {
    cache[key] = value
    merged[key] = value
  })

  if (hydrated) {
    persist()
  } else {
    dirtyBeforeHydration = true
  }

  return merged
}

export const hydratePosthogProperties = async () => {
  try {
    const [stored, storedSent] = await Promise.all([AsyncStorage.getItem(STORAGE_KEY), AsyncStorage.getItem(SENT_STORAGE_KEY)])
    if (stored) {
      const parsed: Properties = JSON.parse(stored)
      cache = dirtyBeforeHydration ? { ...parsed, ...cache } : parsed
    }
    if (storedSent) sent = JSON.parse(storedSent)
  } catch (error) {
    if (__DEV__) {
      console.warn("Failed to hydrate PostHog user properties", error)
    }
  } finally {
    hydrated = true
    if (dirtyBeforeHydration) {
      persist()
    }
  }
}

export const isPosthogPropertiesHydrated = hydrated

/**
 * Ensures PostHog user properties are hydrated exactly once and provides
 * a single completion signal for any number of concurrent callers.
 */
export const ensurePosthogPropertiesHydrated = () => {
  // Already hydrated.
  if (hydrated) return Promise.resolve()

  // Hydration in progress: reuse the same promise.
  if (hydrationPromise) return hydrationPromise

  // Kick off hydration once and cache the in-flight promise.
  hydrationPromise = hydratePosthogProperties().finally(() => {
    // Clear the reference when done
    hydrationPromise = null
  })
  return hydrationPromise
}

export const setCachedPosthogProperty = (name: string, value: string) => {
  return applyMerge({ [name]: value })
}

export const setCachedPosthogProperties = (properties: Properties) => {
  return applyMerge(properties)
}

export const getCachedPosthogProperties = () => {
  return { ...cache }
}

const persistSent = () => {
  AsyncStorage.setItem(SENT_STORAGE_KEY, JSON.stringify(sent)).catch((error) => {
    if (__DEV__) {
      console.warn("Failed to persist sent PostHog user properties", error)
    }
  })
}

// The SDK's $set dedupe is in-memory, so it re-sends on every launch. Returns the
// properties PostHog hasn't been sent yet and records them as sent.
export const takeUnsentPosthogProperties = (): Properties => {
  if (!hydrated) return {}
  const unsent = Object.fromEntries(Object.entries(cache).filter(([key, value]) => sent[key] !== value))
  if (Object.keys(unsent).length === 0) return unsent
  sent = { ...sent, ...unsent }
  persistSent()
  return unsent
}

// Makes the next take resend everything, e.g. after opting back in to analytics.
export const resetSentPosthogProperties = () => {
  sent = {}
  persistSent()
}
