package com.betterrail.data.prefs

import androidx.datastore.core.DataStore
import com.betterrail.data.migration.ImportMerge
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A ledger in memory, for tests */
class MemoryLedger : StoreLedger {
    private val edited = mutableSetOf<String>()
    private val damaged = mutableSetOf<String>()
    override fun isEdited(store: String) = store in edited
    override fun markEdited(store: String) {
        edited += store
        damaged -= store
    }
    override fun isDamaged(store: String) = store in damaged
    override fun markDamaged(store: String) {
        damaged += store
    }
}

private class MemoryStore<T>(initial: T) : DataStore<T> {
    private val lock = Mutex()
    override val data = MutableStateFlow(initial)
    override suspend fun updateData(transform: suspend (t: T) -> T): T = lock.withLock { transform(data.value).also { data.value = it } }
}

class TrackedStoreTest {
    private val rnFavorite = FavoriteRoute("rn", "3700", "4600")
    private val nativeFavorite = FavoriteRoute("native", "680", "3700")

    // The import failed to read on the first launch; the rider added a favorite; the next launch's retry reads the RN data
    @Test
    fun aRetriedImportKeepsWhatTheRiderAddedNatively() = runTest {
        val ledger = MemoryLedger()
        val store = TrackedStore(MemoryStore(Favorites()), "favorites", ledger)
        store.updateData { it.copy(routes = it.routes + nativeFavorite) }
        assertTrue(ledger.isEdited("favorites"))

        store.import(Favorites(listOf(rnFavorite)), ImportMerge::favorites)
        assertEquals(listOf(nativeFavorite, rnFavorite), store.data.first().routes)
    }

    @Test
    fun aRetriedImportDoesNotOverwriteANativeSettingsChange() = runTest {
        val ledger = MemoryLedger()
        val store = TrackedStore(MemoryStore(AppSettings()), "settings", ledger)
        store.updateData { it.copy(accentTheme = "haifa") }
        store.import(AppSettings(accentTheme = "telAviv"))
        assertEquals("haifa", store.data.first().accentTheme)
    }

    @Test
    fun anUntouchedStoreTakesTheImportAndAnUnchangedWriteIsNoEdit() = runTest {
        val ledger = MemoryLedger()
        val store = TrackedStore(MemoryStore(Favorites()), "favorites", ledger)
        store.updateData { it }
        assertFalse(ledger.isEdited("favorites"))
        store.import(Favorites(listOf(rnFavorite)), ImportMerge::favorites)
        assertEquals(listOf(rnFavorite), store.data.first().routes)
        // The import itself isn't the rider's edit
        assertFalse(ledger.isEdited("favorites"))
    }

    @Test
    fun theRidersPrivacyChoiceWinsOverTheImportedOne() {
        assertEquals(false, ImportMerge.user(UserData(disableTelemetry = false), UserData(disableTelemetry = true)).disableTelemetry)
        assertEquals(true, ImportMerge.user(UserData(), UserData(disableTelemetry = true)).disableTelemetry)
    }

    // Kept with the flags, not the settings: marking them there would count as the rider's edit and hold back the import
    @Test
    fun theSeenUpdatesStayThroughAnImport() {
        val flags = ImportMerge.flags(AppFlags(seenServiceUpdateIds = listOf("works")), AppFlags(appLanguage = "he"))
        assertEquals(listOf("works"), flags.seenServiceUpdateIds)
        assertEquals("he", flags.appLanguage)
    }
}

class SetAsideTest {
    // A user-owned store that won't decode: its bytes are kept, and its empty default is flagged as not the rider's
    @Test
    fun anUnreadableStoreIsKeptAndFlagged() {
        val dir = kotlin.io.path.createTempDirectory().toFile()
        val file = java.io.File(dir, "recurring_rides.json").apply { writeText("{\"rides\": [{\"id\": 1") }
        val ledger = MemoryLedger()
        setAside(file, "recurringRides", ledger, kotlinx.serialization.SerializationException("bad"))
        assertEquals("{\"rides\": [{\"id\": 1", java.io.File(dir, "recurring_rides.json.unreadable").readText())
        assertTrue(ledger.isDamaged("recurringRides"))
        // A second failure doesn't overwrite the first copy
        file.writeText("second")
        setAside(file, "recurringRides", ledger, kotlinx.serialization.SerializationException("bad"))
        assertEquals("{\"rides\": [{\"id\": 1", java.io.File(dir, "recurring_rides.json.unreadable").readText())
        dir.deleteRecursively()
    }
}
