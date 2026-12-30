import type { ShortcutItem } from "react-native-quick-actions-shortcuts"

/** The favorite route a home screen shortcut opens, or null when the shortcut carries no route. */
export function getShortcutRoute(item: ShortcutItem | null | undefined): { originId: string; destinationId: string } | null {
  const data = item?.data as { originId?: unknown; destinationId?: unknown } | null | undefined
  const originId = data?.originId
  const destinationId = data?.destinationId
  if (typeof originId !== "string" || typeof destinationId !== "string" || !originId || !destinationId) return null
  return { originId, destinationId }
}
