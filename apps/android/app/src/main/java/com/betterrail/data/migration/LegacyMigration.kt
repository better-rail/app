package com.betterrail.data.migration

import android.content.Context
import android.util.Log
import com.betterrail.data.prefs.AppFlags
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DeviceIdentity
import com.betterrail.data.prefs.Favorites
import com.betterrail.data.prefs.MigrationState
import com.betterrail.data.prefs.RecentSearches
import com.betterrail.data.prefs.StoreLedger
import com.betterrail.data.prefs.RecurringRidesData
import com.betterrail.data.prefs.UserData
import com.betterrail.data.prefs.VouchersData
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

/**
 * Where the importer writes; each store is recorded as done only once its write succeeded. A store the rider already
 * changed natively keeps their data (see [com.betterrail.data.prefs.TrackedStore.import]).
 */
interface MigrationTarget {
    suspend fun state(): MigrationState
    suspend fun write(store: String, snapshot: LegacySnapshot, identity: DeviceIdentity?, applyLanguage: (String) -> Unit)
    suspend fun markDone(store: String)
    suspend fun complete(version: Int, report: Map<String, String>)
    /** Counts this launch's try; returns the count so far */
    suspend fun countAttempt(): Int
}

/**
 * Imports the React Native app's data, store by store. A store is recorded as done only after its write succeeded,
 * and the import completes only when every store is done; a source that failed to read (not one that's simply absent),
 * or a store in it that couldn't be read, stays pending for the next launch. Legacy data is only ever read.
 */
class LegacyMigrator(
    private val sources: LegacySourceReader,
    private val target: MigrationTarget,
    private val applyLanguage: (String) -> Unit,
    private val israelNow: () -> java.time.LocalDateTime = IsraelTime::now,
    /** False for a retry later in the same process, so only launches count towards giving up */
    private val countAttempt: Boolean = true,
) {
    suspend fun run(): MigrationState {
        val state = target.state()
        if (state.version >= LegacyMigration.VERSION) return state
        val attempt = if (countAttempt) target.countAttempt() else state.attempts
        val pending = LegacyMigration.STORES - state.completedStores
        val report = linkedMapOf<String, String>()

        val asyncStorage = sources.asyncStorage()
        // Literal names: class names don't survive R8 in the persisted report
        report["asyncStorage"] = when (asyncStorage) {
            is SourceRead.Read -> "read"
            is SourceRead.Absent -> "absent"
            is SourceRead.Failed -> "failed"
        }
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
                if (store in snapshot.unreadable) {
                    report["unreadable.$store"] = "pending"
                    continue
                }
                runCatching {
                    target.write(store, snapshot, null, applyLanguage)
                    target.markDone(store)
                }.onFailure { report["failed.$store"] = if (it is java.io.IOException) "io" else "error" }
            }
            report["favorites"] = (snapshot.favorites?.routes?.size ?: 0).toString()
            report["recentSearches"] = (snapshot.recentSearches?.entries?.size ?: 0).toString()
            report["routePlan"] = (snapshot.routePlan?.let { it.origin != null && it.destination != null } ?: false).toString()
            report["settings"] = (snapshot.settings != null).toString()
            report["language"] = ((snapshot.flags.appLanguage ?: snapshot.flags.nativeUserLocale) != null).toString()
        }

        if (LegacyMigration.IDENTITY in pending) {
            when (val read = sources.deviceIdentity()) {
                is SourceRead.Failed -> report["identity"] = "failed"
                is SourceRead.Absent -> target.markDone(LegacyMigration.IDENTITY).also { report["identity"] = "absent" }
                is SourceRead.Read -> {
                    // A credential that decrypts to something invalid is present but unusable: pending, not absent
                    val identity = parseIdentity(read.value)
                    if (identity == null) report["identity"] = "invalid"
                    else runCatching {
                        target.write(LegacyMigration.IDENTITY, LegacySnapshot(), identity, applyLanguage)
                        target.markDone(LegacyMigration.IDENTITY)
                        report["identity"] = "imported"
                    }.onFailure { report["identity"] = "writeFailed" }
                }
            }
        }

        val after = target.state()
        // Nothing may wait forever: a store (or credential) still unreadable after this many launches is given up
        if (!after.completedStores.containsAll(LegacyMigration.STORES) && attempt >= LegacyMigration.MAX_ATTEMPTS) {
            for (store in LegacyMigration.STORES - after.completedStores) {
                target.markDone(store)
                report["abandoned.$store"] = "after $attempt launches"
            }
        }
        if (target.state().completedStores.containsAll(LegacyMigration.STORES)) target.complete(LegacyMigration.VERSION, report)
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

/**
 * How a retried import combines with a store the rider already changed natively: lists gain the RN entries they don't
 * have (the rider can't have removed them natively, they were never shown), single values keep the rider's.
 */
object ImportMerge {
    fun favorites(current: Favorites, imported: Favorites) = Favorites(current.routes + imported.routes.filter { r -> current.routes.none { it.id == r.id } })

    fun recentSearches(current: RecentSearches, imported: RecentSearches) =
        RecentSearches(current.entries + imported.entries.filter { e -> current.entries.none { it.id == e.id } })

    fun vouchers(current: VouchersData, imported: VouchersData) = VouchersData(
        vouchers = current.vouchers + imported.vouchers.filter { v -> current.vouchers.none { it.confirmationCode == v.confirmationCode } },
        phone = current.phone.ifEmpty { imported.phone },
        pendingOrders = current.pendingOrders,
    )

    /** Capped at the server's limit; the rider's own rides first */
    fun recurringRides(current: RecurringRidesData, imported: RecurringRidesData) =
        RecurringRidesData((current.rides + imported.rides.filter { r -> current.rides.none { it.id == r.id } }).take(com.betterrail.data.recurring.MAX_RECURRING_RIDES))

    /** The rider's own Privacy choice wins over the RN one */
    fun user(current: UserData, imported: UserData) = UserData(disableTelemetry = current.disableTelemetry ?: imported.disableTelemetry)

    fun flags(current: AppFlags, imported: AppFlags) = AppFlags(
        appLanguage = current.appLanguage ?: imported.appLanguage,
        telemetryDisabled = current.telemetryDisabled ?: imported.telemetryDisabled,
        lastInAppReview = current.lastInAppReview ?: imported.lastInAppReview,
        appInstallDate = current.appInstallDate ?: imported.appInstallDate,
        deviceLastSync = current.deviceLastSync ?: imported.deviceLastSync,
        posthogUserProperties = current.posthogUserProperties ?: imported.posthogUserProperties,
        posthogState = current.posthogState ?: imported.posthogState,
        nativeUserLocale = current.nativeUserLocale ?: imported.nativeUserLocale,
        // RN has none to bring
        seenServiceUpdateIds = current.seenServiceUpdateIds,
    )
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
    // A failed read is retried on resume too, but only launches count towards giving up
    @Volatile private var triedThisProcess = false

    /** Launches the import gets before what's still unreadable is given up */
    const val MAX_ATTEMPTS = 5

    /** Imported (or given up after [MAX_ATTEMPTS] launches). A native edit doesn't count: it only adds to what's local. */
    fun resolved(state: MigrationState, @Suppress("UNUSED_PARAMETER") ledger: StoreLedger, store: String) =
        state.version >= VERSION || store in state.completedStores

    /**
     * The one gate for writing the device's state to the server (a PUT that replaces its list, or a DELETE): only once
     * the RN rides and identity are imported, and while the native rides file isn't set aside as unreadable. Until
     * then rides added natively stay local and sync once it opens.
     */
    fun syncAuthoritative(state: MigrationState, ledger: StoreLedger) =
        resolved(state, ledger, "recurringRides") && resolved(state, ledger, IDENTITY) && !ledger.isDamaged("recurringRides")

    /** Runs the import if it hasn't completed; callers wait for a run in progress. Call off the main thread. */
    suspend fun ensureMigrated(context: Context) = mutex.withLock {
        val stores = AppStores.get(context)
        // An earlier import copied the RN ride into the flags; the live copy is the preferences', so this one goes
        runCatching { stores.appFlags.updateData { if (it.hasRideCopy) it.withoutRideCopy() else it } }
        if (stores.migration.data.first().version >= VERSION) return@withLock
        val result = runCatching {
            LegacyMigrator(
                AndroidLegacySources(context),
                DataStoreMigrationTarget(stores),
                applyLanguage = { AppLocale.setFromApplication(context, it) },
                countAttempt = !triedThisProcess,
            ).run()
        }
        triedThisProcess = true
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
            "routePlan" -> snapshot.routePlan?.let { stores.routePlan.import(it) }
            "recentSearches" -> snapshot.recentSearches?.let { stores.recentSearches.import(it, ImportMerge::recentSearches) }
            "favorites" -> snapshot.favorites?.let { stores.favorites.import(it, ImportMerge::favorites) }
            "settings" -> snapshot.settings?.let { stores.settings.import(it) }
            "ride" -> snapshot.ride?.let { stores.ride.import(it) }
            "user" -> snapshot.user?.let { stores.user.import(it, ImportMerge::user) }
            "vouchers" -> snapshot.vouchers?.let { stores.vouchers.import(it, ImportMerge::vouchers) }
            "recurringRides" -> snapshot.recurringRides?.let { stores.recurringRides.import(it, ImportMerge::recurringRides) }
            // Bookkeeping, not the rider's: what the app wrote since is kept, the import fills the rest
            "appFlags" -> stores.appFlags.updateData { ImportMerge.flags(it, snapshot.flags) }
            // A language the rider picked natively in the meantime stands
            "language" -> if (!stores.ledger.isEdited("language")) {
                (snapshot.flags.appLanguage ?: snapshot.flags.nativeUserLocale?.takeIf { it in setOf("he", "en", "ar", "ru") })?.let(applyLanguage)
            }
            LegacyMigration.IDENTITY -> identity?.let { id -> stores.deviceIdentity.updateData { id } }
        }
    }

    override suspend fun markDone(store: String) {
        stores.migration.updateData { it.copy(completedStores = it.completedStores + store) }
    }

    override suspend fun countAttempt(): Int = stores.migration.updateData { it.copy(attempts = it.attempts + 1) }.attempts

    override suspend fun complete(version: Int, report: Map<String, String>) {
        stores.migration.updateData { it.copy(version = version, migratedAt = System.currentTimeMillis(), report = report) }
    }
}
