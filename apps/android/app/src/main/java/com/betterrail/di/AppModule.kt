package com.betterrail.di

import android.content.Context
import android.util.Log
import com.betterrail.BuildConfig
import com.betterrail.data.api.RailApiService
import com.betterrail.data.api.RailRequestLogger
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.api.SERVER_BASE_URL
import com.betterrail.data.prefs.AppStores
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
    fun queryClient(): QueryClient = QueryClient(log = if (BuildConfig.DEBUG) { message -> Log.i("QueryCache", message) } else null)

    @Provides
    @Singleton
    fun okHttp(): OkHttpClient = OkHttpClient.Builder()
        .callTimeout(30, TimeUnit.SECONDS)
        .apply { if (BuildConfig.DEBUG) addInterceptor(RailRequestLogger) }
        .build()

    @Provides
    @Singleton
    fun railApi(client: OkHttpClient): RailApiService = Retrofit.Builder()
        .baseUrl(SERVER_BASE_URL)
        .client(client)
        .addConverterFactory(apiJson.asConverterFactory("application/json".toMediaType()))
        .build()
        .create(RailApiService::class.java)
}
