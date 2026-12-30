package com.betterrail.data.cache

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Identifies a query; implement with a data class per query so keys are typed and comparable. */
interface QueryKey {
    /** A stable name for logs and crash reports: class names don't survive R8, and the key's values hold stations */
    val queryName: String
}

/** react-query's options as the RN app uses them. Times in milliseconds. */
data class QueryOptions(
    val staleTime: Long = 0,
    val cacheTime: Long = 5 * 60_000L,
    val refetchInterval: Long? = null,
    /** Whether to try again after the `failureCount`-th failure */
    val retry: (failureCount: Int, error: Throwable) -> Boolean = { _, _ -> false },
)

data class QueryState<out T>(
    val data: T? = null,
    val dataUpdatedAt: Long = 0,
    /** The last fetch's failure; cached data stays alongside it */
    val error: Throwable? = null,
    val isFetching: Boolean = false,
) {
    val isInitialLoading: Boolean get() = data == null && isFetching
}

/**
 * A fetched value built from data fetched earlier (a timetable another query downloaded): `updatedAt` is when that
 * data was fetched. The entry is as old as its data, so it turns stale and polls again when the data does, not a full
 * interval after a fetch that only read it.
 */
class Dated<out T>(val value: T, val updatedAt: Long)

/**
 * A session-scoped query cache in the spirit of react-query: cached data is emitted at once and refetched when stale,
 * concurrent fetches of a key are shared, one poller per key runs while a collector asked for polling, and an entry
 * is dropped `cacheTime` after its last collector leaves. Fetches run in the client's scope, so a caller that stops
 * waiting doesn't cancel a request someone else joined.
 */
class QueryClient(
    internal val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    internal val clock: () -> Long = System::currentTimeMillis,
    /** Debug trace of cache lookups and fetches; keys appear as class name and hash only */
    internal val log: ((String) -> Unit)? = null,
    /** A fetch that failed for good, by its key's type (RN QueryCache onError) */
    private val onError: ((keyName: String, error: Throwable) -> Unit)? = null,
) {
    private class Entry(val label: String, var options: QueryOptions, var fetcher: suspend () -> Any?) {
        val state = MutableStateFlow(QueryState<Any?>())
        var inFlight: Deferred<Any?>? = null
        var observers = 0
        var gc: Job? = null
        /** Bumped by invalidate; a fetch that started before the bump doesn't count as fresh */
        var generation = 0
        var freshGeneration = -1
        /** When the data last landed (a fetch's end or `setData`); the data itself can be older ([Dated]) */
        var landedAt = 0L
        var pollers = 0
        var poll: Job? = null
    }

    // Every field of every entry is read and written under this lock
    private val lock = Any()
    private val entries = HashMap<QueryKey, Entry>()

    fun <T> observe(key: QueryKey, options: QueryOptions, fetch: suspend () -> T): Flow<QueryState<T>> = observeEntry(key, options, fetch)

    /** [observe], with a fetch that says how old the data it returns is. */
    fun <T> observeDated(key: QueryKey, options: QueryOptions, fetch: suspend () -> Dated<T>): Flow<QueryState<T>> = observeEntry(key, options, fetch)

    private fun <T> observeEntry(key: QueryKey, options: QueryOptions, fetch: suspend () -> Any?): Flow<QueryState<T>> = flow {
        val entry = acquire(key, options, fetch)
        try {
            coroutineScope {
                // Started before the first emission, so a cold key reads as loading rather than empty
                synchronized(lock) {
                    trace("observe", entry, options)
                    if (isStale(entry, options)) start(entry, options)
                }
                @Suppress("UNCHECKED_CAST")
                emitAll(entry.state.map { it as QueryState<T> })
            }
        } finally {
            release(key, entry, options)
        }
    }

    /** The data, fetching (or joining a fetch) unless it's fresher than `staleTime`. */
    suspend fun <T> fetch(key: QueryKey, options: QueryOptions, fetch: suspend () -> T): T = fetchEntry(key, options, fetch)

    /** [fetch], with a fetch that says how old the data it returns is. */
    suspend fun <T> fetchDated(key: QueryKey, options: QueryOptions, fetch: suspend () -> Dated<T>): T = fetchEntry(key, options, fetch)

    private suspend fun <T> fetchEntry(key: QueryKey, options: QueryOptions, fetch: suspend () -> Any?): T {
        lateinit var entry: Entry
        // Freshness and the returned data come from one snapshot, taken under the lock
        val deferred = synchronized(lock) {
            entry = entryFor(key, options, fetch)
            if (entry.observers == 0) entry.gc?.cancel()
            trace("fetch", entry, options)
            if (!isStale(entry, options)) {
                @Suppress("UNCHECKED_CAST")
                return entry.state.value.data as T
            }
            start(entry, options)
        }
        try {
            @Suppress("UNCHECKED_CAST")
            return deferred.await() as T
        } finally {
            synchronized(lock) { if (entry.observers == 0) scheduleGc(key, entry) }
        }
    }

    /** Warms the cache in the background; failures are silent. The fetch can return its data [Dated]. */
    fun prefetch(key: QueryKey, options: QueryOptions, fetch: suspend () -> Any?) {
        scope.launch { runCatching { fetchEntry<Any?>(key, options, fetch) } }
    }

    fun <T> getData(key: QueryKey): T? = synchronized(lock) {
        @Suppress("UNCHECKED_CAST")
        entries[key]?.state?.value?.data as T?
    }

    fun <T> setData(key: QueryKey, value: T) = synchronized(lock) {
        entries[key]?.let { entry ->
            entry.landedAt = clock()
            entry.state.update { it.copy(data = value, dataUpdatedAt = entry.landedAt, error = null) }
        }
    }

    /**
     * Rewrites the data of every matching entry in place, keeping its age (e.g. merging fresher live data). A transform
     * that returns the same object leaves its entry alone. Returns the data that changed.
     */
    fun <T> updateData(matches: (QueryKey) -> Boolean, transform: (T) -> T): List<T> = synchronized(lock) {
        val updated = ArrayList<T>()
        for ((key, entry) in entries) {
            if (!matches(key)) continue
            // Every write to an entry's state holds the lock, so the data read here is the data replaced
            @Suppress("UNCHECKED_CAST")
            val data = entry.state.value.data as T? ?: continue
            val next = transform(data)
            if (next === data) continue
            updated += next
            entry.state.update { it.copy(data = next) }
        }
        updated
    }

    /** Marks matching entries stale and refetches the observed ones; a fetch already running is followed by a new one. */
    fun invalidate(matches: (QueryKey) -> Boolean) = synchronized(lock) {
        for ((key, entry) in entries) {
            if (!matches(key)) continue
            entry.generation++
            if (entry.observers > 0 && entry.inFlight == null) start(entry, entry.options)
        }
    }

    /** Drops every entry ("delete all data"); a fetch still running lands in an entry no one holds any more. */
    fun clear() = synchronized(lock) {
        entries.values.forEach {
            it.gc?.cancel()
            it.poll?.cancel()
        }
        entries.clear()
    }

    fun remove(key: QueryKey) = synchronized(lock) {
        entries.remove(key)?.let {
            it.gc?.cancel()
            it.poll?.cancel()
        }
    }

    /**
     * Drops an entry nothing will ask for again, whatever its `cacheTime`: at once when no one observes it, or when the
     * fetch running for it lands. An observed entry is left as it is. True when the entry is gone.
     */
    fun abandon(key: QueryKey): Boolean = synchronized(lock) {
        val entry = entries[key] ?: return true
        if (entry.observers > 0) return false
        if (entry.inFlight == null) {
            remove(key)
            return true
        }
        // Collected when the fetch lands, unless someone observes it by then (an observer brings its own cacheTime)
        entry.options = entry.options.copy(cacheTime = 0)
        scheduleGc(key, entry)
        false
    }

    // ---------------------------------------------------------------------

    private fun entryFor(key: QueryKey, options: QueryOptions, fetch: suspend () -> Any?): Entry =
        entries.getOrPut(key) { Entry("${key.queryName}#${Integer.toHexString(key.hashCode()).takeLast(6)}", options, fetch) }.also {
            it.fetcher = fetch
            // The longest cacheTime asked for wins, as in react-query
            if (options.cacheTime > it.options.cacheTime) it.options = it.options.copy(cacheTime = options.cacheTime)
        }

    private fun acquire(key: QueryKey, options: QueryOptions, fetch: suspend () -> Any?) = synchronized(lock) {
        entryFor(key, options, fetch).also { entry ->
            entry.observers++
            entry.gc?.cancel()
            entry.gc = null
            options.refetchInterval?.let { interval ->
                // One poller per entry, however many collectors asked for it
                if (entry.pollers++ == 0) entry.poll = scope.launch { poll(entry, options, interval) }
            }
        }
    }

    // Polls `interval` after the data's time, or after an attempt that brought none, so a refetch someone else triggered
    // pushes the next poll back. A returning collector keeps the data's schedule rather than waiting a full interval.
    // Data older than its landing ([Dated]) is polled when it is an interval old, but never right after it landed.
    private suspend fun poll(entry: Entry, options: QueryOptions, interval: Long) {
        var lastAttempt = synchronized(lock) { if (entry.state.value.data != null) Long.MIN_VALUE else clock() }
        while (true) {
            val (state, due) = synchronized(lock) {
                val state = entry.state.value
                state to if (state.data != null && entry.landedAt >= lastAttempt) maxOf(state.dataUpdatedAt + interval, entry.landedAt + MIN_REPOLL_MS)
                else lastAttempt + interval
            }
            val wait = due - clock()
            if (wait > 0) {
                // Woken by a change of state too: data that lands meanwhile sets a new schedule
                withTimeoutOrNull(wait) { entry.state.first { it !== state } }
                continue
            }
            lastAttempt = clock()
            val deferred = synchronized(lock) { start(entry, options) }
            runCatching { deferred.await() }
        }
    }

    private fun release(key: QueryKey, entry: Entry, options: QueryOptions) = synchronized(lock) {
        entry.observers--
        if (options.refetchInterval != null && --entry.pollers == 0) {
            entry.poll?.cancel()
            entry.poll = null
        }
        if (entry.observers == 0) scheduleGc(key, entry)
    }

    // Called under the lock
    private fun scheduleGc(key: QueryKey, entry: Entry) {
        entry.gc?.cancel()
        entry.gc = scope.launch {
            delay(entry.options.cacheTime)
            synchronized(lock) {
                if (entry.observers > 0 || entries[key] !== entry) return@launch
                // A fetch still running keeps the entry; it's collected after that fetch lands
                val running = entry.inFlight
                if (running != null) {
                    running.invokeOnCompletion { synchronized(lock) { if (entry.observers == 0) scheduleGc(key, entry) } }
                } else {
                    entries.remove(key)
                }
            }
        }
    }

    // Called under the lock
    private fun trace(caller: String, entry: Entry, options: QueryOptions) {
        val log = log ?: return
        val state = entry.state.value
        val result = when {
            state.data == null -> if (entry.inFlight != null) "JOIN_IN_FLIGHT" else "MISS"
            !isStale(entry, options) -> "HIT_FRESH"
            else -> if (entry.inFlight != null) "HIT_STALE_JOIN_IN_FLIGHT" else "HIT_STALE_REFETCH"
        }
        log("$caller ${entry.label} $result")
    }

    // Called under the lock
    private fun isStale(entry: Entry, options: QueryOptions): Boolean {
        val state = entry.state.value
        return state.data == null || entry.freshGeneration != entry.generation || clock() - state.dataUpdatedAt >= options.staleTime
    }

    /** Starts a fetch, or joins the one in flight. Called under the lock. */
    private fun start(entry: Entry, options: QueryOptions): Deferred<Any?> =
        entry.inFlight ?: run {
            entry.state.update { it.copy(isFetching = true) }
            val generation = entry.generation
            scope.async { fetchWithRetry(entry, options, generation) }
        }.also { if (!it.isCompleted) entry.inFlight = it }

    private suspend fun fetchWithRetry(entry: Entry, options: QueryOptions, generation: Int): Any? {
        var failures = 0
        val started = clock()
        log?.invoke("fetch start ${entry.label}")
        try {
            while (true) {
                try {
                    val fetched = entry.fetcher()
                    val value = if (fetched is Dated<*>) fetched.value else fetched
                    synchronized(lock) {
                        entry.freshGeneration = generation
                        entry.landedAt = clock()
                        val updatedAt = if (fetched is Dated<*>) minOf(fetched.updatedAt, entry.landedAt) else entry.landedAt
                        entry.state.value = QueryState(value, updatedAt, error = null, isFetching = false)
                    }
                    log?.invoke("fetch end ${entry.label} ok ${clock() - started}ms")
                    return value
                } catch (e: Exception) {
                    if (e is kotlinx.coroutines.CancellationException) throw e
                    failures++
                    if (!options.retry(failures, e)) {
                        // Errors are surfaced but never replace cached data
                        synchronized(lock) { entry.state.update { it.copy(error = e, isFetching = false) } }
                        log?.invoke("fetch end ${entry.label} ${e::class.simpleName} ${clock() - started}ms")
                        onError?.invoke(entry.label.substringBefore('#'), e)
                        throw e
                    }
                }
            }
        } finally {
            synchronized(lock) {
                entry.inFlight = null
                entry.state.update { if (it.isFetching) it.copy(isFetching = false) else it }
                // Invalidated while this fetch ran: its answer may predate the change, so observers get one more
                if (entry.generation != generation && entry.observers > 0) start(entry, entry.options)
            }
        }
    }

    private companion object {
        /** A poll is never sooner than this after data landed, however old the data says it is */
        const val MIN_REPOLL_MS = 1_000L
    }
}
