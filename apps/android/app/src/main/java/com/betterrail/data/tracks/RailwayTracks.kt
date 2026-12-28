package com.betterrail.data.tracks

import android.content.Context
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import javax.inject.Singleton

/** The track network the maps draw along: half a megabyte of JSON, read once and only when a map has a line to draw. */
@Singleton
class RailwayTracks @Inject constructor(@ApplicationContext private val context: Context) {
    /** Slow the first time: read it off the main thread. */
    val network: RailwayNetwork? by lazy {
        runCatching { RailwayNetwork(context.assets.open("railway-network.json").use { it.readBytes().decodeToString() }) }.getOrNull()
    }
}
