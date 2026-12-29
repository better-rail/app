package com.betterrail.di

import android.content.Context
import android.util.Log
import com.betterrail.BuildConfig
import com.betterrail.data.api.RailApiService
import com.betterrail.data.api.RailRequestLogger
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.fares.FaresService
import com.betterrail.data.buses.BusesService
import com.betterrail.data.vouchers.FakeVoucherBackend
import com.betterrail.data.vouchers.RailVoucherApi
import com.betterrail.data.vouchers.VoucherBackend
import com.betterrail.data.api.SERVER_BASE_URL
import com.betterrail.data.history.TrainHistoryService
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.ResetMarkers
import dagger.Module
import dagger.Provides
import dagger.hilt.InstallIn
import dagger.hilt.android.qualifiers.ApplicationContext
import dagger.hilt.components.SingletonComponent
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import java.util.concurrent.TimeUnit
import javax.inject.Singleton
import com.betterrail.data.device.DeviceApi
import com.betterrail.data.migration.LegacyMigration
import com.betterrail.data.device.DeviceSync
import com.betterrail.data.device.EncryptedIdentityStore
import com.betterrail.data.device.FlagsLastSyncStore
import com.betterrail.data.prefs.UserDataRepository
import com.betterrail.data.push.FirebasePushTokens
import com.betterrail.data.push.PushTokens
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.ride.AndroidAlarmDevice
import com.betterrail.data.ride.AndroidAlarmTexts
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.RideApiService
import com.betterrail.data.ride.RideBackend
import com.betterrail.data.ride.DebugProps
import com.betterrail.data.ride.LocalRideBackend
import com.betterrail.data.ride.ServerRideBackend
import com.betterrail.data.ride.RideHistory
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.status.ServiceStatusService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first

@Module
@InstallIn(SingletonComponent::class)
object AppModule {
    private val apiJson = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
        encodeDefaults = true
        explicitNulls = false
    }

    @Provides
    @Singleton
    fun stores(@ApplicationContext context: Context): AppStores = AppStores.get(context)

    @Provides
    @Singleton
    fun queryClient(): QueryClient = QueryClient(
        log = if (BuildConfig.DEBUG) { message -> Log.i("QueryCache", message) } else null,
        onError = Telemetry::reportQueryError,
    )

    @Provides
    @Singleton
    fun okHttp(): OkHttpClient = OkHttpClient.Builder()
        .callTimeout(30, TimeUnit.SECONDS)
        .apply { if (BuildConfig.DEBUG) addInterceptor(RailRequestLogger) }
        .addInterceptor(com.betterrail.PerfTrace.HttpInterceptor)
        .build()

    private fun retrofit(client: OkHttpClient) = Retrofit.Builder()
        .baseUrl(SERVER_BASE_URL)
        .client(client)
        .addConverterFactory(apiJson.asConverterFactory("application/json".toMediaType()))
        .build()

    @Provides
    @Singleton
    fun railApi(client: OkHttpClient): RailApiService =
        // OkHttp's default of 10 seconds cuts off searches the rail API hasn't cached (up to 15 seconds)
        retrofit(client.newBuilder().readTimeout(30, TimeUnit.SECONDS).build()).create(RailApiService::class.java)

    @Provides
    @Singleton
    fun rideApi(client: OkHttpClient): RideApiService {
        // Starting a ride (the only POST) waits on the server's route lookup, which may take 18 seconds
        val patient = client.newBuilder().addInterceptor { chain ->
            val request = chain.request()
            (if (request.method == "POST") chain.withReadTimeout(20, TimeUnit.SECONDS) else chain).proceed(request)
        }.build()
        return retrofit(patient).create(RideApiService::class.java)
    }

    @Provides
    @Singleton
    fun faresService(client: OkHttpClient): FaresService = retrofit(client).create(FaresService::class.java)

    @Provides
    @Singleton
    fun busesService(client: OkHttpClient): BusesService = retrofit(client).create(BusesService::class.java)

    @Provides
    @Singleton
    fun serviceStatusService(client: OkHttpClient): ServiceStatusService = retrofit(client).create(ServiceStatusService::class.java)

    @Provides
    @Singleton
    fun trainHistoryService(client: OkHttpClient): TrainHistoryService = retrofit(client).create(TrainHistoryService::class.java)

    @Provides
    @Singleton
    fun pushTokens(tokens: FirebasePushTokens): PushTokens = tokens

    @Provides
    @Singleton
    fun rideBackend(server: ServerRideBackend): RideBackend =
        if (DebugProps.localRides) LocalRideBackend.also { Log.i("BetterRail", "Local rides: the ride server isn't called") } else server

    @Provides
    @Singleton
    fun voucherBackend(@ApplicationContext context: Context, client: OkHttpClient): VoucherBackend =
        if (DebugProps.fakeVouchers) {
            FakeVoucherBackend().also { Log.i("BetterRail", "Fake vouchers: Israel Railways isn't called; the code is ${FakeVoucherBackend.CODE}") }
        } else {
            RailVoucherApi(client, languageId = { AppLanguages.current(context).railApiName })
        }

    /** Work that outlives any screen: alarm syncs and device syncs. */
    private val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @Provides
    @Singleton
    fun rideHistory(@ApplicationContext context: Context, stores: AppStores) = RideHistory(
        store = stores.rideHistory,
        scope = appScope,
        // The reset itself ends the live ride, after its new generation began
        generation = { if (ResetMarkers.isInProgress(context)) null else ResetMarkers.generation(context) },
        mayWrite = { ResetMarkers.mayWrite(context, it) },
    )

    @Provides
    @Singleton
    fun arrivalAlarms(
        @ApplicationContext context: Context,
        rides: RideRepository,
        backend: RideBackend,
        stations: StationsRepository,
        userData: UserDataRepository,
        tokens: PushTokens,
    ): ArrivalAlarms = ArrivalAlarms(
        rides = rides,
        device = AndroidAlarmDevice(context),
        backend = backend,
        texts = AndroidAlarmTexts(context, stations),
        selectedSound = { userData.settings.first().arrivalAlarmSound },
        pushToken = { tokens.token() },
        locale = { AppLanguages.current(context).code },
        scope = appScope,
    )

    @Provides
    @Singleton
    fun resetMarkers(@ApplicationContext context: Context) = ResetMarkers(context)

    @Provides
    @Singleton
    fun deviceSync(
        @ApplicationContext context: Context,
        markers: ResetMarkers,
        client: OkHttpClient,
        stores: AppStores,
        recurring: RecurringRidesRepository,
        tokens: PushTokens,
    ): DeviceSync {
        val identities = EncryptedIdentityStore(stores)
        return DeviceSync(
            api = DeviceApi(client, SERVER_BASE_URL, identities),
            identities = identities,
            lastSync = FlagsLastSyncStore(stores),
            rides = { recurring.ridesForSync() },
            token = { tokens.token() },
            pushAvailable = { tokens.isAvailable },
            migrated = { LegacyMigration.syncAuthoritative(stores.migration.data.first(), stores.ledger) },
            locale = { AppLanguages.current(context).code },
            appVersion = BuildConfig.VERSION_NAME,
            scope = appScope,
            deletion = markers,
            legacyIdentityPending = { !LegacyMigration.resolved(stores.migration.data.first(), stores.ledger, LegacyMigration.IDENTITY) },
            resetInProgress = { markers.inProgress },
        )
    }
}
