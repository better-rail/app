/** The ringtones the arrival alarm can ring with, in the order the picker lists them. The native side maps each to its file. */
export const ARRIVAL_ALARM_RINGTONES = ["road", "wedding", "sleepy", "snooze", "morning", "cancan", "squeaky"] as const

export type ArrivalAlarmRingtone = (typeof ARRIVAL_ALARM_RINGTONES)[number]

/** `default` rings with the system's alarm sound */
export type ArrivalAlarmSound = "default" | ArrivalAlarmRingtone

export const DEFAULT_ARRIVAL_ALARM_SOUND: ArrivalAlarmSound = "default"

export const ARRIVAL_ALARM_SOUNDS: readonly ArrivalAlarmSound[] = [DEFAULT_ARRIVAL_ALARM_SOUND, ...ARRIVAL_ALARM_RINGTONES]

export const isArrivalAlarmSound = (value: unknown): value is ArrivalAlarmSound =>
  typeof value === "string" && (ARRIVAL_ALARM_SOUNDS as readonly string[]).includes(value)
