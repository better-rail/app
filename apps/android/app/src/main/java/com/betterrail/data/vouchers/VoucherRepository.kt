package com.betterrail.data.vouchers

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import androidx.datastore.core.DataStore
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.PendingVoucherOrder
import com.betterrail.data.prefs.Voucher
import com.betterrail.data.prefs.VouchersData
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.time.IsraelTime
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import java.io.IOException
import java.time.LocalDateTime
import javax.inject.Inject
import javax.inject.Singleton

/** RN `voucherConfigQueryKey` */
data object VoucherConfigKey : QueryKey {
    override val queryName get() = "voucherConfig"
}

/** RN `voucherCapacityQueryKey(date)` */
data class VoucherCapacityKey(val date: String) : QueryKey {
    override val queryName get() = "voucherCapacity"
}

/** RN ["voucherPhoneLimit", trainNumber, date]: what's left for the signed-in phone */
data class VoucherPhoneLimitKey(val trainNumber: Int, val date: String) : QueryKey {
    override val queryName get() = "voucherPhoneLimit"
}

/** Whether a voucher can be booked for a train right now, and how many seats it has left (RN useVoucherAvailability). */
data class VoucherAvailability(
    val isBookable: Boolean = false,
    val isSoldOut: Boolean = false,
    val remaining: Int? = null,
    val isLow: Boolean = false,
)

/** An order's progress, kept by the repository so it outlives the screen that asked for it. */
sealed interface OrderState {
    data object Idle : OrderState
    data object Ordering : OrderState
    data class Ordered(val code: String) : OrderState
    data class Failed(val error: Throwable) : OrderState
}

/** RN trackVoucherFailure: the failure's safe category, and the session replay it can be watched in. */
fun trackVoucherFailure(step: String, error: Throwable) {
    Analytics.track("voucher_failed", mapOf("step" to step, "reason" to voucherErrorReason(error), "replay_id" to Telemetry.flushReplay()))
}

/** Booking closed between opening the flow and ordering: the kill switch went off, or the window passed. */
class BookingClosedException : Exception("Voucher booking is closed for this train")

/** An earlier order for this train may have gone through (no answer came back), so it isn't sent again. */
class OrderMayHaveGoneThroughException(cause: Throwable? = null) : Exception("An earlier order for this train may have been accepted", cause)

private fun PendingVoucherOrder.isFor(train: VoucherTrain) =
    trainNumber == train.trainNumber && departureDate == train.departureDate && fromStationId == train.originStationId && toStationId == train.destinationStationId

private fun PendingVoucherOrder.isKept(now: LocalDateTime) = runCatching { LocalDateTime.parse(arrivalAt).plusDays(1).isAfter(now) }.getOrDefault(false)

/**
 * After the order was sent: a timeout, a dropped connection, a server error or an unreadable success may each hide a
 * booking. A failure to connect at all (no network, DNS) sent nothing, and a 4xx is a clear rejection.
 */
fun isAmbiguousOrderFailure(error: Throwable): Boolean = when (error) {
    is java.net.UnknownHostException, is java.net.ConnectException, is java.net.NoRouteToHostException, is javax.net.ssl.SSLHandshakeException -> false
    is IOException -> true
    is VoucherApiException -> error.status == null || error.status >= 500
    else -> true
}

@OptIn(ExperimentalCoroutinesApi::class)
@Singleton
class VoucherRepository(
    private val store: DataStore<VouchersData>,
    private val client: QueryClient,
    backendProvider: () -> VoucherBackend,
    /** Outlives every screen: an accepted order is saved even after the rider left */
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    // Built on first use (its HTTP client, and in debug builds a property read), not where a screen asks for the vouchers
    private val backend: VoucherBackend by lazy(backendProvider)

    @Inject constructor(stores: AppStores, client: QueryClient, backend: dagger.Lazy<VoucherBackend>) : this(stores.vouchers, client, { backend.get() })

    constructor(
        store: DataStore<VouchersData>,
        client: QueryClient,
        backend: VoucherBackend,
        scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    ) : this(store, client, { backend }, scope)

    private val orders = MutableStateFlow<Map<VoucherTrain, OrderState>>(emptyMap())
    // An order Israel Rail accepted that couldn't be saved yet; saved again instead of ordering twice
    private val unsaved = mutableMapOf<VoucherTrain, Voucher>()
    // Bumped by "delete all data": an order started before it writes nothing after it
    private val generation = java.util.concurrent.atomic.AtomicInteger()

    /** "Delete all data" (the store itself is cleared by the reset): what's in memory goes, and in-flight orders write nothing. */
    fun reset() {
        generation.incrementAndGet()
        synchronized(unsaved) { unsaved.clear() }
        orders.value = emptyMap()
        expired.value = false
    }

    /** The sign-in expired: the phone step says so when the flow returns to it */
    private val expired = MutableStateFlow(false)
    val signInExpired: StateFlow<Boolean> = expired.asStateFlow()

    /** The stored vouchers, without those a day past arrival (RN hydrateVouchersStore's pruning). */
    val data: Flow<VouchersData> = store.data
        .catch { emit(VouchersData()) }
        .map { data -> data.copy(vouchers = data.vouchers.filter { isVoucherKept(it, IsraelTime.now()) }) }
        .distinctUntilChanged()

    // The stored vouchers as of the latest read, published in order by one collector, for a screen's first frame
    private val snapshot = MutableStateFlow<List<Voucher>?>(null)
    private val publishing = java.util.concurrent.atomic.AtomicBoolean(false)

    /** The vouchers a screen can draw in its first frame; null until [startPublishing] read them. */
    val lastVouchers: List<Voucher>? get() = snapshot.value

    /** Starts the snapshot's publisher (once per process), off the main thread. */
    fun startPublishing() {
        if (!publishing.compareAndSet(false, true)) return
        scope.launch { data.collect { snapshot.value = it.vouchers } }
    }

    /** Suspends until the snapshot holds a value (callers bound the wait). */
    suspend fun awaitSnapshot() {
        snapshot.first { it != null }
    }

    /** Removes expired tickets from disk too, not only from what's shown (on launch and resume). */
    suspend fun prune() {
        val now = IsraelTime.now()
        runCatching {
            store.updateData { data ->
                if (data.vouchers.all { isVoucherKept(it, now) } && data.pendingOrders.all { it.isKept(now) }) data
            else data.copy(vouchers = data.vouchers.filter { isVoucherKept(it, now) }, pendingOrders = data.pendingOrders.filter { it.isKept(now) })
            }
        }
    }

    fun config(): Flow<QueryState<VoucherConfig>> = client.observe(VoucherConfigKey, CONFIG_OPTIONS) { backend.getConfig() }

    fun capacity(date: String): Flow<QueryState<List<TrainRemainingCapacity>>> =
        client.observe(VoucherCapacityKey(date), CAPACITY_OPTIONS) { backend.getRemainingCapacity(date) }

    /** Never cached (RN cacheTime 0): the sign-in it needs lasts five minutes. */
    fun phoneLimit(trainNumber: Int, date: String): Flow<QueryState<CapacityLimit>> =
        client.observe(VoucherPhoneLimitKey(trainNumber, date), PHONE_LIMIT_OPTIONS) { backend.getCapacityLimit(trainNumber, date) }

    /**
     * Nothing is fetched for a null train, as RN's disabled queries. The booking window is checked again when it opens
     * and when it closes, so a screen left open across either edge follows it.
     */
    fun availability(train: VoucherTrain?, now: () -> LocalDateTime = IsraelTime::now): Flow<VoucherAvailability> {
        if (train == null) return flowOf(VoucherAvailability())
        return config().map { it.data }.distinctUntilChanged().flatMapLatest { config ->
            if (config == null || !config.isActive) return@flatMapLatest flowOf(VoucherAvailability())
            windowTicks(train, config, now).distinctUntilChanged().flatMapLatest { bookable ->
                if (!bookable) return@flatMapLatest flowOf(VoucherAvailability())
                capacity(train.departureDate).map { query ->
                    val remaining = query.data?.firstOrNull { it.trainNumber == train.trainNumber }?.remaining
                    val lowThreshold = config.defaultTrainCapacity * config.lowCapacityPercent / 100
                    VoucherAvailability(
                        isBookable = remaining != 0,
                        isSoldOut = remaining == 0,
                        remaining = remaining,
                        isLow = remaining != null && remaining > 0 && remaining <= lowThreshold,
                    )
                }
            }
        }.distinctUntilChanged()
    }

    /** Whether the window is open, emitted now and again at each edge still ahead. */
    private fun windowTicks(train: VoucherTrain, config: VoucherConfig, now: () -> LocalDateTime) = flow {
        while (true) {
            val at = now()
            emit(isVoucherBookable(train.departure, train.arrival, config, at))
            val wait = msUntilNextEdge(train, config, at) ?: break
            delay(wait + 1_000)
        }
    }

    @Volatile private var codeGeneration = 0

    suspend fun sendCode(phone: String) {
        codeGeneration = generation.get()
        backend.sendCode(phone)
        expired.value = false
    }

    suspend fun verifyCode(phone: String, code: String) = backend.verifyCode(phone, code)

    fun orderState(train: VoucherTrain): Flow<OrderState> = orders.map { it[train] ?: OrderState.Idle }.distinctUntilChanged()

    /** The screen took the result (navigated, or showed the error). */
    fun consumeOrder(train: VoucherTrain) = orders.update { it - train }

    /** A sign-in that expired sends the rider back to the phone step, which says so. */
    fun markSignInExpired() {
        expired.value = true
    }

    /**
     * Orders in the repository's own scope, so leaving the screen can't drop an order Israel Rail accepted. Booking is
     * checked once more first: the kill switch and the window may have closed since the flow opened.
     */
    fun order(train: VoucherTrain, passengers: Int, phone: String, now: () -> LocalDateTime = IsraelTime::now) {
        if (orders.value[train] == OrderState.Ordering) return
        orders.update { it + (train to OrderState.Ordering) }
        val taken = generation.get()
        scope.launch {
            val result = runCatching {
                synchronized(unsaved) { unsaved[train] }?.let { return@runCatching save(train, it, taken) }
                if (!FeatureFlags.vouchersEnabled(FeatureFlags.state.value)) throw BookingClosedException()
                val config = client.fetch(VoucherConfigKey, CONFIG_OPTIONS) { backend.getConfig() }
                if (!config.isActive || !isVoucherBookable(train.departure, train.arrival, config, now())) throw BookingClosedException()
                // On disk before the request: a process death while it's out leaves the order pending, not forgotten
                val pending = PendingVoucherOrder(train.trainNumber, train.departureDate, train.originStationId, train.destinationStationId, train.arrivalTime, System.currentTimeMillis())
                updateIfCurrent(taken) { it.copy(pendingOrders = it.pendingOrders.filterNot { p -> p.isFor(train) } + pending) }
                // Checked right before the submit: a reset since the tap books nothing
                if (generation.get() != taken) throw CancellationException("Data was deleted")
                val code = try {
                    backend.order(OrderVoucherParams(train.trainNumber, train.departureDate, train.originStationId, train.destinationStationId, passengers))
                } catch (e: Exception) {
                    if (e is CancellationException) throw e
                    // Sent with no clear answer: it may have been booked, so the record stays and the rider is asked
                    if (isAmbiguousOrderFailure(e)) throw OrderMayHaveGoneThroughException(e)
                    clearPending(train, taken)
                    throw e
                }
                save(train, newVoucher(train, code, passengers, phone, System.currentTimeMillis()).also { synchronized(unsaved) { if (generation.get() == taken) unsaved[train] = it } }, taken)
            }
            result.exceptionOrNull()?.let { if (it is CancellationException) throw it }
            if (generation.get() != taken) return@launch
            // Tracked here, so an order that finishes after the rider left the screen still counts
            result.onSuccess { Analytics.track("voucher_booked", mapOf("passengers" to passengers)) }
                .onFailure { trackVoucherFailure("order", it) }
            orders.update { it + (train to result.fold({ OrderState.Ordered(it) }, { OrderState.Failed(it) })) }
        }
    }

    /** The rider read the "may have gone through" notice: closed it, or chose to order again */
    suspend fun dismissPendingOrder(train: VoucherTrain) = clearPending(train, generation.get())

    private suspend fun clearPending(train: VoucherTrain, taken: Int) =
        updateIfCurrent(taken) { it.copy(pendingOrders = it.pendingOrders.filterNot { p -> p.isFor(train) }) }

    /** A write that a "delete all data" since [taken] cancels */
    private suspend fun updateIfCurrent(taken: Int, transform: (VouchersData) -> VouchersData) {
        store.updateData { data -> if (generation.get() == taken) transform(data) else data }
    }

    private suspend fun save(train: VoucherTrain, voucher: Voucher, taken: Int): String {
        updateIfCurrent(taken) { data ->
            val kept = data.vouchers.filter { isVoucherKept(it, IsraelTime.now()) && it.confirmationCode != voucher.confirmationCode }
            data.copy(vouchers = kept + voucher, pendingOrders = data.pendingOrders.filterNot { it.isFor(train) })
        }
        synchronized(unsaved) { unsaved.remove(train) }
        client.invalidate { it == VoucherCapacityKey(train.departureDate) }
        return voucher.confirmationCode
    }

    /** Whether an order for this train is pending (sent with no answer back), which blocks ordering it again. */
    fun hasPendingOrder(train: VoucherTrain, now: () -> LocalDateTime = IsraelTime::now): Flow<Boolean> =
        store.data.catch { emit(VouchersData()) }.map { data -> data.pendingOrders.any { it.isFor(train) && it.isKept(now()) } }.distinctUntilChanged()

    /** A ticket ordered for this train after `since` (a screen restored after the process died mid-order). */
    suspend fun orderedSince(train: VoucherTrain, since: Long): String? =
        data.first().vouchers.filter { it.trainNumber == train.trainNumber && it.departureDate == train.departureDate && it.createdAt >= since }
            .maxByOrNull { it.createdAt }?.confirmationCode

    suspend fun remove(confirmationCode: String) =
        store.updateData { data -> data.copy(vouchers = data.vouchers.filterNot { it.confirmationCode == confirmationCode }) }

    /** The last number used to book, prefilled next time */
    suspend fun setPhone(phone: String) = updateIfCurrent(codeGeneration) { it.copy(phone = phone) }

    companion object {
        private val CONFIG_OPTIONS = QueryOptions(staleTime = 60 * 60 * 1000L)
        private val CAPACITY_OPTIONS = QueryOptions(staleTime = 60_000L)
        private val PHONE_LIMIT_OPTIONS = QueryOptions(cacheTime = 0L)

        fun newVoucher(train: VoucherTrain, code: String, passengers: Int, phone: String, createdAt: Long) = Voucher(
            confirmationCode = code,
            trainNumber = train.trainNumber,
            departureDate = train.departureDate,
            departureTime = IsraelTime.legacyMillis(train.departure),
            arrivalTime = IsraelTime.legacyMillis(train.arrival),
            fromStationId = train.originStationId,
            toStationId = train.destinationStationId,
            passengers = passengers,
            phone = phone,
            createdAt = createdAt,
            departureAt = train.departureTime,
            arrivalAt = train.arrivalTime,
        )

        /** Time until the booking window next opens or closes, or null when both edges are behind. */
        fun msUntilNextEdge(train: VoucherTrain, config: VoucherConfig, now: LocalDateTime): Long? {
            fun ms(time: LocalDateTime) = time.atZone(IsraelTime.zone).toInstant().toEpochMilli()
            val opensAt = ms(train.departure) - (config.bookingWindowHours * 3_600_000).toLong()
            val closesAt = ms(train.arrival) + (config.lateBookingMinutes * 60_000).toLong()
            val at = ms(now)
            return listOf(opensAt, closesAt + 1).firstOrNull { it > at }?.let { it - at }
        }
    }
}
