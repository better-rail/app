import { create } from "zustand"
import type { PopUpMessage } from "@/services/api"
import { isAccentThemeId, type AccentThemeId } from "@/theme/accent-themes"
import { DEFAULT_ARRIVAL_ALARM_SOUND, isArrivalAlarmSound, type ArrivalAlarmSound } from "@/utils/arrival-alarm-sounds"

export type MaxChanges = 0 | 1 | null
export type ColorSchemePreference = "automatic" | "light" | "dark"
/** The planner's layout: the station cards, or full-bleed station photos split on a diagonal */
export const plannerStyles = ["classic", "photos"] as const
export type PlannerStyle = (typeof plannerStyles)[number]
export const isPlannerStyle = (value: unknown): value is PlannerStyle => plannerStyles.includes(value as PlannerStyle)
export const TRAIN_INFO_PROMPT_SEARCH_THRESHOLD = 2

export interface SettingsState {
  seenUrgentMessagesIds: number[]
  /** The rider's Israel Railways fare profile id (0 = general), shown on the fares sheet. */
  profileCode: number
  totalTip: number
  recordedTipTransactionIds: string[]
  showRouteCardHeader: boolean
  showHourIndex: boolean
  colorScheme: ColorSchemePreference
  accentTheme: AccentThemeId
  plannerStyle: PlannerStyle
  showThemeBackground: boolean
  useAlternateTimeFont: boolean
  hideSlowTrains: boolean
  maxChanges: MaxChanges
  trainSearchCount: number
  seenTrainInfoPrompt: boolean
  /** What the arrival alarm rings with */
  arrivalAlarmSound: ArrivalAlarmSound
}

export interface SettingsActions {
  setProfileCode: (code: number) => void
  recordTip: (transactionId: string, amount: number) => void
  setShowRouteCardHeader: (show: boolean) => void
  setShowHourIndex: (show: boolean) => void
  setColorScheme: (colorScheme: ColorSchemePreference) => void
  setAccentTheme: (accentTheme: AccentThemeId) => void
  setPlannerStyle: (plannerStyle: PlannerStyle) => void
  setShowThemeBackground: (show: boolean) => void
  setUseAlternateTimeFont: (use: boolean) => void
  setHideSlowTrains: (hide: boolean) => void
  setMaxChanges: (maxChanges: MaxChanges) => void
  recordTrainSearch: () => void
  setSeenUrgentMessagesIds: (messagesIds: number[]) => void
  setSeenTrainInfoPrompt: (seen: boolean) => void
  setArrivalAlarmSound: (sound: ArrivalAlarmSound) => void
}

export type SettingsStore = SettingsState & SettingsActions

// Israel Railways' "general" profile. The retired fares feature stored 1 for it,
// an id the rail API never lists — hydration maps that onto 0.
const GENERAL_PROFILE_CODE = 0
const migrateProfileCode = (code: unknown): number => (typeof code === "number" && code !== 1 ? code : GENERAL_PROFILE_CODE)

const initialSettingsState: SettingsState = {
  seenUrgentMessagesIds: [],
  profileCode: GENERAL_PROFILE_CODE,
  totalTip: 0,
  recordedTipTransactionIds: [],
  showRouteCardHeader: false,
  showHourIndex: false,
  colorScheme: "automatic",
  accentTheme: "default",
  plannerStyle: "classic",
  showThemeBackground: false,
  useAlternateTimeFont: false,
  hideSlowTrains: false,
  maxChanges: null,
  trainSearchCount: 0,
  seenTrainInfoPrompt: false,
  arrivalAlarmSound: DEFAULT_ARRIVAL_ALARM_SOUND,
}

export const resetSettingsStore = () => useSettingsStore.setState(initialSettingsState)

export const useSettingsStore = create<SettingsStore>((set, get) => ({
  ...initialSettingsState,

  setProfileCode(code) {
    set({ profileCode: code })
  },

  recordTip(transactionId, amount) {
    if (get().recordedTipTransactionIds.includes(transactionId)) return
    set((state) => ({
      totalTip: state.totalTip + amount,
      recordedTipTransactionIds: [...state.recordedTipTransactionIds, transactionId],
    }))
  },

  setShowRouteCardHeader(show) {
    set({ showRouteCardHeader: show })
  },

  setShowHourIndex(show) {
    set({ showHourIndex: show })
  },

  setColorScheme(colorScheme) {
    set({ colorScheme })
  },

  setAccentTheme(accentTheme) {
    set({ accentTheme })
  },

  setPlannerStyle(plannerStyle) {
    set({ plannerStyle })
  },

  setShowThemeBackground(show) {
    set({ showThemeBackground: show })
  },

  setUseAlternateTimeFont(use) {
    set({ useAlternateTimeFont: use })
  },

  setHideSlowTrains(hide) {
    set({ hideSlowTrains: hide })
  },

  setMaxChanges(maxChanges) {
    set({ maxChanges })
  },

  recordTrainSearch() {
    if (get().trainSearchCount >= TRAIN_INFO_PROMPT_SEARCH_THRESHOLD) return
    set((state) => ({ trainSearchCount: state.trainSearchCount + 1 }))
  },

  setSeenUrgentMessagesIds(messagesIds) {
    set({ seenUrgentMessagesIds: messagesIds })
  },

  setSeenTrainInfoPrompt(seen) {
    set({ seenTrainInfoPrompt: seen })
  },

  setArrivalAlarmSound(sound) {
    set({ arrivalAlarmSound: sound })
  },
}))

/** How many route filters the user has turned on — the toolbar shows the number, not just that one is on. */
export const activeFilterCount = (state: Pick<SettingsState, "hideSlowTrains" | "maxChanges">): number =>
  (state.hideSlowTrains ? 1 : 0) + (state.maxChanges !== null ? 1 : 0)

// Drops routes the filters hide and date headers left empty
// Slow trains include ones a later train beats ("better to wait")
export function filterRouteData<T extends { trains: unknown[]; isMuchLonger: boolean; overtakenBy?: unknown }>(
  data: (T | string)[],
  filters: Pick<SettingsState, "hideSlowTrains" | "maxChanges">,
) {
  const { hideSlowTrains, maxChanges } = filters
  if (!hideSlowTrains && maxChanges === null) return data

  const result: (T | string)[] = []
  let pendingHeader: string | null = null
  for (const item of data) {
    if (typeof item === "string") {
      pendingHeader = item
    } else if (
      !(hideSlowTrains && (item.isMuchLonger || item.overtakenBy)) &&
      (maxChanges === null || item.trains.length - 1 <= maxChanges)
    ) {
      if (pendingHeader !== null) result.push(pendingHeader)
      pendingHeader = null
      result.push(item)
    }
  }
  return result
}

export function filterUnseenUrgentMessages(messages: PopUpMessage[], seenIds: number[]) {
  return messages.filter((message) => !seenIds.includes(message.id))
}

export function getSettingsSnapshot(state: SettingsState) {
  return {
    seenUrgentMessagesIds: state.seenUrgentMessagesIds,
    profileCode: state.profileCode,
    totalTip: state.totalTip,
    recordedTipTransactionIds: state.recordedTipTransactionIds,
    showRouteCardHeader: state.showRouteCardHeader,
    showHourIndex: state.showHourIndex,
    colorScheme: state.colorScheme,
    accentTheme: state.accentTheme,
    plannerStyle: state.plannerStyle,
    showThemeBackground: state.showThemeBackground,
    useAlternateTimeFont: state.useAlternateTimeFont,
    hideSlowTrains: state.hideSlowTrains,
    maxChanges: state.maxChanges,
    trainSearchCount: state.trainSearchCount,
    seenTrainInfoPrompt: state.seenTrainInfoPrompt,
    arrivalAlarmSound: state.arrivalAlarmSound,
  }
}

export function hydrateSettingsStore(data: any) {
  if (!data) return

  // Migration: handle old "hideCollectorTrains" property
  let processedData = { ...data }
  if (data.hideCollectorTrains !== undefined && !("hideSlowTrains" in data)) {
    processedData.hideSlowTrains = data.hideCollectorTrains
  }
  delete processedData.hideCollectorTrains

  const persistedTrainSearchCount = processedData.trainSearchCount
  const trainSearchCount =
    Number.isSafeInteger(persistedTrainSearchCount) && persistedTrainSearchCount >= 0
      ? Math.min(persistedTrainSearchCount, TRAIN_INFO_PROMPT_SEARCH_THRESHOLD)
      : 0

  useSettingsStore.setState({
    seenUrgentMessagesIds: processedData.seenUrgentMessagesIds ?? [],
    profileCode: migrateProfileCode(processedData.profileCode),
    totalTip: processedData.totalTip ?? 0,
    recordedTipTransactionIds: processedData.recordedTipTransactionIds ?? [],
    showRouteCardHeader: processedData.showRouteCardHeader ?? false,
    showHourIndex: processedData.showHourIndex ?? false,
    colorScheme: ["automatic", "light", "dark"].includes(processedData.colorScheme) ? processedData.colorScheme : "automatic",
    accentTheme: isAccentThemeId(processedData.accentTheme) ? processedData.accentTheme : "default",
    plannerStyle: isPlannerStyle(processedData.plannerStyle) ? processedData.plannerStyle : "classic",
    showThemeBackground: processedData.showThemeBackground ?? false,
    useAlternateTimeFont: processedData.useAlternateTimeFont ?? false,
    hideSlowTrains: processedData.hideSlowTrains ?? false,
    maxChanges: processedData.maxChanges ?? null,
    trainSearchCount,
    seenTrainInfoPrompt: processedData.seenTrainInfoPrompt ?? false,
    arrivalAlarmSound: isArrivalAlarmSound(processedData.arrivalAlarmSound)
      ? processedData.arrivalAlarmSound
      : DEFAULT_ARRIVAL_ALARM_SOUND,
  })
}
