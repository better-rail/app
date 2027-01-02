package com.betterrail.data.ride

import com.betterrail.BuildConfig
import com.betterrail.data.routes.RouteItem
import java.util.UUID

/**
 * Debug builds only (`setprop debug.betterrail.localrides 1`): a ride that never reaches the server, so a real search
 * result can be ridden without a push token. Release builds never select it.
 */
object LocalRideBackend : RideBackend {
    override val needsPushToken = false

    override suspend fun startRide(route: RouteItem, token: String?, locale: String) = RideEvents.LOCAL_RIDE_PREFIX + UUID.randomUUID()

    override suspend fun endRide(rideId: String) = true

    override suspend fun updateToken(rideId: String, token: String) = true

    override suspend fun setAlarm(rideId: String, token: String, alarmId: String, leadMinutes: Int, stops: List<Int>, locale: String): List<AlarmStop>? = null

    override suspend fun removeAlarm(rideId: String) = true
}

object DebugProps {
    val localRides: Boolean by lazy { BuildConfig.DEBUG && property("debug.betterrail.localrides") == "1" }

    /** `setprop debug.betterrail.fakevouchers 1`: vouchers are ordered from an in-app fake, never Israel Railways */
    val fakeVouchers: Boolean by lazy { BuildConfig.DEBUG && property("debug.betterrail.fakevouchers") == "1" }

    /**
     * `setprop debug.betterrail.simulatestatus 1`: the status screens show a made-up snapshot with every kind of
     * disruption (RN SIMULATE_SERVICE_STATUS), for working on them while no trains run. The measurement builds have a
     * property of their own, `debug.betterrail.perfstatus`, which :macrobenchmark sets around what it does on the
     * status screens: the same lines at any hour, and the debug builds on the device are left as they were.
     */
    val simulateServiceStatus: Boolean by lazy {
        (BuildConfig.DEBUG && property("debug.betterrail.simulatestatus") == "1") ||
            (BuildConfig.PERF_MARKERS && property("debug.betterrail.perfstatus") == "1")
    }

    /** `setprop debug.betterrail.simulatehistory 1`: made-up days in the trains' history, for every state its sheet has */
    val simulateTrainHistory: Boolean by lazy { BuildConfig.DEBUG && property("debug.betterrail.simulatehistory") == "1" }

    /** `setprop debug.betterrail.flags "key=value;…"`: feature flags as if PostHog sent them */
    val flagOverrides: String? by lazy { if (BuildConfig.DEBUG) property("debug.betterrail.flags")?.takeIf { it.isNotBlank() } else null }

    fun property(name: String): String? = runCatching {
        ProcessBuilder("getprop", name).start().inputStream.bufferedReader().use { it.readLine()?.trim() }
    }.getOrNull()
}
