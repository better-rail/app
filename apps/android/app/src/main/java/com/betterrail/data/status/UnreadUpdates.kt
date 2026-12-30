package com.betterrail.data.status

// Which announced changes are new to the rider: those the list of them hasn't shown yet (iOS UnreadUpdates.swift).

/** As many ids as are remembered: far more than are ever announced at once */
const val SEEN_UPDATES_LIMIT = 200

fun hasUnreadUpdates(ids: List<String>, seen: List<String>): Boolean = ids.any { it !in seen }

/**
 * [seen] once the list has shown [showing], which go last: the oldest are forgotten first, never one that is on the
 * list. The ones no longer announced stay, so a change that is gone from one reading and back in the next isn't new
 * again.
 */
fun seenUpdates(seen: List<String>, showing: List<String>): List<String> =
    (seen.filter { it !in showing } + showing).takeLast(SEEN_UPDATES_LIMIT)
