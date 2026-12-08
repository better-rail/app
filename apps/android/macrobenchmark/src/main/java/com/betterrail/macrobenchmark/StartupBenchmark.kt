package com.betterrail.macrobenchmark

import androidx.benchmark.macro.CompilationMode
import androidx.benchmark.macro.ExperimentalMetricApi
import androidx.benchmark.macro.StartupMode
import androidx.benchmark.macro.StartupTimingMetric
import androidx.benchmark.macro.TraceSectionMetric
import androidx.benchmark.macro.junit4.MacrobenchmarkRule
import org.junit.BeforeClass
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * Launch to the planner: time to initial display, and to full display (the planner's `ReportDrawn`: stations and
 * Find on screen). The route's stations come from the run script's first link; the planner opens at "now".
 */
@RunWith(Parameterized::class)
@OptIn(ExperimentalMetricApi::class)
class StartupBenchmark(private val compilation: CompilationMode) {

    @get:Rule
    val rule = MacrobenchmarkRule()

    @Test
    fun cold() = startup(StartupMode.COLD)

    @Test
    fun warm() = startup(StartupMode.WARM)

    @Test
    fun hot() = startup(StartupMode.HOT)

    private fun startup(mode: StartupMode) = rule.measureRepeated(
        packageName = TARGET,
        metrics = listOf(StartupTimingMetric()) + STARTUP_SECTIONS.map { TraceSectionMetric(it, TraceSectionMetric.Mode.First) },
        compilationMode = compilation,
        startupMode = mode,
        iterations = Args.iterations(15),
        setupBlock = { pressHome() },
    ) {
        startActivityAndWait()
        device.findLabel(Labels.FIND)
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun modes() = Args.compilationModes()

        @JvmStatic
        @BeforeClass
        fun prepare() = prepareApp()

        val STARTUP_SECTIONS = listOf(
            "bindApplication",
            "BR:App.inject",
            "BR:App.crashReporting",
            "BR:App.channels",
            "activityStart",
            "activityResume",
            "BR:ready.stations",
        )
    }
}
