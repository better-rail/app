package com.betterrail.ui.status

import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File

/** The line page's summary card: the generated strings it reads, so one train reads in the singular in every language. */
class LineStatusStringsTest {

    private fun resources(dir: String): Element =
        DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File("src/main/res/$dir/strings_generated.xml")).documentElement

    private fun string(dir: String, name: String): String {
        val nodes = resources(dir).getElementsByTagName("string")
        return (0 until nodes.length).map { nodes.item(it) as Element }.first { it.getAttribute("name") == name }.textContent
    }

    /** A plural's text for each quantity */
    private fun plural(dir: String, name: String): Map<String, String> {
        val nodes = resources(dir).getElementsByTagName("plurals")
        val plural = (0 until nodes.length).map { nodes.item(it) as Element }.first { it.getAttribute("name") == name }
        val items = plural.getElementsByTagName("item")
        return (0 until items.length).map { items.item(it) as Element }.associate { it.getAttribute("quantity") to it.textContent }
    }

    @Test
    fun oneTrainReadsInTheSingular() {
        val english = plural("values", "serviceStatus_trainsActive")
        assertEquals("1 train live on this line", english["one"])
        assertEquals("%1\$s trains live on this line", english["other"])
        assertEquals("רכבת אחת על הקו בזמן אמת", plural("values-iw", "serviceStatus_trainsActive")["one"])
        assertEquals("قطار واحد مباشر على الخط", plural("values-ar", "serviceStatus_trainsActive")["one"])
        // Every language has both forms, and the other form shows the count
        for (dir in listOf("values", "values-iw", "values-ar", "values-ru")) {
            val forms = plural(dir, "serviceStatus_trainsActive")
            assertTrue("$dir one", "one" in forms)
            assertTrue("$dir other", forms.getValue("other").contains("%1\$s"))
        }
    }

    @Test
    fun theCardSaysWhatWasReportedNotThatTrainsAreOnTime() {
        assertEquals("No disruptions reported", string("values", "serviceStatus_levelDescriptions_goodService"))
        assertEquals("Service halted on this line", string("values", "serviceStatus_levelDescriptions_suspended"))
        assertEquals("לא דווחו שיבושים בקו", string("values-iw", "serviceStatus_levelDescriptions_goodService"))
    }
}
