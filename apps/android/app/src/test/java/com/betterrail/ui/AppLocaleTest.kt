package com.betterrail.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AppLocaleTest {
    @Test
    fun `on Android 13+ an empty per-app locale is the system language, not the remembered choice`() {
        assertNull(AppLocale.chosenLanguageCode(frameworkKeepsLocale = true, framework = null, appCompat = { "ru" }, remembered = { "ru" }))
        assertEquals("he", AppLocale.chosenLanguageCode(frameworkKeepsLocale = true, framework = "he", appCompat = { null }, remembered = { "ru" }))
    }

    @Test
    fun `below Android 13 AppCompat's locale wins, then the remembered choice`() {
        assertEquals("ar", AppLocale.chosenLanguageCode(frameworkKeepsLocale = false, framework = null, appCompat = { "ar" }, remembered = { "ru" }))
        assertEquals("ru", AppLocale.chosenLanguageCode(frameworkKeepsLocale = false, framework = null, appCompat = { null }, remembered = { "ru" }))
    }

    @Test
    fun `below Android 13 the import fills the language only when none was chosen`() {
        assert(AppLocale.importsLanguage(null))
        assert(!AppLocale.importsLanguage("ru"))
    }
}
