import type { ArrivalAlarmSound } from "@/utils/arrival-alarm-sounds"

/**
 * The preview the sound picker started last. `playing` once the device says the sound started; until then it may
 * still turn out it can't play. Each preview gets a new id, so news about one it replaced doesn't touch it.
 */
export type AlarmSoundPreview = { sound: ArrivalAlarmSound; id: number; playing: boolean } | null

export type AlarmSoundPreviewAction =
  | { type: "play"; sound: ArrivalAlarmSound; id: number }
  | { type: "started"; id: number; isPlaying: boolean }
  | { type: "ended"; id: number }
  | { type: "stop" }

export function alarmSoundPreviewReducer(preview: AlarmSoundPreview, action: AlarmSoundPreviewAction): AlarmSoundPreview {
  switch (action.type) {
    case "play":
      return { sound: action.sound, id: action.id, playing: false }
    case "started":
      if (preview?.id !== action.id) return preview
      return action.isPlaying ? { ...preview, playing: true } : null
    case "ended":
      return preview?.id === action.id ? null : preview
    case "stop":
      return null
  }
}
