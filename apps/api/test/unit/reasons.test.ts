/**
 * reasons.test.ts — the cause of a change, out of the words Israel Railways really puts it in
 * (its WhatsApp and Telegram channels, March to September 2026, and its updates of December).
 */
import { describe, expect, test } from "bun:test"

import { REASONS, REASON_PROMPT, meaningfulReason } from "../../src/service-status/reasons"

const read = (he: string) => meaningfulReason({ he, en: "given", ru: "given", ar: "given" })

describe("meaningfulReason", () => {
  test.each([
    ["עבודות תשתית", "עבודות תשתית", "Infrastructure works"],
    ["עבודות תשתית מצילות חיים", "עבודות תשתית", "Infrastructure works"],
    ["בשל עבודות תשתית מצילות חיים, החיוניות לבטיחות הנסיעה באזור אשדוד", "עבודות תשתית", "Infrastructure works"],
    ["עבודות תשתית, החיוניות לבטיחות הנסיעה באזור נען", "עבודות תשתית", "Infrastructure works"],
    ["עבודות תחזוקה ותשתית, החיוניות לבטיחות הנסיעה באזור קריית מוצקין", "עבודות תשתית", "Infrastructure works"],
    ["לצורך עבודות תחזוקה חיוניות", "עבודות תחזוקה", "Maintenance works"],
    ["עבודות תשתית עבור שיפור השירות הרכבתי", "עבודות תשתית", "Infrastructure works"],
    ["עבודות תשתית מצילות חיים באזור באר שבע", "עבודות תשתית", "Infrastructure works"],
    [
      "לצורך עבודות לשדרוג ותחזוקת תשתיות המסילה, לטובת שיפור בטיחות הנסיעה והשירות הרכבתי",
      "עבודות תשתית",
      "Infrastructure works",
    ],
    ["עבודות תחזוקה בטיחותיות ומצילות חיים", "עבודות תחזוקה", "Maintenance works"],
    ["לצורך תרגיל בטחוני, לשיפור מוכנות לשעת חירום בקו לירושלים", "תרגיל ביטחוני", "Security exercise"],
    ["בשל שריפה בקרבת המסילה", "שריפה ליד המסילה", "Fire near the track"],
    ["תקלה של חברת חשמל", "תקלת חשמל", "Power failure"],
    ["תקלה בחשמול", "תקלה בחשמול", "Electrification fault"],
  ])("%s", (said, he, en) => {
    expect(read(said)).toMatchObject({ he, en })
  })

  test("a cause of its own keeps its words", () => {
    expect(read("עבודות מסילת 431")).toEqual({ he: "עבודות מסילת 431", en: "given", ru: "given", ar: "given" })
    expect(read("עבודות מסילת 431 מצילות חיים")?.he).toBe("עבודות מסילת 431")
    expect(read("בשל עבודות חשמול קו העמק, החיוניות לבטיחות הנסיעה")?.he).toBe("עבודות חשמול קו העמק")
    expect(read("הקמת מתקן ההתפלה גליל מערבי")?.he).toBe("הקמת מתקן ההתפלה גליל מערבי")
  })

  test.each([
    "",
    "עבור שיפור השירות הרכבתי",
    "לצורך שיפור השירות ובטיחות הנסיעה",
    "שיפור השירות",
    "בטיחות הנסיעה",
    "לטובת הנוסעים",
    "בשל בטיחות הנוסעים",
    "היערכות לגידול במספר הנוסעים",
    "לאור הגידול הצפוי במספר הנוסעים",
  ])("tells a passenger nothing: %s", (said) => {
    expect(read(said)).toBeUndefined()
  })

  test("every known one comes through as it is, from each way it is said", () => {
    for (const reason of REASONS) {
      const { said = [], ...text } = reason
      for (const he of [text.he, ...said]) expect(read(he)).toEqual(text)
      expect(REASON_PROMPT).toContain(text.ru)
    }
  })
})
