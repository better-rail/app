export interface SplitStationName {
  /** The city, shown large */
  title: string
  /** The station within the city, when the name has one */
  subtitle?: string
}

// Russian names whose hyphen sits inside the city name ("Беер - Шева") rather than between city and station
const overrides: Record<string, SplitStationName> = {
  "Беер - Шева Цафон": { title: "Беер-Шева", subtitle: "Цафон" },
  "Беер - Шева Мерказ": { title: "Беер-Шева", subtitle: "Мерказ" },
  "Рош ха - Айн Цафон": { title: "Рош ха-Айн", subtitle: "Цафон" },
  "Хайфа Хоф ха - Кармель": { title: "Хайфа", subtitle: "Хоф ха-Кармель" },
}

/**
 * Splits a station name into its city and station parts:
 * "תל אביב - סבידור מרכז" → "תל אביב" + "סבידור מרכז", "מרכזית המפרץ (לב המפרץ)" → "מרכזית המפרץ" + "לב המפרץ".
 */
export function splitStationName(name: string): SplitStationName {
  const trimmed = name.trim()
  const override = overrides[trimmed]
  if (override) return override

  // A spaced hyphen or en dash; hyphens inside a word ("Тель-Авив") stay
  const dash = trimmed.match(/^(.+?)\s+[-–]\s+(.+)$/)
  if (dash) return { title: dash[1].trim(), subtitle: dash[2].trim() }

  const parens = trimmed.match(/^(.+?)\s*\((.+)\)$/)
  if (parens) return { title: parens[1].trim(), subtitle: parens[2].trim() }

  return { title: trimmed }
}
