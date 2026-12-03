package com.betterrail.ui.navigation

import androidx.navigation3.runtime.NavKey
import kotlinx.serialization.Serializable

@Serializable
data object PlannerKey : NavKey

enum class SelectionType { Origin, Destination, Via }

/** For `Via`, the picker lists only `stationIds` and badges the easy changes. */
@Serializable
data class SelectStationKey(
    val selection: SelectionType,
    val stationIds: List<String> = emptyList(),
    val currentStationId: String? = null,
    val trainStartId: String? = null,
    val samePlatformIds: List<String> = emptyList(),
    val acrossPlatformIds: List<String> = emptyList(),
    /** The route details entry a picked change station replaces */
    val replacing: RouteDetailsKey? = null,
) : NavKey

/** `time` is an ISO Israel wall-clock date-time. */
@Serializable
data class RouteListKey(
    val originId: String,
    val destinationId: String,
    val time: String,
    val dateType: String,
) : NavKey

/** Identifies a route by its first departure and train numbers; the data comes from [com.betterrail.data.routes.RouteRepository]. */
@Serializable
data class RouteDetailsKey(
    val originId: String,
    val destinationId: String,
    val departureTime: String,
    val trainNumbers: List<Int>,
    val viaStationId: String? = null,
) : NavKey

@Serializable
data object SettingsKey : NavKey

@Serializable
data object LanguageKey : NavKey

@Serializable
data object AppearanceKey : NavKey


/** The ride in progress, as a full-screen route details opened from the planner's Live chip. */
@Serializable
data class ActiveRideKey(val details: RouteDetailsKey) : NavKey

@Serializable
data object LiveSettingsKey : NavKey

@Serializable
data object AlarmSoundKey : NavKey
