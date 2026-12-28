package com.betterrail.data.catalogue

import android.content.Context
import android.util.Log
import com.betterrail.data.api.SERVER_BASE_URL
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.RailLinesRepository
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.OkHttpClient
import java.io.File
import javax.inject.Inject
import javax.inject.Singleton

/** Where the downloaded parts of the railway catalogue are kept, against the versions this build ships. */
@Singleton
class CatalogueStore @Inject constructor(@ApplicationContext private val context: Context) {
    private val shipped by lazy {
        runCatching { context.assets.open("catalogue-manifest.json").use { it.readBytes().decodeToString() } }.getOrNull()
            ?.let(CatalogueManifest::parse)
    }

    fun cache(part: CataloguePart) = CataloguePartCache(File(context.filesDir, "catalogue"), part, shipped?.version(part))
}

/** Asks the server for newer stations and lines than the ones in use, when the app opens and comes back to the front. */
@Singleton
class CatalogueRepository @Inject constructor(
    private val client: dagger.Lazy<OkHttpClient>,
    private val store: CatalogueStore,
    private val stations: StationsRepository,
    private val railLines: RailLinesRepository,
) {
    private val refreshing = Mutex()

    /**
     * Puts the parts the server changed in use: lookups from here on read them. Offline, or with nothing new, they stay
     * as they are. Returns the parts that changed.
     */
    suspend fun refresh(): Set<CataloguePart> = refreshing.withLock {
        try {
            val changed = CatalogueRefresher(client.get(), SERVER_BASE_URL, CataloguePart.entries.map(store::cache), ::reads).refresh()
            // The stations first: the lines name them
            if (CataloguePart.Stations in changed) stations.reload()
            if (CataloguePart.StatusMap in changed) railLines.reload()
            changed
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.i("BetterRail", "Catalogue not refreshed: ${e.message}")
            emptySet()
        }
    }

    private fun reads(part: CataloguePart, text: String): Boolean = when (part) {
        CataloguePart.Stations -> stations.reads(text)
        CataloguePart.StatusMap -> railLines.reads(text)
    }
}
