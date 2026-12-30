package com.betterrail.data.status

/**
 * What Israel Railways tells of a station: the announced changes it is in, in our words, and the notices of its page that
 * none of them was read from (iOS StationUpdates.swift).
 */
data class StationUpdates(val updates: List<ServiceUpdate>, val notices: List<StationNotice>)

fun stationUpdates(stationId: String, updates: List<ServiceUpdate>?, notices: List<StationNotice> = emptyList()): StationUpdates {
    // By its notices too: the page has them for the stations Israel Railways itself put them on. Of several changes out of
    // one notice, those that name other stations are not for this one.
    val noticeIds = notices.mapTo(HashSet()) { it.id }
    val split = updates.orEmpty().filter { stationId in it.stationIds }.flatMapTo(HashSet()) { it.noticeIds }
    val here = updates.orEmpty().filter { update ->
        stationId in update.stationIds || update.noticeIds.any { it in noticeIds && (update.stationIds.isEmpty() || it !in split) }
    }
    val told = here.flatMapTo(HashSet()) { it.noticeIds }
    return StationUpdates(here, notices.filter { it.id !in told })
}
