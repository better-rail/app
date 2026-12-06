package com.betterrail.data.links

import com.betterrail.data.prefs.FavoriteRoute
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AppLinksTest {
    @Test
    fun `widget links open their route, with the widget kind from the host`() {
        assertEquals(AppLink.WidgetRoute("4600", "680", "compact"), AppLinks.parse("betterrail://modern_widget2x2?originId=4600&destinationId=680"))
        assertEquals(AppLink.WidgetRoute("4600", "680", "wide"), AppLinks.parse("betterrail://modern_widget4x2?originId=4600&destinationId=680"))
        assertEquals(AppLink.WidgetRoute("4600", "680", "large"), AppLinks.parse("BetterRail://MODERN_WIDGET4x3?originId=4600&destinationId=680"))
        assertEquals(AppLink.WidgetRoute("4600", "680", null), AppLinks.parse("betterrail://widget?originId=4600&destinationId=680"))
        assertEquals(AppLink.WidgetRoute("4600", "680", "small"), AppLinks.parse("widget://route?originId=4600&destinationId=680&family=small"))
    }

    @Test
    fun `a widget link without two different known-shaped stations opens nothing`() {
        assertNull(AppLinks.parse("betterrail://modern_widget2x2?originId=4600"))
        assertNull(AppLinks.parse("betterrail://modern_widget2x2?originId=4600&destinationId=4600"))
        assertNull(AppLinks.parse("betterrail://modern_widget2x2?originId=4600&destinationId=..%2Fx"))
        assertNull(AppLinks.parse("betterrail://modern_widget2x2?originId=&destinationId=680"))
    }

    @Test
    fun `the live ride link and unknown links`() {
        assertEquals(AppLink.LiveRide, AppLinks.parse("betterrail://liveactivity"))
        assertEquals(AppLink.LiveRide, AppLinks.parse("liveactivity://open"))
        assertNull(AppLinks.parse("betterrail://route-list?originId=1&destinationId=2"))
        assertNull(AppLinks.parse("https://better-rail.co.il/routes/1/2"))
        assertNull(AppLinks.parse("betterrail://widgetx y"))
    }

    @Test
    fun `reads this app's shortcuts and the RN app's`() {
        assertEquals(AppLink.ShortcutRoute("3700", "680"), AppLinks.shortcut(AppLinks.SHORTCUT_ACTION, "3700", "680", null))
        assertEquals(
            AppLink.ShortcutRoute("3700", "680"),
            AppLinks.shortcut(AppLinks.LEGACY_SHORTCUT_ACTION, null, null, """{"originId":"3700","destinationId":"680"}"""),
        )
        assertNull(AppLinks.shortcut(AppLinks.LEGACY_SHORTCUT_ACTION, null, null, "not json"))
        assertNull(AppLinks.shortcut(AppLinks.LEGACY_SHORTCUT_ACTION, null, null, """{"originId":"3700"}"""))
        assertNull(AppLinks.shortcut("android.intent.action.MAIN", "3700", "680", null))
    }

    @Test
    fun `shortcuts are the first four favorites with known stations, by label or "From X"`() {
        val names = mapOf("1" to "One", "2" to "Two", "3" to "Three")
        val favorites = listOf(
            FavoriteRoute("a", "1", "2"),
            FavoriteRoute("gone", "1", "99"),
            FavoriteRoute("b", "2", "3", label = "Work"),
            FavoriteRoute("c", "3", "1", label = " "),
            FavoriteRoute("d", "1", "3"),
            FavoriteRoute("e", "2", "1"),
        )
        val shortcuts = HomeShortcuts.shortcuts(favorites, names::get, from = { "From $it" }, to = { "To $it" })
        assertEquals(listOf("favorite-a", "favorite-b", "favorite-c", "favorite-d"), shortcuts.map { it.id })
        assertEquals(HomeShortcuts.Shortcut("favorite-a", "From One", "To Two", "1", "2"), shortcuts[0])
        assertEquals(HomeShortcuts.Shortcut("favorite-b", "Work", null, "2", "3"), shortcuts[1])
        assertEquals("From Three", shortcuts[2].title)
    }

    @Test
    fun `shortcuts skip duplicates and same-station routes, and respect the device limit`() {
        val names = mapOf("1" to "One", "2" to "Two", "3" to "Three")
        val favorites = listOf(FavoriteRoute("a", "1", "2"), FavoriteRoute("a", "1", "3"), FavoriteRoute("s", "2", "2"), FavoriteRoute("b", "2", "3"))
        assertEquals(listOf("favorite-a", "favorite-b"), HomeShortcuts.shortcuts(favorites, names::get, { it }, { it }).map { it.id })
        assertEquals(listOf("favorite-a"), HomeShortcuts.shortcuts(favorites, names::get, { it }, { it }, max = 1).map { it.id })
    }

    @Test
    fun `pinned shortcuts of deleted favorites are found, beyond the four published`() {
        val favorites = (1..6).map { FavoriteRoute("f$it", "1", "2") }
        assertEquals(listOf("favorite-gone"), HomeShortcuts.orphanedPins(listOf("favorite-f6", "favorite-gone", "other"), favorites))
        assertEquals(listOf("favorite-f1"), HomeShortcuts.orphanedPins(listOf("favorite-f1"), emptyList()))
    }

    // Exported links: an arbitrary family value must not reach analytics
    @Test
    fun aWidgetLinksFamilyIsLimitedToTheKnownKinds() {
        assertEquals("wide", (AppLinks.parse("betterrail://modern_widget2x2?originId=3700&destinationId=4600&family=wide") as AppLink.WidgetRoute).family)
        assertEquals("compact", (AppLinks.parse("betterrail://modern_widget2x2?originId=3700&destinationId=4600&family=%3Cjunk%3E") as AppLink.WidgetRoute).family)
        assertEquals(null, (AppLinks.parse("widget://open?originId=3700&destinationId=4600&family=junk") as AppLink.WidgetRoute).family)
        assertEquals("small", (AppLinks.parse("widget://route?originId=3700&destinationId=4600&family=small") as AppLink.WidgetRoute).family)
    }
}
