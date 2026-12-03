import { test, expect } from "bun:test"
import { stations } from "@better-rail/stations"
import { splitStationName } from "./split-station-name"

test("splits a city from its station", () => {
  expect(splitStationName("תל אביב - סבידור מרכז")).toEqual({ title: "תל אביב", subtitle: "סבידור מרכז" })
  expect(splitStationName("פתח תקווה  - קריית אריה")).toEqual({ title: "פתח תקווה", subtitle: "קריית אריה" })
  expect(splitStationName("تل ابيب – ساڤيدور المركز")).toEqual({ title: "تل ابيب", subtitle: "ساڤيدور المركز" })
  expect(splitStationName("מרכזית המפרץ (לב המפרץ)")).toEqual({ title: "מרכזית המפרץ", subtitle: "לב המפרץ" })
  expect(splitStationName("Тель-Авив - Мерказ - Центральная")).toEqual({ title: "Тель-Авив", subtitle: "Мерказ - Центральная" })
})

test("keeps single names whole", () => {
  expect(splitStationName("הרצליה")).toEqual({ title: "הרצליה" })
  expect(splitStationName("Кфар-Саба")).toEqual({ title: "Кфар-Саба" })
  expect(splitStationName("Беер - Шева Цафон")).toEqual({ title: "Беер-Шева", subtitle: "Цафон" })
})

test("every station name splits into a non-empty title", () => {
  for (const station of stations) {
    for (const name of [station.hebrew, station.english, station.russian, station.arabic]) {
      const { title, subtitle } = splitStationName(name)
      expect(title.length).toBeGreaterThan(0)
      // A one-letter title means the split landed inside a word
      expect(title.length).toBeGreaterThan(1)
      if (subtitle !== undefined) expect(subtitle.length).toBeGreaterThan(0)
    }
  }
})
