import { describe, expect, test } from "bun:test"
import { stationNameField, type LanguageCode } from "@better-rail/stations"
import { getStationById } from "@/data/stations"
import { stationLabelName } from "./station-label"

// The open station's label name next to the picked one, in each language, from the real station names.
const label = (openId: string, pickedId: string, language: LanguageCode) => {
  const field = stationNameField[language]
  return stationLabelName(getStationById(openId)![field], getStationById(pickedId)![field])
}

describe("stationLabelName", () => {
  test("drops the city both stations share", () => {
    // Savidor in place of HaShalom
    expect(label("3700", "4600", "he")).toBe("סבידור מרכז")
    expect(label("3700", "4600", "en")).toBe("Savidor Center")
    expect(label("3700", "4600", "ru")).toBe("Мерказ - Центральная")
  })

  test("keeps the full name when the cities are spelled differently", () => {
    expect(label("3700", "4600", "ar")).toBe("تل ابيب – ساڤيدور المركز")
    // HaShmona in place of Bat Galim: "Haifa Center" against "Haifa" in English
    expect(label("2100", "2200", "he")).toBe("מרכז השמונה")
    expect(label("2100", "2200", "en")).toBe("Haifa Center - HaShmona")
  })

  test("keeps the full name when a single word would be left", () => {
    // Hadera West in place of Hadera East
    expect(label("3100", "3900", "he")).toBe("חדרה - מערב")
    expect(label("3100", "3900", "en")).toBe("Hadera - West")
  })

  test("keeps the full name when either name has no separator", () => {
    // Netanya in place of Netanya Sapir; Modi'in Center in place of Pa'ate Modi'in
    expect(label("3300", "3310", "he")).toBe("נתניה")
    expect(label("400", "300", "he")).toBe("מודיעין - מרכז")
    expect(label("400", "300", "en")).toBe("Modi'in - Center")
  })

  test("splits at the first separator, hyphen or en dash, and trims", () => {
    expect(stationLabelName("City – North Gate", "City - South")).toBe("North Gate")
    expect(stationLabelName(" City - North Gate - East ", "City – South")).toBe("North Gate - East")
    expect(stationLabelName("City-North Gate", "City - South")).toBe("City-North Gate")
    expect(stationLabelName("Town - North Gate", "City - South")).toBe("Town - North Gate")
  })
})
