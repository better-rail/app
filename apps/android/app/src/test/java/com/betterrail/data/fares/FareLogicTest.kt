package com.betterrail.data.fares

import com.betterrail.data.stations.AppLanguage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** RN fare-helpers.test.ts */
class FareLogicTest {
    private fun profile(
        id: Int = 4,
        name: FareLocalized = FareLocalized("אזרח ותיק"),
        discounts: FarePrices = FarePrices(0.5, 0.5, 0.5),
        note: FareLocalized? = null,
    ) = FareProfile(id, name, discounts, note = note)

    private val prices = FarePrices(11.5, 23.0, 323.0)

    @Test
    fun `maps the legacy general value and a missing one onto the rail API's id`() {
        assertEquals(0, FareLogic.normalizeProfileCode(1))
        assertEquals(0, FareLogic.normalizeProfileCode(null))
        assertEquals(19, FareLogic.normalizeProfileCode(19))
    }

    @Test
    fun `uses the app label for a known profile, the rail API's name otherwise`() {
        assertEquals("Senior", FareLogic.profileName(profile(), AppLanguage.English, "Senior"))
        val unknown = profile(id = 99, name = FareLocalized("פרופיל חדש", en = "New profile"))
        assertEquals("New profile", FareLogic.profileName(unknown, AppLanguage.English, null))
        assertEquals("פרופיל חדש", FareLogic.profileName(unknown, AppLanguage.Russian, null))
    }

    @Test
    fun `picks the note's language, falls back to Hebrew and drops the asterisk`() {
        val withNote = profile(note = FareLocalized("*הנחה בטעינה", en = "*A discount at top-up."))
        assertEquals("A discount at top-up.", FareLogic.profileNote(withNote, AppLanguage.English))
        assertEquals("הנחה בטעינה", FareLogic.profileNote(withNote, AppLanguage.Arabic))
        assertNull(FareLogic.profileNote(profile(), AppLanguage.English))
        assertNull(FareLogic.profileNote(profile(note = FareLocalized(" * ", en = "")), AppLanguage.English))
    }

    @Test
    fun `applies a profile's rate per product, to the agora`() {
        assertEquals(5.75, FareLogic.applyDiscount(11.5, 0.5), 0.0)
        assertEquals(216.41, FareLogic.applyDiscount(323.0, 0.33), 0.0)
        assertEquals(0.0, FareLogic.applyDiscount(30.5, 1.0), 0.0)
        assertEquals(FarePrices(5.75, 11.5, 161.5), FareLogic.discountedPrices(prices, profile()))
        assertSame(prices, FareLogic.discountedPrices(prices, null))
    }

    @Test
    fun `recognises free travel and monthly-only discounts`() {
        assertTrue(FareLogic.ridesFree(profile(discounts = FarePrices(1.0, 1.0, 1.0))))
        assertFalse(FareLogic.ridesFree(profile(discounts = FarePrices(1.0, 1.0, 0.5))))
        assertTrue(FareLogic.hasMonthlyOnlyDiscount(profile(discounts = FarePrices(0.0, 0.0, 0.5))))
        assertFalse(FareLogic.hasMonthlyOnlyDiscount(profile(discounts = FarePrices(0.0, 0.0, 0.0))))
    }

    @Test
    fun `shows whole shekels bare and agorot without trailing zeros`() {
        assertEquals("23 ₪", FareLogic.formatPrice(23.0))
        assertEquals("11.5 ₪", FareLogic.formatPrice(11.5))
        assertEquals("5.75 ₪", FareLogic.formatPrice(5.75))
        assertEquals("0 ₪", FareLogic.formatPrice(0.0))
    }
}
