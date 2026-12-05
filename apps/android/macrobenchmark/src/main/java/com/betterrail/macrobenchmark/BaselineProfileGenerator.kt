package com.betterrail.macrobenchmark

import androidx.benchmark.macro.junit4.BaselineProfileRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.uiautomator.By
import androidx.test.uiautomator.Direction
import androidx.test.uiautomator.Until
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Records the app's Baseline Profile (and, for the launch, its Startup Profile) on the non-minified `profileCapture`
 * build. Run by perf/generate-profile.sh, which copies the output into app/src/main/generated/baselineProfiles.
 * Like the benchmarks, it stays clear of every haptic call site (no swaps, long presses, scrubbing or favorites).
 */
@RunWith(AndroidJUnit4::class)
class BaselineProfileGenerator {

    @get:Rule
    val rule = BaselineProfileRule()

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
        device.findLabel(Labels.TRAIN_INFO, 5_000)
        Thread.sleep(1_000)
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
