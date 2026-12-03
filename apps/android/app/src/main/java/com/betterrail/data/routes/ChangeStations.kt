package com.betterrail.data.routes

import com.betterrail.generated.generatedIslandPlatforms
import java.time.LocalDateTime

/** Both platforms share one island, so switching between them is a walk across the platform. */
fun acrossTheIsland(stationId: String, a: Int, b: Int): Boolean {
    if (a == b) return false
    return generatedIslandPlatforms[stationId]?.any { (x, y) -> (a == x || a == y) && (b == x || b == y) } ?: false
}

private const val MIN_CONNECTION_MINUTES = 5
private const val MIN_CONNECTION_SAME_PLATFORM_MINUTES = 4
private const val DAY_MINUTES = 24 * 60
private const val SAVIDOR_STATION_ID = 3700

private fun minutesOfDay(time: String?): Int? {
    val parts = time?.split(":") ?: return null
    val hours = parts.getOrNull(0)?.toIntOrNull() ?: return null
    val minutes = parts.getOrNull(1)?.toIntOrNull() ?: return null
    return hours * 60 + minutes
}

// Whether the second train leaves the station late enough to be caught off the first
private fun canConnectAt(first: Train, second: Train, stationId: Int): Boolean {
    val off = first.routeStations.firstOrNull { it.stationId == stationId }
    val on = second.routeStations.firstOrNull { it.stationId == stationId }
    val offAt = minutesOfDay(off?.arrivalTime)
    val onAt = minutesOfDay(on?.arrivalTime)
    if (off == null || on == null || offAt == null || onAt == null) return true
    // Past midnight the clock wraps, so a gap over half a day means the second train left first
    val wait = (onAt - offAt + DAY_MINUTES) % DAY_MINUTES
    if (wait > DAY_MINUTES / 2) return false
    val stayingPut = off.platform > 0 && on.platform > 0 &&
        (off.platform == on.platform ||
            (stationId == SAVIDOR_STATION_ID && acrossTheIsland(stationId.toString(), off.platform, on.platform)))
    return wait >= if (stayingPut) MIN_CONNECTION_SAME_PLATFORM_MINUTES else MIN_CONNECTION_MINUTES
}

/** Stops both trains share between boarding and alighting where the change can be made, minus the current one. */
fun alternativeChangeStations(first: Train, second: Train): List<String> {
    val firstRun = first.routeStations.map { it.stationId }
    val secondRun = second.routeStations.map { it.stationId }
    val boardAt = firstRun.indexOf(first.originStationId)
    val alightAt = secondRun.indexOf(second.destinationStationId)
    val afterBoarding = firstRun.drop(boardAt + 1)
    val beforeAlighting = (if (alightAt == -1) secondRun else secondRun.take(alightAt)).toSet()
    return afterBoarding
        .filter { it != first.destinationStationId && it in beforeAlighting }
        .filter { canConnectAt(first, second, it) }
        .map { it.toString() }
}

/**
 * What the live positions say about a connecting train the late train may not make:
 * still standing at the change station past its departure, already left, or nothing to add.
 */
enum class ConnectionStatus { StillAtStation, Left, Unknown }

private fun runIndex(train: Train, stationId: Int) = train.routeStations.indexOfFirst { it.stationId == stationId }

private fun isBefore(train: Train, stationId: Int): Boolean {
    val current = train.position?.currentLastStation ?: return false
    if (current == 0) return false
    val currentIndex = runIndex(train, current)
    val stationIndex = runIndex(train, stationId)
    return currentIndex != -1 && stationIndex != -1 && currentIndex < stationIndex
}

fun connectionStatus(first: Train, second: Train, now: LocalDateTime): ConnectionStatus {
    val stationId = second.originStationId
    // Once the first train is at the station, the rider can see for themselves
    if (!isBefore(first, stationId)) return ConnectionStatus.Unknown
    val current = second.position?.currentLastStation ?: return ConnectionStatus.Unknown
    if (current == 0) return ConnectionStatus.Unknown
    if (current == stationId) {
        val next = second.position.nextStation ?: return ConnectionStatus.Unknown
        if (next != 0) return ConnectionStatus.Left
        // Standing there before its departure time is just the timetable
        return if (!now.isBefore(second.departureTime)) ConnectionStatus.StillAtStation else ConnectionStatus.Unknown
    }
    val currentIndex = runIndex(second, current)
    val stationIndex = runIndex(second, stationId)
    return if (currentIndex != -1 && stationIndex != -1 && currentIndex > stationIndex) ConnectionStatus.Left else ConnectionStatus.Unknown
}
