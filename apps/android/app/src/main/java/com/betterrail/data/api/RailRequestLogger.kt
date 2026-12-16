package com.betterrail.data.api

import android.util.Log
import okhttp3.Interceptor
import okhttp3.Response

/** Debug builds only: one logcat line per timetable request (path, status, timing), never stations or times. */
object RailRequestLogger : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val started = System.nanoTime()
        val response = chain.proceed(request)
        Log.i("RailApi", "${request.method} ${request.url.encodedPath} ${response.code} ${(System.nanoTime() - started) / 1_000_000}ms")
        return response
    }
}
