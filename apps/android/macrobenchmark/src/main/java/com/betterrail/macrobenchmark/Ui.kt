package com.betterrail.macrobenchmark

import android.content.Intent
import android.net.Uri
import androidx.benchmark.macro.BaselineProfileMode
import androidx.benchmark.macro.CompilationMode
import androidx.benchmark.macro.MacrobenchmarkScope
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters

const val TARGET = "com.betterrail.composebench"
private const val ACTIVITY = "com.betterrail.MainActivity"

// Tel Aviv Savidor Center → Haifa Hof HaKarmel
private const val ORIGIN = "3700"
private const val DESTINATION = "2300"

// The app runs in Hebrew (set by the run script with `cmd locale set-app-locales`)
object Labels {
    const val FIND = "חישוב מסלול"
    const val SETTINGS = "הגדרות"
    const val APPEARANCE = "תצוגה"
    const val ORIGIN_STATION = "תל אביב - סבידור מרכז"
    const val TRAIN_INFO = "פרטי רכבת"
    const val THEME_HAIFA = "חיפה"
    const val THEME_CLASSIC = "קלאסי"
    const val ROUTE_ACTIONS = "פעולות"
    const val FILTER = "סינון"
}

/** Instrumentation arguments: `br.iterations`, `br.compilation` (none, partial; comma-separated) */
object Args {
    private val args get() = InstrumentationRegistry.getArguments()
    fun iterations(default: Int) = args.getString("br.iterations")?.toIntOrNull() ?: default

    fun compilationModes(): List<CompilationMode> = (args.getString("br.compilation") ?: "none").split(",").map {
        when (it.trim()) {
            "none" -> CompilationMode.None()
            "partial" -> CompilationMode.Partial(BaselineProfileMode.Require)
            "full" -> CompilationMode.Full()
            else -> error("Unknown compilation mode $it")
        }
    }
}

/** The next Sunday in Israel: a full day of trains whatever day the benchmark runs. */
val serviceDay: LocalDate = LocalDate.now(ZoneId.of("Asia/Jerusalem")).with(TemporalAdjusters.next(DayOfWeek.SUNDAY))

/** A better-rail.co.il routes link: opens the route list and sets the planner's stations and time. */
fun routeLink(time: LocalTime = LocalTime.of(6, 0)): Intent = Intent(
    Intent.ACTION_VIEW,
    Uri.parse(
        "https://better-rail.co.il/routes/$ORIGIN/$DESTINATION?date=${serviceDay.format(DateTimeFormatter.ISO_LOCAL_DATE)}" +
            "&time=${time.format(DateTimeFormatter.ofPattern("HH:mm"))}",
    ),
).setClassName(TARGET, ACTIVITY).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

/** Compose exposes a label as text or content description depending on the node. */
fun UiDevice.findLabel(text: String, timeoutMs: Long = 10_000): UiObject2 {
    val selectors = listOf(By.text(text), By.desc(text), By.textContains(text), By.descContains(text))
    val deadline = System.currentTimeMillis() + timeoutMs
    while (System.currentTimeMillis() < deadline) {
        for (selector in selectors) findObject(selector)?.let { return it }
        Thread.sleep(50)
    }
    error("\"$text\" not on screen after ${timeoutMs}ms")
}

val routeRow: BySelector = By.longClickable(true).clickable(true)

fun UiDevice.awaitRoutes(timeoutMs: Long = 15_000) {
    check(wait(Until.hasObject(routeRow), timeoutMs)) { "No route rows after ${timeoutMs}ms" }
}

/**
 * Once per class: the app in Hebrew and the planner on the benchmark route. A link sets the stations, which persist;
 * the per-app locale is set on the package (reset by a reinstall).
 */
fun prepareApp() {
    val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    device.executeShellCommand("cmd locale set-app-locales $TARGET --user 0 --locales he")
    device.executeShellCommand("am force-stop $TARGET")
    val context = InstrumentationRegistry.getInstrumentation().context
    context.startActivity(routeLink())
    device.awaitRoutes(20_000)
    device.executeShellCommand("am force-stop $TARGET")
}

/** A fresh process on the planner, the route's stations and time set by the link. */
fun MacrobenchmarkScope.openPlanner() {
    killProcess()
    startActivityAndWait()
    device.findLabel(Labels.FIND)
}

/** A fresh process on the route list, its search loaded. */
fun MacrobenchmarkScope.openRouteList(time: LocalTime = LocalTime.of(6, 0)) {
    killProcess()
    startActivityAndWait(routeLink(time))
    device.awaitRoutes()
}
