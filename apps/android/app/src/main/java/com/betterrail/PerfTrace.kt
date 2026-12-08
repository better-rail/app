package com.betterrail

import android.os.Build
import android.os.Trace
import okhttp3.Interceptor
import okhttp3.Response
import java.util.concurrent.atomic.AtomicInteger

/**
 * Named trace sections (prefixed "BR:") that :macrobenchmark and Perfetto read. Only the benchmark build has them
 * ([BuildConfig.PERF_MARKERS]); everywhere else each call is a constant-false branch R8 removes.
 */
object PerfTrace {
    private val cookies = AtomicInteger()

    inline fun <T> section(name: String, block: () -> T): T {
        if (!BuildConfig.PERF_MARKERS) return block()
        Trace.beginSection(name)
        try {
            return block()
        } finally {
            Trace.endSection()
        }
    }

    fun beginAsync(name: String): Int {
        if (!BuildConfig.PERF_MARKERS) return 0
        val cookie = cookies.incrementAndGet()
        if (Build.VERSION.SDK_INT >= 29) Trace.beginAsyncSection(name, cookie)
        return cookie
    }

    fun endAsync(name: String, cookie: Int) {
        if (!BuildConfig.PERF_MARKERS) return
        if (Build.VERSION.SDK_INT >= 29) Trace.endAsyncSection(name, cookie)
    }

    /** For suspending work, which can resume on another thread */
    suspend inline fun <T> async(name: String, block: suspend () -> T): T {
        if (!BuildConfig.PERF_MARKERS) return block()
        val cookie = beginAsync(name)
        try {
            return block()
        } finally {
            endAsync(name, cookie)
        }
    }

    /** Marks the frame that first composes a loaded planner, so the trace shows when it was first drawn. */
    fun plannerComposed() {
        section("BR:plannerComposed") { }
    }

    // Find tapped → the route list's first rows composed
    @Volatile private var findCookie = 0

    fun findTapped() {
        findCookie = beginAsync(FIND_TO_LIST)
    }

    fun routeListShown() {
        val cookie = findCookie
        if (cookie != 0) endAsync(FIND_TO_LIST, cookie)
        findCookie = 0
    }

    private const val FIND_TO_LIST = "BR:findToRouteList"

    // A station search keystroke → the screen composed with that query's results
    @Volatile private var typed: Pair<String, Int>? = null

    fun queryTyped(text: String) {
        // Holds the query only while tracing for the benchmark
        if (!BuildConfig.PERF_MARKERS) return
        typed?.let { endAsync(KEYSTROKE, it.second) }
        typed = text to beginAsync(KEYSTROKE)
    }

    fun queryShown(text: String) {
        val pending = typed ?: return
        if (pending.first != text) return
        endAsync(KEYSTROKE, pending.second)
        typed = null
    }

    private const val KEYSTROKE = "BR:keystrokeToResults"

    /** The timetable request until its response headers arrive (OkHttp thread). */
    object HttpInterceptor : Interceptor {
        override fun intercept(chain: Interceptor.Chain): Response {
            if (!BuildConfig.PERF_MARKERS) return chain.proceed(chain.request())
            val name = if ("timetable" in chain.request().url.encodedPath) "BR:http.timetable" else "BR:http.other"
            return section(name) { chain.proceed(chain.request()) }
        }
    }
}
