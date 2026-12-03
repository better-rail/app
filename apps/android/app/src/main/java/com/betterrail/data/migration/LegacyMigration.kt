package com.betterrail.data.migration

import android.content.Context
import android.util.Log
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DeviceIdentity
import com.betterrail.data.prefs.MigrationState
import com.betterrail.data.prefs.storeJson
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.AppLocale
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Where the importer reads the RN app's data from. */
interface LegacySourceReader {
    fun asyncStorage(): SourceRead<Map<String, String?>>
    fun nativePreferences(): Map<String, String?>
    fun deviceIdentity(): SourceRead<String>
}

/** Where the importer writes; each store is written whole and recorded as done only once its write succeeded. */
interface MigrationTarget {
    suspend fun state(): MigrationState
    suspend fun write(store: String, snapshot: LegacySnapshot, identity: DeviceIdentity?, applyLanguage: (String) -> Unit)
    suspend fun markDone(store: String)
    suspend fun complete(version: Int, report: Map<String, String>)
}

/**
 * Imports the React Native app's data, store by store. A store is recorded as done only after its write succeeded,
 * and the import completes only when every store is done; a source that failed to read (not one that's simply absent)
 * leaves its stores pending for the next launch. Legacy data is only ever read.
 */
class LegacyMigrator(
    private val sources: LegacySourceReader,
    private val target: MigrationTarget,
    private val applyLanguage: (String) -> Unit,
    private val israelNow: () -> java.time.LocalDateTime = IsraelTime::now,
) {
    suspend fun run(): MigrationState {
        val state = target.state()
        if (state.version >= LegacyMigration.VERSION) return state
        val pending = LegacyMigration.STORES - state.completedStores
        val report = linkedMapOf<String, String>()

        val asyncStorage = sources.asyncStorage()
        report["asyncStorage"] = asyncStorage::class.simpleName.orEmpty()
        if (asyncStorage !is SourceRead.Failed) {
            val plain = (asyncStorage as? SourceRead.Read)?.value.orEmpty()
            val now = israelNow()
            val snapshot = LegacyParser.parse(
                rootJson = plain["root"],
                plainKeys = plain,
                nativePrefs = runCatching { sources.nativePreferences() }.getOrDefault(emptyMap()),
                israelNowMillis = IsraelTime.legacyMillis(now),
                israelNow = now,
            )
            for (store in pending - LegacyMigration.IDENTITY) {
                runCatching {
                    target.write(store, snapshot, null, applyLanguage)
                    target.markDone(store)
                }.onFailure { report["failed.$store"] = it::class.simpleName.orEmpty() }
            }
            report["favorites"] = (snapshot.favorites?.routes?.size ?: 0).toString()
            report["recentSearches"] = (snapshot.recentSearches?.entries?.size ?: 0).toString()
            report["routePlan"] = (snapshot.routePlan?.let { it.origin != null && it.destination != null } ?: false).toString()
            report["settings"] = (snapshot.settings != null).toString()
            report["language"] = ((snapshot.flags.appLanguage ?: snapshot.flags.nativeUserLocale) != null).toString()
            if (snapshot.failures.isNotEmpty()) report["unparsedStores"] = snapshot.failures.joinToString(",")
        }

        if (LegacyMigration.IDENTITY in pending) {
            when (val read = sources.deviceIdentity()) {
                is SourceRead.Failed -> report["identity"] = "failed"
                is SourceRead.Absent -> target.markDone(LegacyMigration.IDENTITY).also { report["identity"] = "absent" }
                is SourceRead.Read -> runCatching {
                    target.write(LegacyMigration.IDENTITY, LegacySnapshot(), parseIdentity(read.value), applyLanguage)
                    target.markDone(LegacyMigration.IDENTITY)
                    report["identity"] = "imported"
                }.onFailure { report["identity"] = "writeFailed" }
            }
        }

        val after = target.state()
        if (after.completedStores.containsAll(LegacyMigration.STORES)) target.complete(LegacyMigration.VERSION, report)
        return target.state().copy(report = report)
    }

    private fun parseIdentity(json: String): DeviceIdentity? {
        val obj = runCatching { storeJson.parseToJsonElement(json) }.getOrNull() as? JsonObject ?: return null
        val deviceId = (obj["deviceId"] as? JsonPrimitive)?.content ?: return null
        val secret = (obj["secret"] as? JsonPrimitive)?.content ?: return null
        return if (UUID.matches(deviceId) && SECRET.matches(secret)) DeviceIdentity(deviceId, secret) else null
    }

    private companion object {
        val UUID = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
        val SECRET = Regex("^[0-9a-f]{64}$")
    }
}

/** The app's entry point to the import: idempotent, versioned, and awaitable from any entry point without an Activity. */
object LegacyMigration {
    const val VERSION = 1
    const val IDENTITY = "deviceIdentity"
    val STORES = setOf(
        "routePlan", "recentSearches", "favorites", "settings", "ride", "user", "vouchers", "recurringRides", "appFlags", "language", IDENTITY,
    )
    private const val TAG = "LegacyMigration"
    private val mutex = Mutex()

    /** Runs the import if it hasn't completed; callers wait for a run in progress. Call off the main thread. */
    suspend fun ensureMigrated(context: Context) = mutex.withLock {
        val stores = AppStores.get(context)
        if (stores.migration.data.first().version >= VERSION) return@withLock
        val result = runCatching {
            LegacyMigrator(
                AndroidLegacySources(context),
                DataStoreMigrationTarget(stores),
                applyLanguage = { AppLocale.setFromApplication(context, it) },
            ).run()
        }
        result.onSuccess { Log.i(TAG, "Migration v$VERSION: ${it.report} (complete=${it.version >= VERSION})") }
            .onFailure { Log.e(TAG, "Migration failed; it retries on the next launch", it) }
    }
}

private class AndroidLegacySources(private val context: Context) : LegacySourceReader {
    override fun asyncStorage() = AsyncStorageReader.read(context)
    override fun nativePreferences() = LegacyPreferencesReader.read(context)
    override fun deviceIdentity() = SecureStoreReader.read(context, "device_identity")
}

private class DataStoreMigrationTarget(private val stores: AppStores) : MigrationTarget {
    override suspend fun state() = stores.migration.data.first()

    override suspend fun write(store: String, snapshot: LegacySnapshot, identity: DeviceIdentity?, applyLanguage: (String) -> Unit) {
        when (store) {
            "routePlan" -> snapshot.routePlan?.let { v -> stores.routePlan.updateData { v } }
            "recentSearches" -> snapshot.recentSearches?.let { v -> stores.recentSearches.updateData { v } }
            "favorites" -> snapshot.favorites?.let { v -> stores.favorites.updateData { v } }
            "settings" -> snapshot.settings?.let { v -> stores.settings.updateData { v } }
            "ride" -> snapshot.ride?.let { v -> stores.ride.updateData { v } }
            "user" -> snapshot.user?.let { v -> stores.user.updateData { v } }
            "vouchers" -> snapshot.vouchers?.let { v -> stores.vouchers.updateData { v } }
            "recurringRides" -> snapshot.recurringRides?.let { v -> stores.recurringRides.updateData { v } }
            "appFlags" -> stores.appFlags.updateData { snapshot.flags }
            "language" -> (snapshot.flags.appLanguage ?: snapshot.flags.nativeUserLocale?.takeIf { it in setOf("he", "en", "ar", "ru") })
                ?.let(applyLanguage)
            LegacyMigration.IDENTITY -> identity?.let { id -> stores.deviceIdentity.updateData { id } }
        }
    }

    override suspend fun markDone(store: String) {
        stores.migration.updateData { it.copy(completedStores = it.completedStores + store) }
    }

    override suspend fun complete(version: Int, report: Map<String, String>) {
        stores.migration.updateData { it.copy(version = version, migratedAt = System.currentTimeMillis(), report = report) }
    }
}
