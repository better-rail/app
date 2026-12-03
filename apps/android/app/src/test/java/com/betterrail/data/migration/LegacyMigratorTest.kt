package com.betterrail.data.migration

import com.betterrail.data.prefs.DeviceIdentity
import com.betterrail.data.prefs.MigrationState
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.time.LocalDateTime

class LegacyMigratorTest {
    private val root = """{"favoriteRoutes": {"routes": [{"id": "x", "originId": "3700", "destinationId": "4600"}]}, "settings": {"showHourIndex": true}}"""

    private class FakeSources(
        var asyncStorage: SourceRead<Map<String, String?>>,
        var identity: SourceRead<String> = SourceRead.Absent,
    ) : LegacySourceReader {
        override fun asyncStorage() = asyncStorage
        override fun nativePreferences() = emptyMap<String, String?>()
        override fun deviceIdentity() = identity
    }

    private class FakeTarget(val failingStores: MutableSet<String> = mutableSetOf()) : MigrationTarget {
        var state = MigrationState()
        val written = mutableMapOf<String, Int>()
        override suspend fun state() = state
        override suspend fun write(store: String, snapshot: LegacySnapshot, identity: DeviceIdentity?, applyLanguage: (String) -> Unit) {
            if (store in failingStores) throw IOException("disk full")
            written[store] = (written[store] ?: 0) + 1
        }
        override suspend fun markDone(store: String) { state = state.copy(completedStores = state.completedStores + store) }
        override suspend fun complete(version: Int, report: Map<String, String>) { state = state.copy(version = version) }
    }

    private fun migrator(sources: LegacySourceReader, target: MigrationTarget) =
        LegacyMigrator(sources, target, applyLanguage = {}, israelNow = { LocalDateTime.of(2026, 12, 3, 12, 0) })

    @Test
    fun aFailedReadIsNeverRecordedAsMigratedAndIsRetried() = runTest {
        val sources = FakeSources(SourceRead.Failed(IOException("copy failed")))
        val target = FakeTarget()
        migrator(sources, target).run()
        assertEquals(0, target.state.version)
        assertEquals(setOf(LegacyMigration.IDENTITY), target.state.completedStores)

        sources.asyncStorage = SourceRead.Read(mapOf("root" to root))
        migrator(sources, target).run()
        assertEquals(LegacyMigration.VERSION, target.state.version)
        assertEquals(1, target.written["favorites"])
    }

    @Test
    fun oneFailedWriteOnlyRetriesThatStore() = runTest {
        val sources = FakeSources(SourceRead.Read(mapOf("root" to root)))
        val target = FakeTarget(failingStores = mutableSetOf("settings"))
        migrator(sources, target).run()
        assertEquals(0, target.state.version)
        assertFalse("settings" in target.state.completedStores)

        target.failingStores.clear()
        migrator(sources, target).run()
        assertEquals(LegacyMigration.VERSION, target.state.version)
        // Stores already imported aren't written again, so later edits survive a retry
        assertEquals(1, target.written["favorites"])
        assertEquals(1, target.written["settings"])
    }

    @Test
    fun absentSourcesCompleteWithNothingToImport() = runTest {
        val target = FakeTarget()
        migrator(FakeSources(SourceRead.Absent), target).run()
        assertEquals(LegacyMigration.VERSION, target.state.version)
        assertTrue(target.state.completedStores.containsAll(LegacyMigration.STORES))
    }

    @Test
    fun aKeystoreFailureLeavesTheIdentityPending() = runTest {
        val sources = FakeSources(SourceRead.Absent, identity = SourceRead.Failed(IOException("keystore busy")))
        val target = FakeTarget()
        migrator(sources, target).run()
        assertFalse(LegacyMigration.IDENTITY in target.state.completedStores)
        assertEquals(0, target.state.version)
    }

    @Test
    fun onlyProvablyBadCiphertextCountsAsCorrupt() {
        assertTrue(com.betterrail.data.prefs.isCorruptCiphertext(javax.crypto.AEADBadTagException()))
        assertFalse(com.betterrail.data.prefs.isCorruptCiphertext(java.security.KeyStoreException("busy")))
        assertFalse(com.betterrail.data.prefs.isCorruptCiphertext(java.security.ProviderException("busy")))
    }
}
