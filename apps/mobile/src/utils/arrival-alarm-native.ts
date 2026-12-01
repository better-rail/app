import { NativeEventEmitter, NativeModules, Platform } from "react-native"
import { getVersion } from "react-native-device-info"
import type { ArrivalAlarmSound } from "./arrival-alarm-sounds"

// iOS: AlarmKit, in the RNBetterRail module. Android: an exact AlarmManager alarm that rings from a foreground service.
const native = Platform.OS === "ios" ? NativeModules.RNBetterRail : NativeModules.ArrivalAlarm

export type ArrivalAlarmAuthorization = "unsupported" | "notDetermined" | "denied" | "authorized"

/** AlarmKit needs iOS 26. Both need a binary that has the native module (an OTA update can reach an older one). Ships with v3. */
export const isArrivalAlarmSupported = () => {
  if (typeof native?.scheduleArrivalAlarm !== "function") return false
  if (Number(getVersion().split(".")[0]) < 3) return false
  if (Platform.OS === "ios") return parseFloat(String(Platform.Version)) >= 26
  return Platform.OS === "android"
}

export async function arrivalAlarmAuthorization(): Promise<ArrivalAlarmAuthorization> {
  return native.arrivalAlarmAuthorization()
}

export async function requestArrivalAlarmAuthorization(): Promise<ArrivalAlarmAuthorization> {
  return native.requestArrivalAlarmAuthorization()
}

/**
 * Schedules an alarm for each stop, replacing the current alarm. Resolves with when each will ring, in ms.
 * The device keeps the sound with the alarm, so a push that moves it rings with the same one.
 */
export async function scheduleArrivalAlarm(alarm: {
  rideId: string
  alarmId: string
  stopText: string
  sound: ArrivalAlarmSound
  stops: { train: number; title: string; fireDate: number }[]
}): Promise<{ train: number; fireDate: number }[]> {
  return native.scheduleArrivalAlarm(alarm)
}

export async function updateArrivalAlarmSound(rideId: string, alarmId: string, sound: ArrivalAlarmSound): Promise<boolean> {
  return native.updateArrivalAlarmSound(rideId, alarmId, sound)
}

export type ArrivalAlarmPush = { rideId: string; alarmId: string; stops: { train: number; fireDate: number }[] }

/**
 * Applies an arrival-alarm push (fire dates in seconds, as the server sends them) to the stops that didn't ring yet.
 * False when it couldn't move them.
 */
export async function moveArrivalAlarm(push: ArrivalAlarmPush): Promise<boolean> {
  return native.moveArrivalAlarm(push)
}

export function cancelArrivalAlarm() {
  native?.cancelArrivalAlarm?.()
}

/**
 * What became of a stop's alarm:
 * - `scheduled`: waiting to ring
 * - `rang`: rang, or is ringing. On iOS it's inferred: AlarmKit only says the alarm is gone after its time.
 * - `missed`: won't ring and didn't: the phone was off (Android), or alarms were turned off in Settings (iOS)
 * - `unknown`: the device couldn't say this time (iOS)
 */
export type ArrivalAlarmStopStatus = "scheduled" | "rang" | "missed" | "unknown"

/** The alarm as the device has it, which a push may have moved while the app wasn't running */
export async function getArrivalAlarm(): Promise<{
  rideId: string
  alarmId: string
  sound?: ArrivalAlarmSound
  stops: { train: number; fireDate: number; status: ArrivalAlarmStopStatus }[]
} | null> {
  return native.getArrivalAlarm()
}

/**
 * Plays a sound as the alarm would, once, replacing any preview playing. False when it can't be previewed:
 * iOS can't play the system alarm sound outside an alarm, and Android won't while the alarm rings.
 * When it plays, `onArrivalAlarmSoundPreviewEnded` gets `previewId` once it stops.
 */
export async function previewArrivalAlarmSound(sound: ArrivalAlarmSound, previewId: number): Promise<boolean> {
  if (typeof native?.previewArrivalAlarmSound !== "function") return false
  return native.previewArrivalAlarmSound(sound, previewId)
}

export function stopArrivalAlarmSoundPreview() {
  native?.stopArrivalAlarmSoundPreview?.()
}

let emitter: NativeEventEmitter<{ ArrivalAlarmSoundPreviewEnded: [{ previewId: number }] }> | undefined

/**
 * Calls `onEnded` with a preview's id once it stops playing, for any reason: it played through, was stopped,
 * or something replaced it (another preview, or the alarm). Returns the unsubscribe.
 */
export function onArrivalAlarmSoundPreviewEnded(onEnded: (previewId: number) => void) {
  if (typeof native?.previewArrivalAlarmSound !== "function") return () => {}
  emitter ??= new NativeEventEmitter(native)
  const subscription = emitter.addListener("ArrivalAlarmSoundPreviewEnded", (event) => onEnded(event.previewId))
  return () => subscription.remove()
}

/** Android: whether the alarm can take over the lock screen. Without it, it rings as a heads-up notification. */
export async function canUseFullScreenAlarm(): Promise<boolean> {
  if (Platform.OS !== "android") return true
  return native.canUseFullScreenIntent()
}

/** Android: opens the setting the alarm is missing. `fullScreen` for the lock screen takeover, otherwise exact alarms or notifications. */
export function openArrivalAlarmSettings(kind: "fullScreen" | "permissions") {
  native.openArrivalAlarmSettings(kind)
}
