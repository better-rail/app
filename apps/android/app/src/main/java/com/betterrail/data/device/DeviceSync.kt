package com.betterrail.data.device

import android.util.Log
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.DeviceIdentity
import com.betterrail.data.prefs.RecurringRide
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID

@Serializable
data class DeviceTokens(val fcm: String)

/** The device's whole state; every sync replaces what the server held (the server's `DeviceStateSchema`). */
@Serializable
data class DeviceSyncState(
    val platform: String = "android",
    val locale: String,
    val appVersion: String,
    val tokens: DeviceTokens,
    val supportsPushToStart: Boolean = false,
    val recurringRides: List<RecurringRide>,
)

/** Keys in the order the RN app's JSON.stringify wrote them, so the "last sync" hash compares across the upgrade. */
val deviceJson = Json {
    encodeDefaults = true
    explicitNulls = false
}

fun sha256Hex(text: String): String = MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

/** Every failure, carrying the HTTP status at most: never the request, whose headers hold the credentials. */
class DeviceApiError(message: String, val status: Int? = null) : Exception(message)

/** The anonymous identity (RN identity.ts), kept encrypted with this app's keystore key. */
interface IdentityStore {
    suspend fun peek(): DeviceIdentity?
    suspend fun getOrCreate(): DeviceIdentity
    suspend fun clear()
}

class EncryptedIdentityStore(private val stores: AppStores) : IdentityStore {
    private val lock = Mutex()

    // A keystore that can't be read right now throws, so the caller retries rather than taking the identity as missing
    override suspend fun peek(): DeviceIdentity? = stores.deviceIdentity.data.first()

    // One creation, and only over a successfully read empty value, so a stored identity is never replaced
    override suspend fun getOrCreate(): DeviceIdentity = lock.withLock {
        stores.deviceIdentity.updateData { stored -> stored ?: newIdentity() }!!
    }

    override suspend fun clear() {
        lock.withLock { stores.deviceIdentity.updateData { null } }
    }

    companion object {
        fun newIdentity(): DeviceIdentity {
            val bytes = ByteArray(32).also(SecureRandom()::nextBytes)
            return DeviceIdentity(UUID.randomUUID().toString().lowercase(), bytes.joinToString("") { "%02x".format(it) })
        }
    }
}

/** `/device` on the server: the id and secret travel only in headers, never in the URL (RN device-api.ts). */
class DeviceApi(private val client: OkHttpClient, private val baseUrl: String, private val identities: IdentityStore) {
    /** Replaces the server's copy of the device's state; the first sync registers the device. */
    suspend fun sync(state: DeviceSyncState) {
        val identity = identities.getOrCreate()
        val body = deviceJson.encodeToString(DeviceSyncState.serializer(), state).toRequestBody(JSON)
        val status = send(request("device", identity).put(body).build(), "sync")
        if (status !in 200..299) throw DeviceApiError("Couldn't sync the device: HTTP $status", status)
    }

    /** Wipes the device on the server, then forgets the identity. A 404 means there was nothing to wipe. */
    suspend fun delete() {
        val identity = identities.peek() ?: return
        val status = send(request("device", identity).delete().build(), "delete")
        if (status !in 200..299 && status != 404) throw DeviceApiError("Couldn't delete the device: HTTP $status", status)
        identities.clear()
    }

    private fun request(path: String, identity: DeviceIdentity) = Request.Builder()
        .url(baseUrl.trimEnd('/') + "/" + path)
        .header("X-Device-Id", identity.deviceId)
        .header("Authorization", "Bearer ${identity.secret}")

    private suspend fun send(request: Request, action: String): Int = withContext(Dispatchers.IO) {
        try {
            client.newCall(request).execute().use { it.code }
        } catch (e: IOException) {
            throw DeviceApiError("Couldn't $action the device: network error")
        }
    }

    private companion object {
        val JSON = "application/json".toMediaType()
    }
}

/** A device deletion owed to the server after "delete all data", kept until it went through (or found nothing). */
interface PendingDeletion {
    fun isPending(): Boolean
    fun done()

    object None : PendingDeletion {
        override fun isPending() = false
        override fun done() = Unit
    }
}

/** Where the hash of the state the server last accepted is kept (the RN `device_last_sync` key). */
interface LastSyncStore {
    suspend fun get(): String?
    suspend fun set(hash: String?)
}

class FlagsLastSyncStore(private val stores: AppStores) : LastSyncStore {
    override suspend fun get() = runCatching { (stores.appFlags.data.first().deviceLastSync as? JsonPrimitive)?.contentOrNull }.getOrNull()

    override suspend fun set(hash: String?) {
        stores.appFlags.updateData { it.copy(deviceLastSync = hash?.let(::JsonPrimitive)) }
    }
}

/**
 * Keeps the server's copy of this device (its recurring rides and push token) up to date (RN device-sync.ts). Only a
 * device with recurring rides talks to `/device`; an unchanged state sends nothing, so syncing often is cheap.
 */
class DeviceSync(
    private val api: DeviceApi,
    private val identities: IdentityStore,
    private val lastSync: LastSyncStore,
    /** The saved rides, from a read that throws rather than reading as empty */
    private val rides: suspend () -> List<RecurringRide>,
    private val token: suspend () -> String?,
    private val pushAvailable: () -> Boolean,
    /** The saved rides and identity are the rider's (imported or changed natively, not set aside); until then nothing syncs */
    private val migrated: suspend () -> Boolean,
    private val locale: () -> String,
    private val appVersion: String,
    private val scope: CoroutineScope,
    /** "Delete all data" asked the server to forget this device; set until it has */
    private val deletion: PendingDeletion = PendingDeletion.None,
    /** The RN identity's import hasn't succeeded yet (keystore unavailable): it may hold the registration to delete */
    private val legacyIdentityPending: suspend () -> Boolean = { false },
    private val resetInProgress: () -> Boolean = { false },
) {
    private val queue = Mutex()
    private var retryAttempt = 0
    private var retry: Job? = null

    suspend fun syncNow() {
        // "Delete all data" is clearing the rides this would send; it syncs (deletes) once it's done
        if (resetInProgress()) return
        if (deletion.isPending()) {
            // Owed until the RN identity is imported (or given up), so its registration goes too
            if (legacyIdentityPending()) {
                Log.i(TAG, "The device deletion waits for the RN identity's import")
                return
            }
            if (identities.peek() != null) api.delete()
            lastSync.set(null)
            deletion.done()
            // Nothing registers in the same pass: the next change or foreground syncs from scratch
            return
        }
        if (!migrated()) {
            Log.i(TAG, "The saved rides aren't authoritative yet (import pending or file set aside), so the device isn't synced")
            return
        }
        val current = rides()
        if (current.isEmpty()) {
            // Nothing to remind about: forget the device on the server too, if it was ever there
            if (identities.peek() != null) api.delete()
            lastSync.set(null)
            return
        }
        if (!pushAvailable()) {
            Log.i(TAG, "Push isn't configured, so the device isn't synced")
            return
        }
        // Retried: the rides wait for a token, and the reminder for the sync
        val fcm = token() ?: throw IOException("No push token yet")
        val state = DeviceSyncState(locale = locale(), appVersion = appVersion, tokens = DeviceTokens(fcm), recurringRides = current)
        val hash = sha256Hex(deviceJson.encodeToString(DeviceSyncState.serializer(), state))
        if (hash == lastSync.get() && identities.peek() != null) return
        api.sync(state)
        lastSync.set(hash)
    }

    /** Syncs one call at a time; a failed sync is retried after a few delays, then on the next change or foreground. */
    fun sync(resetRetries: Boolean = false): Job {
        retry?.cancel()
        return scope.launch {
            queue.withLock {
                if (resetRetries) retryAttempt = 0
                try {
                    syncNow()
                    retryAttempt = 0
                } catch (e: Exception) {
                    if (e is CancellationException) throw e
                    Log.w(TAG, "Device sync failed: ${e.message}")
                    val wait = RETRY_DELAYS_MS.getOrNull(retryAttempt++) ?: return@withLock
                    retry = scope.launch {
                        delay(wait)
                        sync()
                    }
                }
            }
        }
    }

    private companion object {
        const val TAG = "DeviceSync"
        val RETRY_DELAYS_MS = listOf(30_000L, 2 * 60_000L, 10 * 60_000L)
    }
}
