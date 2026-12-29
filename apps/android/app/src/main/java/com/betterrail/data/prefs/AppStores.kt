package com.betterrail.data.prefs

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.datastore.core.CorruptionException
import androidx.datastore.core.DataStore
import androidx.datastore.core.DataStoreFactory
import androidx.datastore.core.Serializer
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.dataStoreFile
import com.betterrail.data.ride.RideHistoryData
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.builtins.nullable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

val storeJson = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = false
    coerceInputValues = true
}

private class JsonSerializer<T>(private val serializer: KSerializer<T>, override val defaultValue: T) : Serializer<T> {
    override suspend fun readFrom(input: InputStream): T = try {
        storeJson.decodeFromString(serializer, input.readBytes().decodeToString())
    } catch (e: SerializationException) {
        throw CorruptionException("Unreadable store", e)
    }

    override suspend fun writeTo(t: T, output: OutputStream) {
        output.write(storeJson.encodeToString(serializer, t).encodeToByteArray())
    }
}

/** Ciphertext the key provably can't open (as opposed to a keystore that's temporarily unavailable). */
internal fun isCorruptCiphertext(e: Throwable): Boolean =
    e is javax.crypto.AEADBadTagException || e is javax.crypto.BadPaddingException || e is javax.crypto.IllegalBlockSizeException ||
        e is IllegalArgumentException || e is android.security.keystore.KeyPermanentlyInvalidatedException

/** AES-GCM with a non-exportable AndroidKeyStore key; the file holds IV + ciphertext. */
private class EncryptedJsonSerializer<T>(
    private val serializer: KSerializer<T>,
    override val defaultValue: T,
    private val keyAlias: String,
) : Serializer<T> {
    private fun key(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getEntry(keyAlias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(keyAlias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    override suspend fun readFrom(input: InputStream): T {
        val bytes = input.readBytes()
        if (bytes.isEmpty()) return defaultValue
        val plain = try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
            cipher.doFinal(bytes, 12, bytes.size - 12)
        } catch (e: Exception) {
            // Only a payload the key provably can't open is corrupt; a keystore hiccup must not wipe the identity
            if (isCorruptCiphertext(e)) throw CorruptionException("Unreadable encrypted store", e)
            throw IOException("Keystore unavailable", e)
        }
        return try {
            storeJson.decodeFromString(serializer, plain.decodeToString())
        } catch (e: SerializationException) {
            throw CorruptionException("Unreadable encrypted store", e)
        }
    }

    override suspend fun writeTo(t: T, output: OutputStream) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        output.write(cipher.iv)
        output.write(cipher.doFinal(storeJson.encodeToString(serializer, t).encodeToByteArray()))
    }
}

/** Every persisted domain, one DataStore file each. Created once per process, usable before any Activity exists. */
class AppStores private constructor(private val context: Context) {
    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())

    val ledger: StoreLedger = PrefsStoreLedger(context)

    /**
     * [ledgerName] marks a store the rider owns: an unreadable file is set aside and recorded rather than silently
     * replaced. Caches and bookkeeping (no name) are just replaced with their defaults.
     */
    private fun <T> store(file: String, serializer: Serializer<T>, ledgerName: String? = null): DataStore<T> = DataStoreFactory.create(
        serializer = serializer,
        corruptionHandler = ReplaceFileCorruptionHandler { error ->
            if (ledgerName != null) setAside(context.dataStoreFile("$file.json"), ledgerName, ledger, error)
            serializer.defaultValue
        },
        scope = scope,
        produceFile = { context.dataStoreFile("$file.json") },
    )

    private fun <T> json(file: String, default: T, serializer: KSerializer<T>) = store(file, JsonSerializer(serializer, default))

    /** A store the rider owns, under its legacy-import name */
    private fun <T> owned(file: String, name: String, default: T, serializer: KSerializer<T>) =
        TrackedStore(store(file, JsonSerializer(serializer, default), ledgerName = name), name, ledger)

    val settings = owned("settings", "settings", AppSettings(), AppSettings.serializer())
    val routePlan = owned("route_plan", "routePlan", RoutePlan(), RoutePlan.serializer())
    val recentSearches = owned("recent_searches", "recentSearches", RecentSearches(), RecentSearches.serializer())
    val favorites = owned("favorites", "favorites", Favorites(), Favorites.serializer())
    val ride = owned("ride", "ride", RideData(), RideData.serializer())
    val rideHistory = owned("ride_history", "rideHistory", RideHistoryData(), RideHistoryData.serializer())
    val user = owned("user", "user", UserData(), UserData.serializer())
    val vouchers = owned("vouchers", "vouchers", VouchersData(), VouchersData.serializer())
    val recurringRides = owned("recurring_rides", "recurringRides", RecurringRidesData(), RecurringRidesData.serializer())
    val busFavorites = owned("bus_favorites", "busFavorites", BusFavoritesData(), BusFavoritesData.serializer())
    val appFlags = json("app_flags", AppFlags(), AppFlags.serializer())
    val migration = json("migration", MigrationState(), MigrationState.serializer())
    val widgetSchedules = json("widget_schedules", com.betterrail.widget.WidgetSchedules(), com.betterrail.widget.WidgetSchedules.serializer())
    val deviceIdentity: DataStore<DeviceIdentity?> = store(
        "device_identity",
        EncryptedJsonSerializer(DeviceIdentity.serializer().nullable, null, "better_rail_device_identity"),
        ledgerName = "deviceIdentity",
    )

    companion object {
        @Volatile private var instance: AppStores? = null

        fun get(context: Context): AppStores = instance ?: synchronized(this) {
            instance ?: AppStores(context.applicationContext).also { instance = it }
        }
    }
}

