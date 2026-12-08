package com.betterrail.data.links

import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.betterrail.MainActivity
import com.betterrail.R
import com.betterrail.data.prefs.FavoriteRoute
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.stations.StationsRepository

/**
 * The favorite routes as launcher shortcuts (RN syncFavoritesToHomeShortcuts). Their ids match the RN app's, so a
 * republish after the upgrade replaces its shortcuts in place; shortcuts the rider pinned keep the RN intent, which
 * [AppLinks.shortcut] still reads.
 */
object HomeShortcuts {
    /** Launchers allow four or five; some devices report less and throw past it */
    private const val MAX_SHORTCUTS = 4
    private const val PREFS = "home_shortcuts"
    private const val KEY_PUBLISHED = "published"

    data class Shortcut(val id: String, val title: String, val subtitle: String?, val originId: String, val destinationId: String)

    /** The shortcuts for these favorites: the first four whose stations still exist, titled by label or "From X". */
    fun shortcuts(
        favorites: List<FavoriteRoute>,
        stationName: (String) -> String?,
        from: (String) -> String,
        to: (String) -> String,
        max: Int = MAX_SHORTCUTS,
    ): List<Shortcut> = favorites
        .filter { it.originId != it.destinationId && stationName(it.originId) != null && stationName(it.destinationId) != null }
        .distinctBy { it.id }
        .take(minOf(max, MAX_SHORTCUTS).coerceAtLeast(0))
        .map { route ->
            val label = route.label?.takeIf { it.isNotBlank() }
            Shortcut(
                id = "favorite-${route.id}",
                title = label ?: from(stationName(route.originId)!!),
                subtitle = if (label == null) to(stationName(route.destinationId)!!) else null,
                originId = route.originId,
                destinationId = route.destinationId,
            )
        }

    /** Pinned favorite shortcuts whose favorite is gone (any of them, not just the four published). */
    fun orphanedPins(pinnedIds: List<String>, favorites: List<FavoriteRoute>): List<String> {
        val live = favorites.map { "favorite-${it.id}" }.toSet()
        return pinnedIds.filter { it.startsWith("favorite-") && it !in live }
    }

    /** Publishes the shortcuts when they differ from the last published set (the call is rate-limited in the background). */
    fun publish(context: Context, favorites: List<FavoriteRoute>, stations: StationsRepository) {
        disablePins(context, favorites)
        val language = AppLanguages.current(context)
        val res = AppLanguages.localized(context).resources
        val list = shortcuts(
            favorites,
            stationName = { stations[it]?.name(language) },
            from = { res.getString(R.string.favorites_fromStation, it) },
            to = { res.getString(R.string.favorites_toStation, it) },
            // Some devices allow fewer, and reject the whole list past it
            max = runCatching { ShortcutManagerCompat.getMaxShortcutCountPerActivity(context) }.getOrDefault(MAX_SHORTCUTS),
        )
        val signature = list.joinToString("|") { "${it.id},${it.title},${it.subtitle},${it.originId},${it.destinationId}" }
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getString(KEY_PUBLISHED, null) == signature) return
        val infos = list.map { shortcut ->
            val intent = Intent(context, MainActivity::class.java)
                .setAction(AppLinks.SHORTCUT_ACTION)
                .putExtra(AppLinks.EXTRA_ORIGIN_ID, shortcut.originId)
                .putExtra(AppLinks.EXTRA_DESTINATION_ID, shortcut.destinationId)
            ShortcutInfoCompat.Builder(context, shortcut.id)
                .setShortLabel(shortcut.title)
                // Android has no subtitle; launchers fall back to the short label when this doesn't fit
                .setLongLabel(shortcut.subtitle?.let { "${shortcut.title} · $it" } ?: shortcut.title)
                .setIcon(IconCompat.createWithResource(context, R.drawable.ic_shortcut_star))
                .setIntent(intent)
                .build()
        }
        val published = runCatching { ShortcutManagerCompat.setDynamicShortcuts(context, infos) }
            .onFailure { Log.w("HomeShortcuts", "Could not publish shortcuts", it) }
            .getOrDefault(false)
        if (published) prefs.edit().putString(KEY_PUBLISHED, signature).apply()
    }

    /** A shortcut the rider pinned stays on the home screen; once its favorite is deleted it's disabled, not reopened. */
    private fun disablePins(context: Context, favorites: List<FavoriteRoute>) {
        runCatching {
            val pinned = ShortcutManagerCompat.getShortcuts(context, ShortcutManagerCompat.FLAG_MATCH_PINNED).filter { it.isEnabled }.map { it.id }
            val orphaned = orphanedPins(pinned, favorites)
            if (orphaned.isNotEmpty()) ShortcutManagerCompat.disableShortcuts(context, orphaned, null)
        }.onFailure { Log.w("HomeShortcuts", "Could not disable pinned shortcuts", it) }
    }

    /** "Delete all data": the favorites' shortcuts go with them, pinned ones disabled. */
    fun clear(context: Context) {
        disablePins(context, emptyList())
        runCatching { ShortcutManagerCompat.removeAllDynamicShortcuts(context) }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
    }
}
