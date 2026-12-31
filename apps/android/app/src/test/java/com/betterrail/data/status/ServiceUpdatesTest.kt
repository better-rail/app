package com.betterrail.data.status

import java.time.LocalDate
import java.time.LocalTime
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ServiceUpdatesTest {
    // As the app reads the API
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    // The iOS app's ServiceStatusTests.announcedChangesDecodeAndMayBeMissing
    @Test
    fun `announced changes decode and may be missing`() {
        val snapshot = json.decodeFromString<ServiceStatusSnapshot>(
            """
            { "schemaVersion": 1, "generatedAt": "2026-12-16T10:00:00.000Z", "lines": [], "updates": [
              { "id": "update:1", "category": "disruption", "status": "upcoming", "prominent": false,
                "title": { "he": "שינויים בקו החוף", "en": "Changes on the coastal line", "ru": "", "ar": "" },
                "reason": { "he": "עבודות תשתית", "en": "Infrastructure works", "ru": "", "ar": "" },
                "summary": { "he": "תחנת בנימינה תיסגר", "en": "Binyamina is closed", "ru": "", "ar": "" },
                "details": [{ "he": "היסעים ללא עלות", "en": "Shuttles are free", "ru": "", "ar": "" }],
                "lineIds": ["1", "2", "3"], "closedStationIds": ["2800"], "stationIds": ["2800", "3100"], "noticeIds": ["6b1d"],
                "closures": [{ "lineId": "1", "section": { "fromStationId": "2300", "toStationId": "3100", "stationIds": ["2800"] } }],
                "validity": { "from": "2027-01-08T00:00:00", "to": "2027-01-09T04:00:00" },
                "link": "https://www.rail.co.il?page=binyamina-080127" },
              { "id": "update:2", "category": "something new", "status": "something new", "prominent": true,
                "title": { "he": "א", "en": "A", "ru": "", "ar": "" }, "summary": { "he": "א", "en": "A", "ru": "", "ar": "" },
                "details": [], "lineIds": [], "validity": { "from": "2026-12-16T00:00:00", "to": null } }
            ] }
            """,
        )
        val updates = snapshot.updates.orEmpty()
        assertEquals(listOf(ServiceUpdateStatus.Upcoming, ServiceUpdateStatus.Current), updates.map { it.status })
        assertEquals(listOf(false, true), updates.map { it.prominent })
        assertEquals(listOf("Infrastructure works", null), updates.map { it.reason?.en })
        assertEquals(listOf("Shuttles are free"), updates[0].details.map { it.en })
        assertEquals("2027-01-09T04:00:00", updates[0].validity.to)
        assertEquals(listOf("1"), updates[0].closures.map { it.lineId })
        assertEquals("3100", updates[0].closures[0].section.toStationId)
        assertEquals(listOf("2800"), updates[0].closedStationIds)
        assertEquals(listOf("2800", "3100"), updates[0].stationIds)
        assertEquals(listOf("6b1d"), updates[0].noticeIds)
        assertEquals(emptyList<LineClosure>(), updates[1].closures)
        assertEquals(emptyList<String>(), updates[1].stationIds + updates[1].noticeIds)
        assertNull(updates[1].link)
        assertNull(updates[1].validity.to)
        // An older server sends none
        assertNull(json.decodeFromString<ServiceStatusSnapshot>("""{ "schemaVersion": 1, "lines": [] }""").updates)
    }

    private fun dates(status: ServiceUpdateStatus, from: String?, to: String?, fromGiven: Boolean = false, toGiven: Boolean = false) =
        ServiceUpdate(id = "u", status = status, validity = DisruptionValidity(from, to, fromGiven, toGiven)).dates

    private fun day(month: Int, day: Int) = LocalDate.of(if (month == 12) 2026 else 2027, month, day)

    private fun moment(month: Int, day: Int, part: DayPart? = null) = ServiceMoment(day(month, day), part)

    // The iOS app's ServiceStatusTextTests.anAnnouncedChangeSaysWhenInAsFewWordsAsItTakes
    @Test
    fun `a change to come says when in as few words as it takes`() {
        fun upcoming(from: String, to: String?) = dates(ServiceUpdateStatus.Upcoming, from, to)
        fun on(day: Int, part: DayPart? = null) = ServiceDates.On(moment(1, day, part))

        // One day of service, which ends in the small hours of the next
        assertEquals(on(8), upcoming("2027-01-08T00:00:00", "2027-01-09T04:00:00"))
        assertEquals(on(8), upcoming("2027-01-08T00:00:00", "2027-01-08T23:59:00"))
        assertEquals(on(8), upcoming("2027-01-08T05:00:00", "2027-01-09T04:00:00"))
        // The end of Shabbat, which the feed has begin at 16:00
        assertEquals(on(2, DayPart.Evening), upcoming("2027-01-02T16:00:00", "2027-01-03T04:00:00"))
        // Some of a day
        assertEquals(
            ServiceDates.Within(day(1, 8), DayPart.Morning, DayPart.Noon),
            upcoming("2027-01-08T00:00:00", "2027-01-08T12:00:00"),
        )
        assertEquals(
            ServiceDates.Within(day(1, 7), DayPart.Afternoon, DayPart.Night),
            upcoming("2027-01-07T14:00:00", "2027-01-08T04:00:00"),
        )
        assertEquals(on(7, DayPart.Morning), upcoming("2027-01-07T08:00:00", "2027-01-07T11:00:00"))
        assertEquals(on(7, DayPart.Evening), upcoming("2027-01-07T20:00:00", "2027-01-07T23:15:00"))
        assertEquals(on(7, DayPart.Night), upcoming("2027-01-07T22:00:00", "2027-01-08T04:00:00"))
        // The small hours are the night of the day before
        assertEquals(on(7, DayPart.Night), upcoming("2027-01-08T01:00:00", "2027-01-08T03:00:00"))
        assertEquals(on(7, DayPart.Night), upcoming("2027-01-08T00:00:00", "2027-01-08T04:00:00"))
        assertEquals(
            ServiceDates.Range(moment(1, 8), moment(1, 9, DayPart.Evening)),
            upcoming("2027-01-08T00:00:00", "2027-01-09T18:00:00"),
        )
        assertEquals(
            ServiceDates.Range(moment(1, 7, DayPart.Night), moment(1, 9)),
            upcoming("2027-01-07T22:00:00", "2027-01-10T04:00:00"),
        )
        assertEquals(ServiceDates.From(moment(1, 10)), upcoming("2027-01-10T00:00:00", null))
        assertEquals(ServiceDates.From(moment(1, 9, DayPart.Evening)), upcoming("2027-01-09T16:00:00", null))
    }

    @Test
    fun `a change in force says until when, or since when`() {
        fun current(from: String?, to: String?) = dates(ServiceUpdateStatus.Current, from, to)

        assertEquals(ServiceDates.Until(moment(1, 8)), current("2027-01-08T00:00:00", "2027-01-09T04:00:00"))
        assertEquals(ServiceDates.Until(moment(1, 2, DayPart.Night)), current("2027-01-02T16:00:00", "2027-01-03T04:00:00"))
        assertEquals(ServiceDates.Until(moment(12, 30, DayPart.Noon)), current("2026-12-30T07:08:07", "2026-12-30T13:00:00"))
        assertEquals(ServiceDates.Since(moment(12, 26)), current("2026-12-26T18:00:00", null))
        // A fault past midnight that ends before the first trains
        assertEquals(ServiceDates.Until(moment(1, 7, DayPart.Night)), current("2027-01-08T01:00:00", "2027-01-08T03:00:00"))
        assertNull(current("soon", null))
        // Nobody said since when
        assertNull(current(null, null))
        assertEquals(ServiceDates.Until(moment(1, 8)), current(null, "2027-01-09T04:00:00"))
        assertEquals(ServiceDates.Until(moment(1, 9, DayPart.Evening)), current(null, "2027-01-09T18:00:00"))
        val sent = Json.decodeFromString<DisruptionValidity>("""{ "from": null, "to": null }""")
        assertEquals(DisruptionValidity(null, null), sent)
    }

    // The iOS app's ServiceStatusTextTests.anAnnouncedChangeSaysWhenInAsFewWordsAsItTakes
    @Test
    fun `the hours Israel Railways gave are shown as it gave them`() {
        fun upcoming(from: String, to: String?, fromGiven: Boolean = false, toGiven: Boolean = false) =
            dates(ServiceUpdateStatus.Upcoming, from, to, fromGiven, toGiven)
        fun current(from: String, to: String?, fromGiven: Boolean = false, toGiven: Boolean = false) =
            dates(ServiceUpdateStatus.Current, from, to, fromGiven, toGiven)
        fun at(month: Int, day: Int, hour: Int, minute: Int = 0) = ServiceMoment(day(month, day), time = LocalTime.of(hour, minute))

        assertEquals(
            ServiceDates.Hours(day(1, 7), LocalTime.of(20, 0), LocalTime.of(23, 30)),
            upcoming("2027-01-07T20:00:00", "2027-01-07T23:30:00", fromGiven = true, toGiven = true),
        )
        assertEquals(
            ServiceDates.Range(at(1, 7, 22), at(1, 10, 4)),
            upcoming("2027-01-07T22:00:00", "2027-01-10T04:00:00", fromGiven = true, toGiven = true),
        )
        assertEquals(
            ServiceDates.Range(at(1, 7, 22), moment(1, 9)),
            upcoming("2027-01-07T22:00:00", "2027-01-10T04:00:00", fromGiven = true),
        )
        assertEquals(
            ServiceDates.After(day(1, 7), LocalTime.of(22, 0)),
            upcoming("2027-01-07T22:00:00", "2027-01-08T04:00:00", fromGiven = true),
        )
        assertEquals(
            ServiceDates.After(day(1, 8), LocalTime.of(1, 0)),
            upcoming("2027-01-08T01:00:00", "2027-01-08T04:00:00", fromGiven = true),
        )
        assertEquals(
            ServiceDates.Before(moment(1, 8), LocalTime.NOON),
            upcoming("2027-01-08T00:00:00", "2027-01-08T12:00:00", toGiven = true),
        )
        assertEquals(
            ServiceDates.Before(moment(1, 2, DayPart.Evening), LocalTime.of(23, 0)),
            upcoming("2027-01-02T16:00:00", "2027-01-02T23:00:00", toGiven = true),
        )
        assertEquals(ServiceDates.From(at(1, 10, 14)), upcoming("2027-01-10T14:00:00", null, fromGiven = true))
        assertEquals(ServiceDates.Until(at(12, 30, 14, 30)), current("2026-12-30T07:08:07", "2026-12-30T14:30:00", toGiven = true))
        assertEquals(ServiceDates.Until(moment(12, 30, DayPart.Night)), current("2026-12-30T07:00:00", "2026-12-31T04:00:00", fromGiven = true))
        assertEquals(ServiceDates.Since(at(12, 30, 7)), current("2026-12-30T07:00:00", null, fromGiven = true))
        // An older server doesn't tell
        assertEquals(DisruptionValidity("a", "b"), Json.decodeFromString<DisruptionValidity>("""{ "from": "a", "to": "b" }"""))
    }

    @Test
    fun `a disruption says until when`() {
        fun until(from: String?, to: String?) = Disruption(id = "d", validity = DisruptionValidity(from, to)).until

        assertEquals(ServiceDates.Until(moment(1, 9)), until("2027-01-07T22:00:00", "2027-01-10T04:00:00"))
        assertNull(until("2027-01-07T22:00:00", null))
    }
}
