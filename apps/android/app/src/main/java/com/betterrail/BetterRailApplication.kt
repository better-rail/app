package com.betterrail

import android.app.Application
import android.util.Log
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.stations.StationsRepository
import com.betterrail.ui.Feedback
import dagger.hilt.android.HiltAndroidApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import javax.inject.Inject

@HiltAndroidApp
class BetterRailApplication : Application() {

    @Inject lateinit var stations: StationsRepository

    /** The legacy import and the station list, loaded off the main thread; the splash screen waits for it. */
    lateinit var ready: Deferred<Unit>
        private set

    override fun onCreate() {
        super.onCreate()
        ready = CoroutineScope(SupervisorJob() + Dispatchers.IO).async {
            LegacyMigration.ensureMigrated(this@BetterRailApplication)
            stations.stations
            Unit
        }
        if (Feedback.quiet) Log.i("BetterRail", "Quiet mode: haptics and sound off")
    }
}
