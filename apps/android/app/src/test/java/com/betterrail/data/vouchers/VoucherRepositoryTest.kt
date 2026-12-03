package com.betterrail.data.vouchers

import androidx.datastore.core.DataStore
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.prefs.VouchersData
import com.betterrail.data.telemetry.FeatureFlags
import com.betterrail.data.telemetry.FlagSnapshot
import com.betterrail.data.time.IsraelTime
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.time.LocalDateTime

/** The order lives in the repository, against the debug fake: no screen, no Israel Rail. */
class VoucherRepositoryTest {
    private class MemoryStore(var failWrites: Int = 0) : DataStore<VouchersData> {
        override val data = MutableStateFlow(VouchersData())
        override suspend fun updateData(transform: suspend (t: VouchersData) -> VouchersData): VouchersData {
            if (failWrites > 0) {
                failWrites--
                throw IOException("disk full")
            }
            return transform(data.value).also { data.value = it }
        }
    }

    /** Counts the orders that reach the backend. */
    private class CountingBackend(private val inner: FakeVoucherBackend = FakeVoucherBackend()) : VoucherBackend by inner {
        var orders = 0
        override suspend fun order(params: OrderVoucherParams): String {
            orders++
            return inner.order(params)
        }
    }

    private val now = IsraelTime.now().withSecond(0).withNano(0)
    private val train = VoucherTrain(512, now.plusHours(2).toString(), now.plusHours(3).toString(), 4600, VOUCHER_STATION_ID)

    // A foreground scope on the test's clock, so advanceUntilIdle runs the repository's work (and its cache's GC timers)
    private fun TestScope.repository(store: DataStore<VouchersData>, backend: VoucherBackend): VoucherRepository {
        val scope = CoroutineScope(StandardTestDispatcher(testScheduler) + Job())
        return VoucherRepository(store, QueryClient(scope = scope), backend, scope)
    }

    @After
    fun resetFlags() = FeatureFlags.publish(FlagSnapshot())

    @Test
    fun `an accepted order is saved by the repository and reported as state`() = runTest {
        val store = MemoryStore()
        val repository = repository(store, CountingBackend())
        repository.order(train, passengers = 2, phone = "0501234567")
        advanceUntilIdle()
        val state = repository.orderState(train).first()
        assertTrue(state is OrderState.Ordered)
        val saved = store.data.value.vouchers.single()
        assertEquals((state as OrderState.Ordered).code, saved.confirmationCode)
        assertEquals(train.departureTime, saved.departureAt)
        // Taken by the screen, it's gone
        repository.consumeOrder(train)
        assertEquals(OrderState.Idle, repository.orderState(train).first())
    }

    @Test
    fun `a ticket that couldn't be saved is saved again instead of ordering twice`() = runTest {
        val store = MemoryStore(failWrites = 1)
        val backend = CountingBackend()
        val repository = repository(store, backend)
        repository.order(train, 1, "0501234567")
        advanceUntilIdle()
        assertTrue(repository.orderState(train).first() is OrderState.Failed)
        repository.order(train, 1, "0501234567")
        advanceUntilIdle()
        assertTrue(repository.orderState(train).first() is OrderState.Ordered)
        assertEquals(1, backend.orders)
        assertEquals(1, store.data.value.vouchers.size)
    }

    @Test
    fun `booking switched off after the flow opened stops the order`() = runTest {
        FeatureFlags.publish(FlagSnapshot(loaded = true, values = mapOf("jerusalem-vouchers" to false)))
        val backend = CountingBackend()
        val repository = repository(MemoryStore(), backend)
        repository.order(train, 1, "0501234567")
        advanceUntilIdle()
        val state = repository.orderState(train).first() as OrderState.Failed
        assertTrue(state.error is BookingClosedException)
        assertEquals(0, backend.orders)
    }

    @Test
    fun `an expired sign-in fails the order as such`() = runTest {
        val backend = CountingBackend()
        backend.verifyCode("0501234567", "99999")
        val repository = repository(MemoryStore(), backend)
        repository.order(train, 1, "0501234567")
        advanceUntilIdle()
        val state = repository.orderState(train).first() as OrderState.Failed
        assertEquals(VoucherError.CodeExpired, voucherError(state.error))
    }

    @Test
    fun `the booking window is looked at again at each edge`() {
        val config = VoucherConfig(true, bookingWindowHours = 72.0, lateBookingMinutes = 60.0, lowCapacityPercent = 5.0, defaultTrainCapacity = 500.0)
        val departure = LocalDateTime.of(2026, 10, 15, 12, 0)
        val far = VoucherTrain(1, departure.toString(), departure.plusHours(1).toString(), 4600, VOUCHER_STATION_ID)
        // Before it opens: wait until 72 hours before departure
        assertEquals(60 * 60_000L, VoucherRepository.msUntilNextEdge(far, config, departure.minusHours(73)))
        // Open: wait until an hour after arrival
        assertEquals(2 * 60 * 60_000L + 1, VoucherRepository.msUntilNextEdge(far, config, departure))
        // Closed for good
        assertNull(VoucherRepository.msUntilNextEdge(far, config, departure.plusHours(3)))
    }
}
