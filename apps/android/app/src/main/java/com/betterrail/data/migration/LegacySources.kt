package com.betterrail.data.migration

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.util.Base64
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull

/** A legacy source is either missing (nothing to import), read, or failed to read (try again next launch). */
sealed interface SourceRead<out T> {
    data object Absent : SourceRead<Nothing>
    data class Read<T>(val value: T) : SourceRead<T>
    data class Failed(val error: Throwable) : SourceRead<Nothing>
}

/** Reads AsyncStorage's `RKStorage` SQLite database from a throwaway copy, so the original is never touched. */
object AsyncStorageReader {
    private const val DATABASE = "RKStorage"

    fun read(context: Context): SourceRead<Map<String, String?>> {
        val source = context.getDatabasePath(DATABASE)
        if (!source.exists()) return SourceRead.Absent
        return try {
            SourceRead.Read(readCopy(context, source))
        } catch (e: android.database.sqlite.SQLiteException) {
            // AsyncStorage creates the table on first write; without it there's nothing to import
            if (e.message?.contains("no such table") == true) SourceRead.Absent else SourceRead.Failed(e)
        } catch (e: Exception) {
            SourceRead.Failed(e)
        }
    }

    private fun readCopy(context: Context, source: File): Map<String, String?> {
        val workDir = File(context.cacheDir, "legacy-migration").apply { deleteRecursively(); mkdirs() }
        try {
            // Copy the journal/WAL too, so a pending transaction is replayed on the copy
            for (suffix in listOf("", "-journal", "-wal", "-shm")) {
                val file = File(source.path + suffix)
                if (file.exists()) file.copyTo(File(workDir, DATABASE + suffix), overwrite = true)
            }
            SQLiteDatabase.openDatabase(File(workDir, DATABASE).path, null, SQLiteDatabase.OPEN_READWRITE).use { db ->
                db.rawQuery("SELECT key, value FROM catalystLocalStorage", null).use { cursor ->
                    val values = LinkedHashMap<String, String?>()
                    while (cursor.moveToNext()) values[cursor.getString(0)] = cursor.getString(1)
                    return values
                }
            }
        } finally {
            workDir.deleteRecursively()
        }
    }
}

/** The RN native modules' default SharedPreferences (`<package>_preferences`), read and left in place. */
object LegacyPreferencesReader {
    private val keys = listOf("rideRoute", "rideId", "apiBaseUrl", "nativelyStoppedRideId", "userLocale")

    fun read(context: Context): Map<String, String?> {
        val prefs = context.getSharedPreferences("${context.packageName}_preferences", Context.MODE_PRIVATE)
        return keys.associateWith { key -> prefs.all[key]?.toString() }
    }
}

/**
 * expo-secure-store's Android format: SharedPreferences `SecureStore`, entries keyed `<keychainService>-<key>`,
 * holding `{ct, iv, tlen}` encrypted with AES/GCM under the AndroidKeyStore alias `AES/GCM/NoPadding:<service>[:suffix]`.
 * Keystore keys belong to the installing package, so this only decrypts in the same app (the release `com.betterrail`).
 */
object SecureStoreReader {
    private const val PREFS = "SecureStore"
    private const val SERVICE = "key_v1"
    private const val CIPHER = "AES/GCM/NoPadding"
    private const val MIN_TAG_BITS = 96

    data class EncryptedItem(val ciphertext: String, val iv: String, val tagLength: Int, val requiresAuthentication: Boolean)

    /** Parses the stored JSON envelope; null when it isn't an AES item this reader can open. */
    fun parseItem(json: String): EncryptedItem? {
        val obj = runCatching { Json.parseToJsonElement(json) }.getOrNull() as? JsonObject ?: return null
        val scheme = (obj["scheme"] as? JsonPrimitive)?.content
        if (scheme != null && scheme != "aes") return null
        val ct = (obj["ct"] as? JsonPrimitive)?.content ?: return null
        val iv = (obj["iv"] as? JsonPrimitive)?.content ?: return null
        val tlen = (obj["tlen"] as? JsonPrimitive)?.intOrNull ?: return null
        if (tlen < MIN_TAG_BITS) return null
        val auth = (obj["requireAuthentication"] as? JsonPrimitive)?.booleanOrNull ?: false
        return EncryptedItem(ct, iv, tlen, auth)
    }

    fun decrypt(item: EncryptedItem, key: SecretKey, decodeBase64: (String) -> ByteArray): String {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(item.tagLength, decodeBase64(item.iv)))
        return cipher.doFinal(decodeBase64(item.ciphertext)).decodeToString()
    }

    /** Reads and decrypts `key`. Absent only when there's no item; anything present that can't be opened is Failed. */
    fun read(context: Context, key: String): SourceRead<String> {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("$SERVICE-$key", null) ?: return SourceRead.Absent
        // Present but unopenable is never "absent": it may be the only credential for a server registration. The
        // importer gives it up after its launch limit instead.
        val item = parseItem(raw) ?: return SourceRead.Failed(IllegalStateException("Unsupported SecureStore item"))
        if (item.requiresAuthentication) return SourceRead.Failed(IllegalStateException("SecureStore item needs authentication"))
        return try {
            val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            // Items written before expo-secure-store 13 use the alias without the auth suffix
            val aliases = listOf("$CIPHER:$SERVICE:keystoreUnauthenticated", "$CIPHER:$SERVICE")
            for (alias in aliases) {
                val entry = keyStore.getEntry(alias, null) as? KeyStore.SecretKeyEntry ?: continue
                val plain = try {
                    decrypt(item, entry.secretKey) { Base64.decode(it, Base64.DEFAULT) }
                } catch (e: javax.crypto.AEADBadTagException) {
                    continue // not the key this item was written with
                }
                return SourceRead.Read(plain)
            }
            SourceRead.Failed(IllegalStateException("No keystore key opens the SecureStore item"))
        } catch (e: Exception) {
            SourceRead.Failed(e)
        }
    }
}
