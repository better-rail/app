package com.betterrail.macrobenchmark

import androidx.benchmark.macro.CompilationMode
import androidx.benchmark.macro.ExperimentalMetricApi
import androidx.benchmark.macro.FrameTimingMetric
import androidx.benchmark.macro.MacrobenchmarkScope
import androidx.benchmark.macro.Metric
import androidx.benchmark.macro.TraceSectionMetric
import androidx.benchmark.macro.junit4.MacrobenchmarkRule
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Direction
import androidx.test.uiautomator.Until
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.time.LocalTime

/**
 * The main journeys, each from a fresh process so every iteration starts from the same (JIT-cold) state.
 * Frame timing plus the app's "BR:" trace sections; async sections are read from the traces by perf/analyze.py.
 */
@RunWith(Parameterized::class)
@OptIn(ExperimentalMetricApi::class)
class JourneyBenchmarks(private val compilation: CompilationMode) {

    @get:Rule
    val rule = MacrobenchmarkRule()

    private fun journey(
        sections: List<TraceSectionMetric> = emptyList(),
        setup: MacrobenchmarkScope.() -> Unit,
        measure: MacrobenchmarkScope.() -> Unit,
    ) = rule.measureRepeated(
        packageName = TARGET,
        metrics = listOf<Metric>(FrameTimingMetric()) + sections,
        compilationMode = compilation,
        startupMode = null,
        iterations = Args.iterations(8),
        setupBlock = setup,
        measureBlock = measure,
    )

    /** (a) Planner → Find → route list, its search already prefetched by the planner (warm cache). */
    @Test
    fun findWarmCache() = journey(
        sections = SEARCH_SECTIONS,
        setup = {
            // The link loads the search and sets the planner to it; back on the planner its prefetch hits the cache
            openRouteList()
            device.pressBack()
            device.findLabel(Labels.FIND)
            Thread.sleep(2_000)
        },
    ) {
        device.findLabel(Labels.FIND).click()
        device.awaitRoutes()
        Thread.sleep(1_000)
    }

    /** (a) Route list opened with nothing cached: the search runs on the critical path (a link to a new time). */
    @Test
    fun routeListColdCache() {
        var iteration = 0
        journey(
            sections = SEARCH_SECTIONS,
            setup = {
                openPlanner()
                Thread.sleep(2_000)
            },
        ) {
            // A different minute each time: a new search key, so nothing is cached
            startActivityAndWait(routeLink(LocalTime.of(6, 0).plusMinutes(7L * iteration++)))
            device.awaitRoutes()
            Thread.sleep(1_000)
        }
    }

    /** (b) Fling down through the day's routes to the end, then back up to the top. */
    @Test
    fun routeListScroll() = journey(
        setup = {
            openRouteList(LocalTime.of(5, 0))
            Thread.sleep(1_500)
        },
    ) {
        val list = device.findObject(By.scrollable(true))
        // Clear of the hour index bar on the leading edge and the system gesture areas
        list.setGestureMargins(device.displayWidth / 4, device.displayHeight / 10, device.displayWidth / 4, device.displayHeight / 10)
        var flings = 0
        while (list.fling(Direction.DOWN) && flings++ < 15) Unit
        flings = 0
        while (list.fling(Direction.UP) && flings++ < 15) Unit
        Thread.sleep(500)
    }

    /** (c) Route list → route details (pinned station header) → back. */
    @Test
    fun routeDetailsAndBack() = journey(
        setup = {
            openRouteList()
            Thread.sleep(1_500)
        },
    ) {
        device.findObjects(routeRow)[2].click()
        device.findLabel(Labels.START_RIDE, 5_000)
        Thread.sleep(1_500)
        device.pressBack()
        device.awaitRoutes()
        Thread.sleep(1_500)
    }

    /** (d) The station picker: a three-letter Hebrew query typed one letter at a time. */
    @Test
    fun stationSearch() = journey(
        sections = listOf(section("BR:stationSearch", TraceSectionMetric.Mode.Sum, "sum"), section("BR:stationSearch", TraceSectionMetric.Mode.Max, "max")),
        setup = {
            openPlanner()
            Thread.sleep(1_000)
            device.findLabel(Labels.ORIGIN_STATION).click()
            check(device.wait(Until.hasObject(By.clazz("android.widget.EditText")), 5_000)) { "No search field" }
            Thread.sleep(1_000)
        },
    ) {
        val field = device.findObject(By.clazz("android.widget.EditText"))
        for (query in listOf("ח", "חי", "חיפ")) {
            field.text = query
            Thread.sleep(800)
        }
    }

    /** (e) Settings → Appearance: switch the theme to Haifa and back to Classic. */
    @Test
    fun switchTheme() = journey(
        setup = {
            openPlanner()
            device.findLabel(Labels.SETTINGS).click()
            device.findLabel(Labels.APPEARANCE).click()
            device.findLabel(Labels.THEME_HAIFA)
            Thread.sleep(1_000)
        },
    ) {
        device.findLabel(Labels.THEME_HAIFA).click()
        Thread.sleep(1_500)
        device.findLabel(Labels.THEME_CLASSIC).click()
        Thread.sleep(1_500)
    }

    /** (f) Planner → Service Status (the lines over the map) → a line → one of its stations → back to the lines. */
    @Test
    fun serviceStatus() {
        simulatedStatus(true)
        try {
            journey(
                setup = {
                    openPlanner()
                    // The planner's status glance has loaded the snapshot the screen opens with
                    Thread.sleep(2_000)
                },
            ) {
                device.openStatusLineAndStation()
                device.pressBack()
                Thread.sleep(1_000)
                device.pressBack()
                device.findLabel(Labels.LINE)
                Thread.sleep(1_000)
            }
        } finally {
            simulatedStatus(false)
        }
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun modes() = Args.compilationModes()

        @JvmStatic
        @BeforeClass
        fun prepare() = prepareApp()

        private fun section(name: String, mode: TraceSectionMetric.Mode, label: String) = TraceSectionMetric(name, mode, "$name.$label")

        val SEARCH_SECTIONS = listOf(
            section("BR:http.timetable", TraceSectionMetric.Mode.Sum, "sum"),
            section("BR:mapTravels", TraceSectionMetric.Mode.Sum, "sum"),
            section("BR:organize", TraceSectionMetric.Mode.Sum, "sum"),
        )
    }
}
