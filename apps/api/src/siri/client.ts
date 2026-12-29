/**
 * client.ts — HTTP client for the MOT SIRI-SM v2.8 Stop Monitoring API.
 *
 * The API is SIRI-Lite (plain HTTP GET) gated by an IP allow-list + Key. Two
 * protocol rules are enforced structurally here: only ONE parameter may carry
 * multiple comma-separated values (MonitoringRef is ours; we never send another
 * multi-valued param), and errors come back inside the response body
 * (StopMonitoringDelivery.ErrorCondition), not as HTTP status codes.
 *
 * The access key must never reach logs — redactKey() is applied to every error
 * path that could embed the request URL.
 */
import { config } from "../config"
import { egressFetch } from "../utils/egress"
import { israelWallClockMs } from "../utils/israel-time"
import { NormalizedVisit } from "./types"

const REQUEST_TIMEOUT_MS = 15_000

// moran.mot.gov.il's chain is missing its intermediate cert and the API only
// answers an allow-listed IP; both are handled by the egress proxy the request
// goes through (utils/egress.ts), since a Worker's fetch can set neither.

type UrlOptions = {
  url?: string
  key?: string
  preview?: string
  /** The start of the preview window, epoch ms; now when missing. */
  startTime?: number
}

/** SIRI's own StartTime format: Israel's wall clock and its offset in hours, `20261229T143000P02`. */
export const siriStartTime = (ms: number): string => {
  const wall = israelWallClockMs(ms)
  const offsetHours = Math.round((wall - ms) / 3_600_000)
  return `${new Date(wall).toISOString().slice(0, 19).replace(/[-:]/g, "")}P${String(offsetHours).padStart(2, "0")}`
}

export const buildStopMonitoringUrl = (stopCodes: string[], opts: UrlOptions = {}): string => {
  if (stopCodes.length === 0) throw new Error("buildStopMonitoringUrl: stopCodes must not be empty")
  const url = opts.url ?? config.siriUrl
  const key = opts.key ?? config.siriKey
  const preview = opts.preview ?? config.siriPreviewInterval
  const start = opts.startTime === undefined ? "" : `&StartTime=${siriStartTime(opts.startTime)}`
  return `${url}/json?Key=${key}&MonitoringRef=${stopCodes.join(",")}&PreviewInterval=${preview}${start}`
}

/** The key as a URL parameter, also inside the egress proxy's own encoded `url`, and wherever else it is echoed. */
export const redactKey = (text: string): string => {
  const redacted = text.replace(/Key(=|%3D)(?:(?!%26)[^&\s])*/gi, "Key$1***")
  return config.siriKey ? redacted.replaceAll(config.siriKey, "***") : redacted
}

/** SIRI-Lite ref fields arrive as strings, numbers or `{ value }` wrappers. */
export const refValue = (v: unknown): string | undefined => {
  if (v === null || v === undefined) return undefined
  if (typeof v === "string") return v || undefined
  if (typeof v === "number") return String(v)
  if (typeof v === "object" && "value" in (v as Record<string, unknown>)) {
    return refValue((v as Record<string, unknown>).value)
  }
  return undefined
}

/** Single-element containers may be plain objects rather than arrays. */
const asArray = <T>(v: T | T[] | undefined | null): T[] => (Array.isArray(v) ? v : v == null ? [] : [v])

const normalizeVisit = (visit: any): NormalizedVisit | null => {
  const journey = visit?.MonitoredVehicleJourney
  const monitoringRef = refValue(visit?.MonitoringRef)
  if (!journey || !monitoringRef) return null

  const call = journey.MonitoredCall
  const lon = Number(refValue(journey.VehicleLocation?.Longitude))
  const lat = Number(refValue(journey.VehicleLocation?.Latitude))
  const order = Number(refValue(call?.Order))

  return {
    monitoringRef,
    lineRef: refValue(journey.LineRef),
    directionRef: refValue(journey.DirectionRef),
    dataFrameRef: refValue(journey.FramedVehicleJourneyRef?.DataFrameRef),
    datedVehicleJourneyRef: refValue(journey.FramedVehicleJourneyRef?.DatedVehicleJourneyRef),
    publishedLineName: refValue(journey.PublishedLineName),
    operatorRef: refValue(journey.OperatorRef),
    originRef: refValue(journey.OriginRef),
    destinationRef: refValue(journey.DestinationRef),
    originAimedDeparture: refValue(journey.OriginAimedDepartureTime),
    vehicleRef: refValue(journey.VehicleRef),
    location: Number.isFinite(lat) && Number.isFinite(lon) ? { lat, lon } : undefined,
    expectedArrival: refValue(call?.ExpectedArrivalTime),
    aimedArrival: refValue(call?.AimedArrivalTime),
    arrivalStatus: refValue(call?.ArrivalStatus),
    arrivalPlatform: refValue(call?.ArrivalPlatformName),
    order: Number.isFinite(order) ? order : undefined,
  }
}

export const parseStopMonitoringResponse = (body: unknown): { visits: NormalizedVisit[]; errors: string[] } => {
  const deliveries = asArray((body as any)?.Siri?.ServiceDelivery?.StopMonitoringDelivery)
  const visits: NormalizedVisit[] = []
  const errors: string[] = []
  if (deliveries.length === 0) errors.push("no StopMonitoringDelivery in the answer")

  for (const delivery of deliveries) {
    // The live API puts a bare number in ErrorText ("740") and the sentence in Description
    const errorText = [
      refValue((delivery as any)?.ErrorCondition?.OtherError?.ErrorText),
      refValue((delivery as any)?.ErrorCondition?.Description),
    ]
      .filter(Boolean)
      .join(": ")
    const status = (delivery as any)?.Status
    if (errorText) errors.push(errorText)
    else if (String(refValue(status) ?? status) === "false") errors.push("delivery failed without a reason")

    for (const visit of asArray((delivery as any)?.MonitoredStopVisit)) {
      const normalized = normalizeVisit(visit)
      if (normalized) visits.push(normalized)
    }
  }

  return { visits, errors }
}

export const fetchStopMonitoring = async (
  stopCodes: string[],
  { timeoutMs = REQUEST_TIMEOUT_MS, ...urlOptions }: { timeoutMs?: number; preview?: string; startTime?: number } = {},
): Promise<{ visits: NormalizedVisit[]; errors: string[]; rawBody: string }> => {
  const url = buildStopMonitoringUrl(stopCodes, urlOptions)
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), timeoutMs)

  try {
    const res = await egressFetch(url, { signal: controller.signal })
    const rawBody = await res.text()
    if (!res.ok) {
      throw new Error(`SIRI responded ${res.status}: ${rawBody.slice(0, 300)}`)
    }
    const { visits, errors } = parseStopMonitoringResponse(JSON.parse(rawBody))
    return { visits, errors: errors.map(redactKey), rawBody }
  } catch (error) {
    if (controller.signal.aborted) throw new Error(`SIRI request timed out after ${timeoutMs / 1000}s`)
    throw new Error(redactKey(String((error as Error)?.message ?? error)))
  } finally {
    clearTimeout(timeout)
  }
}
