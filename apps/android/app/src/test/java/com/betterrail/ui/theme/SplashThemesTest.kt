package com.betterrail.ui.theme

import androidx.compose.ui.graphics.toArgb
import com.betterrail.R
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Test
import org.w3c.dom.Element
import java.io.File

/** The splash a launch shows is the page colour the planner's first frame draws, and a remembered one is never light. */
class SplashThemesTest {

    private fun entries(file: String, tag: String): Map<String, Element> {
        val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File("src/main/res/$file"))
        val nodes = doc.getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }.associateBy { it.getAttribute("name") }
    }

    private val dayColors = entries("values/colors.xml", "color")
    private val nightColors = dayColors + entries("values-night/colors.xml", "color")
    private val styles = entries("values/themes.xml", "style")

    private fun resolveColor(ref: String, night: Boolean): Int {
        if (ref.startsWith("#")) {
            val hex = ref.drop(1)
            return (if (hex.length == 6) "FF$hex" else hex).toLong(16).toInt()
        }
        val name = ref.removePrefix("@color/")
        return resolveColor((if (night) nightColors else dayColors).getValue(name).textContent.trim(), night)
    }

    /** A style's splash colour, following explicit and dotted-name parents as aapt does */
    private fun splashColor(style: String, night: Boolean): Int {
        val element = styles.getValue(style)
        val items = element.getElementsByTagName("item")
        for (i in 0 until items.length) {
            val item = items.item(i) as Element
            if (item.getAttribute("name") == "windowSplashScreenBackground") return resolveColor(item.textContent.trim(), night)
        }
        val parent = element.getAttribute("parent").ifEmpty { style.substringBeforeLast('.') }
        return splashColor(parent, night)
    }

    private fun styleName(id: Int) = R.style::class.java.fields.single { it.getInt(null) == id }.name.replace('_', '.')

    private fun pageColor(themeId: String, dark: Boolean): Int {
        val base = if (dark) DarkBaseColors else LightBaseColors
        val def = AccentThemes.definition(themeId) ?: return base.background.toArgb()
        return (if (dark) def.dark else def.light).colors.background.toArgb()
    }

    @Test
    fun aForcedDarkSchemeSplashesInItsThemesDarkPageColour() {
        for (theme in AccentThemes.ids) {
            val style = styleName(SplashThemes.styleFor(theme, ColorSchemePreference.Dark))
            // Fixed, whatever the system's mode: the remembered splash is also the dark alarm screen's
            for (systemDark in listOf(false, true)) {
                assertEquals("$theme ($style), system dark $systemDark", pageColor(theme, dark = true), splashColor(style, systemDark))
            }
        }
    }

    @Test
    fun otherwiseTheManifestSplashIsTheClassicPageFollowingTheSystem() {
        for (theme in AccentThemes.ids) {
            for (scheme in listOf(ColorSchemePreference.Automatic, ColorSchemePreference.Light)) {
                assertEquals("$theme/$scheme", SplashThemes.MANIFEST, SplashThemes.styleFor(theme, scheme))
            }
        }
        assertEquals(pageColor(AccentThemes.DEFAULT, dark = false), splashColor("Theme.BetterRail.Starting", night = false))
        assertEquals(pageColor(AccentThemes.DEFAULT, dark = true), splashColor("Theme.BetterRail.Starting", night = true))
    }

    @Test
    fun anUnknownStoredThemeSplashesAsTheClassicOne() {
        for (scheme in ColorSchemePreference.entries) {
            assertEquals(SplashThemes.styleFor(AccentThemes.DEFAULT, scheme), SplashThemes.styleFor("christmas", scheme))
            assertEquals(SplashThemes.styleFor(AccentThemes.DEFAULT, scheme), SplashThemes.styleFor(null, scheme))
        }
    }
}
