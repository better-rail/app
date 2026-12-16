import { describe, expect, test } from "bun:test"
import { existsSync, readFileSync } from "fs"
import { join } from "path"
import en from "@/i18n/en.json"
import he from "@/i18n/he.json"
import ar from "@/i18n/ar.json"
import ru from "@/i18n/ru.json"
import { ARRIVAL_ALARM_RINGTONES, ARRIVAL_ALARM_SOUNDS, isArrivalAlarmSound } from "./arrival-alarm-sounds"

const appRoot = join(__dirname, "../..")

describe("arrival alarm sounds", () => {
  test("keeps the system default first, then the seven ringtones", () => {
    expect(ARRIVAL_ALARM_SOUNDS).toEqual(["default", "road", "wedding", "sleepy", "snooze", "morning", "cancan", "squeaky"])
  })

  test("recognizes only known sounds", () => {
    expect(isArrivalAlarmSound("cancan")).toBe(true)
    expect(isArrivalAlarmSound("default")).toBe(true)
    expect(isArrivalAlarmSound("alarm_cancan")).toBe(false)
    expect(isArrivalAlarmSound(undefined)).toBe(false)
  })

  test("names every sound in every language", () => {
    for (const locale of [en, he, ar, ru]) {
      for (const sound of ARRIVAL_ALARM_SOUNDS) {
        expect((locale as any).alarmSound?.names?.[sound]).toBeString()
      }
    }
  })

  test("uses the given Hebrew names in order", () => {
    expect(ARRIVAL_ALARM_SOUNDS.slice(1).map((sound) => (he as any).alarmSound.names[sound])).toEqual([
      "אחינו הנהג",
      "הבה נגילה",
      "יונתן הקטן",
      "רכבת בורחת",
      "בוקר טוב",
      "פסנתר",
      "פלוצים",
    ])
  })

  // Each side keeps its own list of ringtones, and a ringtone it doesn't know rings with the system's sound.
  test("packages and knows every ringtone on both platforms", () => {
    const kotlin = readFileSync(join(appRoot, "android-native/java/com/betterrail/alarm/ArrivalAlarmSound.kt"), "utf8")
    const swift = readFileSync(join(appRoot, "targets/notification-service/ArrivalAlarm.swift"), "utf8")
    for (const id of ARRIVAL_ALARM_RINGTONES) {
      expect(existsSync(join(appRoot, `android-native/res/raw/alarm_${id}.m4a`))).toBe(true)
      expect(existsSync(join(appRoot, `ios-native/sounds/alarm_${id}.caf`))).toBe(true)
      expect(kotlin).toContain(`"${id}", R.raw.alarm_${id}`)
      expect(swift).toContain(`"${id}"`)
    }
  })
})
