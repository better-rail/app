package com.betterrail.data.device

import com.betterrail.data.prefs.DeviceIdentity
import com.betterrail.data.prefs.RecurringRide
import kotlinx.coroutines.test.runTest
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// device-sync.test.ts, device-api.test.ts and identity.test.ts
class DeviceSyncTest {
    private class MemoryIdentities(var identity: DeviceIdentity? = null) : IdentityStore {
        override suspend fun peek() = identity
        override suspend fun getOrCreate() = identity ?: EncryptedIdentityStore.newIdentity().also { identity = it }
        override suspend fun clear() {
            identity = null
        }
    }

    private class MemoryLastSync : LastSyncStore {
        var hash: String? = null
        override suspend fun get() = hash
        override suspend fun set(hash: String?) {
            this.hash = hash
        }
    }

    private val sent = mutableListOf<Pair<Request, String?>>()
    private var status = 200
    private val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        sent += request to request.body?.let { body -> Buffer().also(body::writeTo).readUtf8() }
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(status).message("").body("{}".toResponseBody()).build()
    }.build()

    private val ride = RecurringRide("0b8d6c3e-1f2a-4b5c-9d8e-7f6a5b4c3d2e", 3700, 3500, null, "07:45", listOf(0, 1, 2, 3, 4), null, 10, "notify", true, emptyList())
    private val identity = DeviceIdentity("6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b", "a".repeat(64))

    private fun sync(
        identities: IdentityStore,
        rides: () -> List<RecurringRide>,
        lastSync: LastSyncStore = MemoryLastSync(),
        scope: kotlinx.coroutines.CoroutineScope,
        token: String? = "fcm-token",
        migrated: Boolean = true,
        deletion: PendingDeletion = PendingDeletion.None,
        legacyIdentityPending: () -> Boolean = { false },
    ) = DeviceSync(
        DeviceApi(client, "https://server.test/api/v1/", identities), identities, lastSync, { rides() }, { token }, { true }, { migrated }, { "he" }, "4.0.0", scope, deletion,
        legacyIdentityPending = { legacyIdentityPending() },
    )

    private class Pending(var pending: Boolean = true) : PendingDeletion {
        override fun isPending() = pending
        override fun done() {
            pending = false
        }
    }

    // "Delete all data" owes the server the old device; a ride added meanwhile waits for it, under a new identity
    @Test
    fun aDeletionOwedAfterAResetGoesFirstAndANewRideRegistersSeparately() = runTest {
        val identities = MemoryIdentities(identity)
        val pending = Pending()
        status = 500
        val failed = runCatching { sync(identities, { listOf(ride) }, scope = this, deletion = pending).syncNow() }.exceptionOrNull()
        assertTrue(failed is DeviceApiError)
        assertEquals(listOf("DELETE"), sent.map { it.first.method })
        assertEquals(identity, identities.identity)
        assertTrue(pending.pending)

        status = 200
        sync(identities, { listOf(ride) }, scope = this, deletion = pending).syncNow()
        // The deletion pass registers nothing: the rides it was erasing mustn't come back under a new identity
        assertEquals(listOf("DELETE", "DELETE"), sent.map { it.first.method })
        assertEquals(identity.deviceId, sent[1].first.header("X-Device-Id"))
        assertFalse(pending.pending)
        // The next sync registers what the rider has now, under a new identity
        sync(identities, { listOf(ride) }, scope = this, deletion = pending).syncNow()
        assertEquals("PUT", sent[2].first.method)
        assertFalse(identity.deviceId == sent[2].first.header("X-Device-Id"))
    }

    // Nothing syncs while "delete all data" is clearing the rides a sync would send
    @Test
    fun nothingSyncsDuringAReset() = runTest {
        val identities = MemoryIdentities(identity)
        DeviceSync(
            DeviceApi(client, "https://server.test/api/v1/", identities), identities, MemoryLastSync(), { listOf(ride) }, { "fcm-token" }, { true }, { true },
            { "he" }, "4.0.0", this, resetInProgress = { true },
        ).syncNow()
        assertTrue(sent.isEmpty())
    }

    @Test
    fun aDeviceWithoutRecurringRidesNeverTalksToTheServerNorGetsAnIdentity() = runTest {
        val identities = MemoryIdentities()
        sync(identities, { emptyList() }, scope = this).syncNow()
        assertTrue(sent.isEmpty())
        assertNull(identities.identity)
    }

    @Test
    fun ridesSyncOnceAndAnUnchangedStateIsntSentAgain() = runTest {
        var rides = listOf(ride)
        val sync = sync(MemoryIdentities(), { rides }, scope = this)
        sync.syncNow()
        sync.syncNow()
        assertEquals(1, sent.size)
        assertTrue(sent[0].second!!.contains("\"tokens\":{\"fcm\":\"fcm-token\"}"))
        assertTrue(sent[0].second!!.contains("\"recurringRides\":[{\"id\":\"${ride.id}\""))

        rides = listOf(ride.copy(leadMinutes = 15))
        sync.syncNow()
        assertEquals(2, sent.size)
    }

    @Test
    fun removingTheLastRideDeletesTheDeviceAndForgetsItsIdentity() = runTest {
        val identities = MemoryIdentities(identity)
        sync(identities, { emptyList() }, scope = this).syncNow()
        assertEquals("DELETE", sent.single().first.method)
        assertNull(identities.identity)
    }

    @Test
    fun theIdentityTravelsInHeadersOnly() = runTest {
        DeviceApi(client, "https://server.test/api/v1/", MemoryIdentities(identity))
            .sync(DeviceSyncState(locale = "he", appVersion = "4.0.0", tokens = DeviceTokens("t"), recurringRides = listOf(ride)))
        val request = sent.single().first
        assertEquals("PUT", request.method)
        assertEquals("https://server.test/api/v1/device", request.url.toString())
        assertEquals(identity.deviceId, request.header("X-Device-Id"))
        assertEquals("Bearer ${identity.secret}", request.header("Authorization"))
        assertFalse(sent.single().second!!.contains(identity.secret))
    }

    @Test
    fun aFailedSyncThrowsWithoutTheCredentials() = runTest {
        status = 404
        val error = runCatching {
            DeviceApi(client, "https://server.test/api/v1/", MemoryIdentities(identity))
                .sync(DeviceSyncState(locale = "he", appVersion = "4.0.0", tokens = DeviceTokens("t"), recurringRides = listOf(ride)))
        }.exceptionOrNull() as DeviceApiError
        assertEquals(404, error.status)
        assertFalse(error.message!!.contains(identity.deviceId))
        assertFalse(error.message!!.contains(identity.secret))
    }

    @Test
    fun newIdentitiesAreAV4UuidAndA256BitSecret() {
        val identity = EncryptedIdentityStore.newIdentity()
        assertTrue(identity.deviceId.matches(Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")))
        assertTrue(identity.secret.matches(Regex("^[0-9a-f]{64}$")))
    }

    @Test
    fun theHashIsOverTheJsonInTheRnAppsKeyOrder() {
        val json = deviceJson.encodeToString(DeviceSyncState.serializer(), DeviceSyncState(locale = "he", appVersion = "4.0.0", tokens = DeviceTokens("t"), recurringRides = listOf(ride)))
        assertTrue(json.startsWith("{\"platform\":\"android\",\"locale\":\"he\",\"appVersion\":\"4.0.0\",\"tokens\":{\"fcm\":\"t\"},\"supportsPushToStart\":false,\"recurringRides\":[{\"id\""))
        // Absent optional fields are left out, as JSON.stringify leaves out undefined ones
        assertFalse(json.contains("viaStationId"))
        assertFalse(json.contains("\"date\""))
    }

    // A failed read must not look like "no rides", which would delete the device on the server
    @Test
    fun aFailedReadNeitherDeletesTheDeviceNorForgetsItsIdentity() = runTest {
        val identities = MemoryIdentities(identity)
        val error = runCatching { sync(identities, { throw java.io.IOException("disk") }, scope = this).syncNow() }.exceptionOrNull()
        assertTrue(error is java.io.IOException)
        assertTrue(sent.isEmpty())
        assertEquals(identity, identities.identity)
    }

    // Until both the RN rides and the RN identity are imported, an empty list or a missing identity proves nothing
    @Test
    fun nothingSyncsBeforeTheLegacyImportCompletes() = runTest {
        val identities = MemoryIdentities(identity)
        sync(identities, { emptyList() }, scope = this, migrated = false).syncNow()
        assertTrue(sent.isEmpty())
        assertEquals(identity, identities.identity)
    }

    // A token that can't be read yet is retried, rather than taken as nothing to sync
    @Test
    fun aMissingTokenIsRetried() = runTest {
        val error = runCatching { sync(MemoryIdentities(), { listOf(ride) }, scope = this, token = null).syncNow() }.exceptionOrNull()
        assertTrue(error is java.io.IOException)
        assertTrue(sent.isEmpty())
    }

    // Delete all data while the keystore couldn't open the RN identity: its registration must still be deleted later
    @Test
    fun aDeletionOwedWhileTheRnIdentityIsPendingWaitsForIt() = runTest {
        val identities = MemoryIdentities(identity = null)
        val owed = Pending()
        var legacyPending = true
        val sync = sync(identities, { emptyList() }, scope = this, migrated = false, deletion = owed, legacyIdentityPending = { legacyPending })
        sync.syncNow()
        assertTrue(owed.pending)
        assertTrue(sent.isEmpty())

        // The next launch imports it
        identities.identity = identity
        legacyPending = false
        sync.syncNow()
        assertFalse(owed.pending)
        assertEquals("DELETE", sent.single().first.method)
        assertNull(identities.identity)
    }
}
