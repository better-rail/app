package com.betterrail.data.prefs

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import androidx.datastore.core.DataStore
import java.io.File

/**
 * What the app knows about its user-owned stores beyond their contents, in plain SharedPreferences so any entry point
 * reads it synchronously: which ones the rider changed natively (a pending legacy import must not overwrite those),
 * and which were found unreadable and set aside (their defaults must not be taken for the rider's data).
 */
interface StoreLedger {
    fun isEdited(store: String): Boolean
    /** A native change; it also makes a store that was set aside authoritative again */
    fun markEdited(store: String)
    fun isDamaged(store: String): Boolean
    fun markDamaged(store: String)
    /** "Delete all data": nothing is anyone's anymore */
    fun clear() = Unit
}

class PrefsStoreLedger(context: Context) : StoreLedger {
    private val prefs: SharedPreferences = context.getSharedPreferences("store_ledger", Context.MODE_PRIVATE)

    override fun isEdited(store: String) = store in set(KEY_EDITED)

    @Synchronized
    override fun markEdited(store: String) {
        val edited = set(KEY_EDITED)
        val damaged = set(KEY_DAMAGED)
        if (store in edited && store !in damaged) return
        prefs.edit().putStringSet(KEY_EDITED, edited + store).putStringSet(KEY_DAMAGED, damaged - store).commit()
    }

    override fun isDamaged(store: String) = store in set(KEY_DAMAGED)

    @Synchronized
    override fun markDamaged(store: String) {
        prefs.edit().putStringSet(KEY_DAMAGED, set(KEY_DAMAGED) + store).commit()
    }

    override fun clear() {
        prefs.edit().clear().commit()
    }

    private fun set(key: String): Set<String> = prefs.getStringSet(key, null).orEmpty().toSet()

    private companion object {
        const val KEY_EDITED = "nativeEdited"
        const val KEY_DAMAGED = "damaged"
    }
}

/**
 * A user-owned store: every write that changes it counts as the rider's native edit in the [ledger], and the legacy
 * import goes through [import], which can't overwrite such an edit.
 */
class TrackedStore<T>(private val raw: DataStore<T>, val name: String, private val ledger: StoreLedger) : DataStore<T> {
    override val data = raw.data

    override suspend fun updateData(transform: suspend (t: T) -> T): T {
        var changed = false
        val result = raw.updateData { current -> transform(current).also { changed = it != current } }
        // Recorded once the write is on disk
        if (changed) ledger.markEdited(name)
        return result
    }

    /**
     * Writes the legacy import, in the same transaction that checks for a native edit: an edited store keeps the rider's
     * data, combined with the import by [merge] (by default the import is dropped).
     */
    suspend fun import(value: T, merge: (current: T, imported: T) -> T = { current, _ -> current }): T =
        raw.updateData { current -> if (ledger.isEdited(name)) merge(current, value) else value }
}

/** Keeps an unreadable store's file next to it (`<name>.unreadable`) before it's replaced, so it can still be recovered. */
internal fun setAside(file: File, store: String, ledger: StoreLedger, error: Throwable) {
    // Only the error's type: the file may hold personal data
    Log.e("AppStores", "The $store store is unreadable (${error.javaClass.simpleName}); it's kept as ${file.name}.unreadable")
    // An earlier copy isn't replaced: it may be the one with the rider's data
    val copy = File(file.parentFile, file.name + ".unreadable").let { if (it.exists()) File(file.parentFile, "${it.name}-${System.currentTimeMillis()}") else it }
    // A failed copy throws, so the file isn't replaced and the store stays unreadable rather than silently empty
    if (file.exists()) file.copyTo(copy)
    ledger.markDamaged(store)
}
