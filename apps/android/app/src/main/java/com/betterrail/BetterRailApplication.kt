package com.betterrail

import android.app.Application
import android.util.Log
import com.betterrail.alarm.ArrivalAlarmScheduler
import com.betterrail.alarm.ArrivalAlarmService
import com.betterrail.data.device.DeviceSync
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.push.PushTokens
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.notifications.Channels
import com.betterrail.ui.Feedback
import dagger.hilt.android.HiltAndroidApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltAndroidApp
class BetterRailApplication : Application() {

    @Inject lateinit var stations: StationsRepository
    @Inject lateinit var rides: RideRepository
    @Inject lateinit var alarms: ArrivalAlarms
    @Inject lateinit var recurring: RecurringRidesRepository
    @Inject lateinit var deviceSync: DeviceSync
    @Inject lateinit var pushTokens: PushTokens

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** The legacy import, the station list and the ride, loaded off the main thread; the splash screen waits for it. */
    lateinit var ready: Deferred<Unit>
        private set

    suspend fun awaitReady() = ready.await()

    override fun onCreate() {
        super.onCreate()
        Channels.ensureAppChannels(this)
        ready = scope.async {
            LegacyMigration.ensureMigrated(this@BetterRailApplication)
            stations.stations
            rides.initialize()
            // A force stop drops the app's alarms without telling it; rescheduling is idempotent otherwise
            ArrivalAlarmScheduler.restore(this@BetterRailApplication)
            alarms.refresh()
            Unit
        }
        if (Feedback.quiet) Log.i("BetterRail", "Quiet mode: haptics, alarm sound and vibration off; notifications on silent channels")
        if (!pushTokens.isAvailable) Log.i("BetterRail", "Push disabled: built without app/google-services.json")
        scope.launch {
            ready.await()
            // Every change to the rides (and the first read) syncs; an unchanged state sends nothing
            recurring.rides.distinctUntilChanged().collect { deviceSync.sync() }
        }
        scope.launch {
            ready.await()
            pushTokens.refreshed.collect { deviceSync.sync() }
        }
        // A stop's alarm stopped ringing (it may have been the last): the ride's alarm follows without waiting to resume
        ArrivalAlarmService.stopListeners.add { if (ready.isCompleted) scope.launch { alarms.refresh() } }
    }

    /**
     * The app's screen came back (RN's AppState "active"): catch up with what the receivers, pushes and the alarm did
     * meanwhile. The full-screen alarm is another activity, so this follows the main activity, not the process.
     */
    fun onAppResumed() {
        if (!ready.isCompleted) return
        scope.launch {
            rides.reloadFromPrefs()
            rides.refreshPermissions()
            alarms.refresh()
            deviceSync.sync(resetRetries = true)
        }
    }
}
