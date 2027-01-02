package com.betterrail.macrobenchmark

import androidx.benchmark.macro.junit4.BaselineProfileRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Direction
import androidx.test.uiautomator.Until
import org.junit.After
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Records the app's Baseline Profile (and, for the launch, its Startup Profile) on the non-minified `profileCapture`
 * build. Run by perf/generate-profile.sh, which copies the output into app/src/main/generated/baselineProfiles.
 * Like the benchmarks, it stays clear of the haptic call sites it can (no swaps, long presses, scrubbing or
 * favorites); Service Status has one on each row, so the phone ticks there.
 */
@RunWith(AndroidJUnit4::class)
class BaselineProfileGenerator {

    @get:Rule
    val rule = BaselineProfileRule()

    /** Service Status is recorded on the app's made-up snapshot, the same at any hour */
    @Before
    fun simulateStatus() = simulatedStatus(true)

    @After
    fun realStatus() = simulatedStatus(false)

    /** Launch to the usable planner: also the Startup Profile (dex layout) */
    @Test
    fun startup() = rule.collect(packageName = TARGET, includeInStartupProfile = true, maxIterations = 8, stableIterations = 3) {
        pressHome()
        startActivityAndWait()
        device.findLabel(Labels.FIND)
    }

    /** The main journeys after launch */
    @Test
    fun journeys() = rule.collect(packageName = TARGET, includeInStartupProfile = false, maxIterations = 5, stableIterations = 2) {
        pressHome()
        startActivityAndWait()
        // Planner → Find → route list → scroll → details → back
        device.findLabel(Labels.FIND).click()
        device.awaitRoutes()
        Thread.sleep(1_000)
        val list = device.findObject(By.scrollable(true))
        list.setGestureMargins(device.displayWidth / 4, device.displayHeight / 10, device.displayWidth / 4, device.displayHeight / 10)
        repeat(3) { list.fling(Direction.DOWN) }
        repeat(3) { list.fling(Direction.UP) }
        Thread.sleep(500)
        device.findObjects(routeRow)[1].click()
        device.findLabel(Labels.START_RIDE, 5_000)
        Thread.sleep(1_000)
        // The train's past arrivals, for a train that has them
        if (device.tapIfShown(Labels.USUALLY)) {
            Thread.sleep(1_500)
            device.pressBack()
            device.findLabel(Labels.START_RIDE, 5_000)
        }
        device.pressBack()
        device.awaitRoutes()
        Thread.sleep(800)
        // The filter sheet, from the list's menu
        device.findLabel(Labels.ROUTE_ACTIONS).click()
        device.findLabel(Labels.FILTER).click()
        Thread.sleep(1_000)
        device.pressBack()
        Thread.sleep(500)
        device.pressBack()
        // Planner → station picker → a query
        device.findLabel(Labels.ORIGIN_STATION).click()
        check(device.wait(Until.hasObject(By.clazz("android.widget.EditText")), 5_000)) { "No search field" }
        val field = device.findObject(By.clazz("android.widget.EditText"))
        for (query in listOf("ח", "חי", "חיפ")) {
            field.text = query
            Thread.sleep(400)
        }
        device.pressBack()
        if (!device.wait(Until.hasObject(By.text(Labels.FIND)), 1_000)) device.pressBack()
        // Settings → Appearance: a theme and back
        device.findLabel(Labels.SETTINGS).click()
        device.findLabel(Labels.APPEARANCE).click()
        device.findLabel(Labels.THEME_HAIFA).click()
        Thread.sleep(800)
        device.findLabel(Labels.THEME_CLASSIC).click()
        Thread.sleep(800)
        // Service Status: the map and the lines, a line, a station, then the announced changes
        device.pressBack()
        device.pressBack()
        // Settings slides away over the planner, whose labels are already there: a tap before it's gone lands on it
        check(device.wait(Until.gone(By.text(Labels.APPEARANCE)), 5_000)) { "Settings still open" }
        device.findLabel(Labels.FIND)
        Thread.sleep(800)
        device.openStatusLineAndStation()
        device.pressBack()
        device.pressBack()
        device.findLabel(Labels.LINE)
        if (device.tapIfShown(Labels.STATUS_UPDATES)) {
            Thread.sleep(1_000)
            device.tapIfShown(Labels.STATUS_LINES)
            Thread.sleep(500)
        }
        // A website link straight to a list (the deep-link path)
        startActivityAndWait(routeLink())
        device.awaitRoutes()
        Thread.sleep(1_000)
    }

    companion object {
        @JvmStatic
        @BeforeClass
        fun prepare() = prepareApp()
    }
}
