/**
 * reasons.ts — why service changes, in the few words worth a passenger's time.
 *
 * Israel Railways wraps the cause in phrases of its own ("עבודות תשתית מצילות חיים,
 * החיוניות לבטיחות הנסיעה"): what is being done, and then why that is good. Only the
 * first is kept. `REASONS` has the causes its announcements give again and again, each
 * worded once in the app's languages; both prompts (extraction.ts, updates.ts) have the
 * model use them, and `meaningfulReason` holds what it wrote to them.
 */
import type { LocalizedText } from "../types/service-status"

type Reason = LocalizedText & {
  /** Other ways it is said. */
  said?: string[]
}

export const REASONS: Reason[] = [
  // Works
  {
    he: "עבודות תשתית",
    en: "Infrastructure works",
    ru: "Работы на инфраструктуре",
    ar: "أعمال بنية تحتية",
    said: [
      "עבודות תחזוקה ותשתית",
      "עבודות תשתית ותחזוקה",
      "עבודות תשתיות",
      "עבודות לשדרוג ותחזוקת תשתיות",
      "עבודות לשדרוג ותחזוקת תשתיות המסילה",
    ],
  },
  { he: "עבודות תחזוקה", en: "Maintenance works", ru: "Техническое обслуживание", ar: "أعمال صيانة", said: ["תחזוקה"] },
  { he: "עבודות", en: "Works", ru: "Работы", ar: "أعمال" },
  { he: "עבודות חשמול", en: "Electrification works", ru: "Работы по электрификации", ar: "أعمال كهربة", said: ["פרויקט החשמול"] },
  {
    he: "החלפת דרגנועים",
    en: "Escalator replacement",
    ru: "Замена эскалаторов",
    ar: "استبدال السلالم المتحركة",
    said: ["החלפת דרגנוע", "התקנת דרגנוע", "שדרוג הדרגנועים", "עבודות הדרגנוע"],
  },
  { he: "שדרוג התחנה", en: "Station upgrade", ru: "Реконструкция станции", ar: "تطوير المحطة", said: ["שדרוג מתקני התחנה"] },
  // Faults and incidents
  {
    he: "תקלה בחשמול",
    en: "Electrification fault",
    ru: "Неисправность контактной сети",
    ar: "عطل في شبكة الكهربة",
    said: ["תקלה במערכת החשמול", "תקלה בתשתית החשמל", "תקלה בתשתיות החשמל"],
  },
  {
    he: "תקלת חשמל",
    en: "Power failure",
    ru: "Сбой электроснабжения",
    ar: "انقطاع في الكهرباء",
    said: ["תקלה של חברת חשמל", "תקלה של חברת החשמל", "הפסקת חשמל"],
  },
  {
    he: "תקלת איתות",
    en: "Signalling fault",
    ru: "Неисправность сигнализации",
    ar: "عطل في الإشارات",
    said: ["תקלה באיתות", "תקלה במערכת האיתות"],
  },
  {
    he: "תקלה בתשתית",
    en: "Infrastructure fault",
    ru: "Неисправность инфраструктуры",
    ar: "عطل في البنية التحتية",
    said: ["תקלת תשתית"],
  },
  { he: "תקלה ברכבת", en: "Train fault", ru: "Неисправность поезда", ar: "عطل في قطار", said: ["רכבת תקולה", "רכבת תקועה"] },
  {
    he: "שריפה ליד המסילה",
    en: "Fire near the track",
    ru: "Пожар рядом с путями",
    ar: "حريق بالقرب من السكة",
    said: ["שריפה בקרבת המסילה", "שריפה בסמוך למסילה"],
  },
  { he: "מזג אוויר", en: "Weather", ru: "Погодные условия", ar: "أحوال الطقس", said: ["תנאי מזג האוויר", "מזג האוויר"] },
  {
    he: "המצב הביטחוני",
    en: "Security situation",
    ru: "Ситуация в сфере безопасности",
    ar: "الوضع الأمني",
    said: ["הנחיות פיקוד העורף"],
  },
  { he: "תרגיל ביטחוני", en: "Security exercise", ru: "Учения сил безопасности", ar: "تمرين أمني", said: ["תרגיל בטחוני"] },
]

/** What a reason opens with in a sentence. */
const OPENING = /^(?:בשל|עקב|בגלל|בעקבות|לאור|לרגל|לצורך(?: ביצוע)?|לטובת|במסגרת)\s+/

/** What it goes on to when it no longer says what happens, but what for. Up to the end of the clause. */
const PRAISE = [
  /[,\s]*ה?מציל(?:ות|ת)[\s-]+חיים/g,
  /[,\s]*(?:ה?חיוני(?:ות|ת)|ה?הכרחי(?:ות|ת))(?:\s+ל[^,.;]*)?/g,
  /[,\s]*(?:ו?(?:לצורך|לטובת|עבור|למען|לשם)\s+)?ל?(?:שיפור|שדרוג|קידום)\s+ה?(?:שירות|בטיחות|מוכנות|חוו?י?ית)[^,.;]*/g,
  /[,\s]*(?:לצורך|לטובת|עבור|למען|לשם)\s+(?:ה?בטיחות|שמירה על|ה?נוסעים|רווחת)[^,.;]*/g,
]

/** The whole of a reason that is only what it is good for. */
const ONLY_PRAISE = /^(?:ה?בטיחות(?:\s+ה?(?:נסיעה|נוסעים))?|(?:היערכות\s+ל)?ה?גידול(?:\s+\S+)?\s+במספר\s+ה?נוסעים)$/

const said = (text: string): LocalizedText | undefined => {
  const known = REASONS.find((r) => r.he === text || r.said?.includes(text))
  return known && { he: known.he, en: known.en, ru: known.ru, ar: known.ar }
}

/**
 * The reason without what tells a passenger nothing, in the wording it always has where it is a known one; nothing when
 * that was all there was. The prompts ask for no less: this is for when the model carries the announcement's words over.
 */
export const meaningfulReason = (reason: LocalizedText | null): LocalizedText | undefined => {
  if (!reason) return undefined
  const given = reason.he.trim().replace(OPENING, "")
  // The praise first: it opens with some of the same words
  const he = PRAISE.reduce((text, praise) => text.replace(praise, ""), reason.he.trim())
    .replace(OPENING, "")
    .replace(/^[\s,.;]+|[\s,.;]+$/g, "")
    .replace(/\s+/g, " ")
  if (!he || ONLY_PRAISE.test(he)) return undefined
  const known = said(he)
  if (known) return known
  if (he === given) return { ...reason, he }
  // The translations have the praise too: what it opens with is worded in all four, when it is a known one and only
  // where it is or how it is done comes after, not the works' own name ("עבודות מסילת 431")
  const opening = REASONS.flatMap((r) => [r.he, ...(r.said ?? [])])
    .filter((text) => he.startsWith(`${text} ב`) || he.startsWith(`${text} ו`))
    .sort((a, b) => b.length - a.length)[0]
  return (opening && said(opening)) || { ...reason, he }
}

/** What both prompts say of it. */
export const REASON_PROMPT = `- reason: why, as a label of a few words (at most five or so in each language), shown to passengers on a line of its own: sentence case, no trailing full stop, no dates, no station names, no "due to".
- It says what is being done or what happened, never what that is good for. Israel Railways' own praise tells a passenger nothing and is left out: "מצילות חיים", "חיוניות לבטיחות הנסיעה", "עבור שיפור השירות הרכבתי", "לטובת הנוסעים", "היערכות לגידול במספר הנוסעים". "בשל עבודות תשתית מצילות חיים, החיוניות לבטיחות הנסיעה באזור אשדוד" is just "עבודות תשתית".
- null when no cause is given, or nothing but that praise. Never guess one.
- When one of these is the cause, use exactly these words (Hebrew | English | Russian | Arabic):
${REASONS.map((r) => `  ${[r.he, r.en, r.ru, r.ar].join(" | ")}${r.said ? ` — also said: ${r.said.join(", ")}` : ""}`).join("\n")}
- For any other cause write a label like them, with the same meaning in all four languages. Keep the name the works go by, a project or a line, because passengers know them by it: "עבודות מסילת 431" / "Line 431 works", "חשמול קו העמק" / "Valley line electrification", not "חיבור מסילת 431 לרשת המסילות הארצית".`
